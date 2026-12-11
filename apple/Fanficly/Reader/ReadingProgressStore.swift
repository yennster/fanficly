import Foundation
import SwiftData
import SwiftUI

enum ReadingProgressStore {
    @MainActor
    static func load(ao3Id: Int, in context: ModelContext) -> ReadingAnchor? {
        let descriptor = FetchDescriptor<ReadingProgress>(predicate: #Predicate { $0.ao3Id == ao3Id })
        guard let rec = (try? context.fetch(descriptor))?.first else { return nil }
        return ReadingAnchor(chapter: rec.chapterIndex, paragraph: rec.paragraphIndex)
    }

    /// Where the reader opens a work: this device's saved place, unless the
    /// last-read entry synced from another device (`WidgetProgressStore`'s iCloud
    /// mirror) is for this work and strictly newer (#160). Not in demo mode: its
    /// library is in memory, so an entry left by an earlier run would move where
    /// it opens.
    @MainActor
    static func openingAnchor(ao3Id: Int, in context: ModelContext) -> ReadingAnchor? {
        openingAnchor(ao3Id: ao3Id, synced: FanficlyApp.isDemoMode ? nil : WidgetProgressStore.load(), in: context)
    }

    /// `openingAnchor(ao3Id:in:)` with the synced entry passed in (tests).
    /// When the synced entry wins, this device takes it as its own record
    /// (#337): the `ReadingProgress` row and the saved work's `lastRead*` move
    /// to the synced place, stamped with the synced entry's own date, not now.
    /// So the Library row shows it, a later open finds it after the other
    /// device has read a different story (the synced entry holds only one),
    /// and it isn't stamped as newer than it is: the backup merge, which keeps
    /// the newer `updatedAt`, still orders it correctly.
    @MainActor
    static func openingAnchor(ao3Id: Int, synced: WidgetStoryProgress?, in context: ModelContext) -> ReadingAnchor? {
        let descriptor = FetchDescriptor<ReadingProgress>(predicate: #Predicate { $0.ao3Id == ao3Id })
        let rec = (try? context.fetch(descriptor))?.first
        let local = rec.map { ReadingAnchor(chapter: $0.chapterIndex, paragraph: $0.paragraphIndex) }
        let anchor = OpeningProgressPolicy.anchor(
            workId: ao3Id, local: local, localUpdatedAt: rec?.updatedAt, synced: synced)
        if let entry = OpeningProgressPolicy.adoptedEntry(
            workId: ao3Id, hasLocal: rec != nil, localUpdatedAt: rec?.updatedAt, synced: synced),
           let anchor, let syncedAt = entry.updatedAt {
            adopt(entry, anchor: anchor, at: syncedAt, record: rec, in: context)
        }
        return anchor
    }

    /// Writes a synced place into this device's records with its own date.
    /// Nothing else a save does: the synced entry already holds it (no
    /// `WidgetProgressStore` write) and nothing was read here (no streak day).
    @MainActor
    private static func adopt(_ entry: WidgetStoryProgress, anchor: ReadingAnchor, at syncedAt: Date,
                              record: ReadingProgress?, in context: ModelContext) {
        let ao3Id = entry.id
        if let record {
            record.chapterIndex = anchor.chapter
            record.paragraphIndex = anchor.paragraph
            if !entry.title.isEmpty { record.title = entry.title }
            if !entry.author.isEmpty { record.author = entry.author }
            record.updatedAt = syncedAt
        } else {
            context.insert(ReadingProgress(
                ao3Id: ao3Id,
                chapterIndex: anchor.chapter,
                paragraphIndex: anchor.paragraph,
                title: entry.title,
                author: entry.author,
                updatedAt: syncedAt
            ))
        }

        let workDescriptor = FetchDescriptor<Work>(predicate: #Predicate { $0.ao3Id == ao3Id })
        if let work = (try? context.fetch(workDescriptor))?.first,
           work.lastReadAt.map({ $0 < syncedAt }) ?? true {
            work.lastReadAt = syncedAt
            work.lastReadChapter = anchor.chapter
            work.lastReadProgress = entry.clampedProgress
        }

        try? context.save()
    }

    @MainActor
    static func save(ao3Id: Int, anchor: ReadingAnchor, title: String, author: String,
                     progress: Double? = nil, syncWidgetImmediately: Bool = false, in context: ModelContext) {
        let now = Date.now
        let descriptor = FetchDescriptor<ReadingProgress>(predicate: #Predicate { $0.ao3Id == ao3Id })
        if let rec = (try? context.fetch(descriptor))?.first {
            rec.chapterIndex = anchor.chapter
            rec.paragraphIndex = anchor.paragraph
            rec.title = title
            rec.author = author
            rec.updatedAt = now
        } else {
            context.insert(ReadingProgress(
                ao3Id: ao3Id,
                chapterIndex: anchor.chapter,
                paragraphIndex: anchor.paragraph,
                title: title,
                author: author
            ))
        }

        let workDescriptor = FetchDescriptor<Work>(predicate: #Predicate { $0.ao3Id == ao3Id })
        if let work = (try? context.fetch(workDescriptor))?.first {
            work.lastReadAt = now
            work.lastReadChapter = anchor.chapter
            if let progress {
                work.lastReadProgress = progress
            }
        }

        try? context.save()

        // A hidden work never becomes the last-read entry: hiding it from the
        // work page closes the reader, whose closing save would otherwise put
        // its title straight back in the widget (#209).
        if let progress, !HiddenWorkStore.isHidden(ao3Id: ao3Id, in: context) {
            WidgetProgressStore.save(
                id: ao3Id,
                title: title,
                author: author,
                progress: progress,
                chapter: anchor.chapter,
                paragraph: anchor.paragraph,
                updatedAt: now,
                syncImmediately: syncWidgetImmediately
            )
        }

        // No `WidgetDataStore.updateAll` here: saves come every 1.5 s while
        // reading, and the library widgets show nothing a place changes. The
        // last-read widget is refreshed by `WidgetProgressStore.save` above (#165).
        StreakStore.recordReadingEvent()
    }
}

/// Where a reader opens a work (#160). Reading chapter 20 on one device and
/// then opening the story on another that last saw chapter 12 used to open at
/// 12 and, on close, stamp 12 as the newest place, so the widget, the synced
/// last-read entry and the next backup merge all went back to 12. The synced
/// entry wins by the widget tap's rule (`ResumeProgressPolicy`): only when it is
/// for this work and strictly newer than the local save, which stamps both
/// stores with the same date, so this device's own saves always tie.
enum OpeningProgressPolicy {
    static func anchor(
        workId: Int,
        local: ReadingAnchor?,
        localUpdatedAt: Date?,
        synced: WidgetStoryProgress?
    ) -> ReadingAnchor? {
        let matching = synced?.id == workId ? synced : nil
        let syncedAnchor = matching.flatMap { progress -> ReadingAnchor? in
            guard let chapter = progress.chapter else { return nil }
            return ReadingAnchor(chapter: max(chapter, 1), paragraph: max(progress.paragraph ?? 0, 0))
        }
        return ResumeProgressPolicy.anchorToInstall(
            routeAnchor: nil,
            widgetAnchor: syncedAnchor,
            widgetFreshness: matching?.freshnessDate,
            existingUpdatedAt: local == nil ? nil : localUpdatedAt
        ) ?? local
    }

    /// The synced entry this device takes as its own record when it opens the
    /// work there (#337): the one `anchor` opens at, when it is dated. An
    /// undated entry opens (with no local place) but isn't written, since it
    /// has no date of its own to keep.
    static func adoptedEntry(
        workId: Int,
        hasLocal: Bool,
        localUpdatedAt: Date?,
        synced: WidgetStoryProgress?
    ) -> WidgetStoryProgress? {
        guard let entry = synced, entry.id == workId, entry.chapter != nil,
              let syncedAt = entry.updatedAt else { return nil }
        if hasLocal {
            guard let localUpdatedAt, syncedAt > localUpdatedAt else { return nil }
        }
        return entry
    }
}

/// Keeps a reader from saving the place it opened at until the reader moves
/// (#160). A save stamps the place as the newest read anywhere, so closing a
/// story you only glanced at must not re-stamp it over a newer place another
/// device saved since. Once a different place is offered, the opened one is a
/// real place again: moving away and back saves it.
struct OpenedAnchorGate: Equatable {
    private(set) var openedAnchor: ReadingAnchor?

    init(openedAnchor: ReadingAnchor? = nil) {
        self.openedAnchor = openedAnchor
    }

    /// Page by page, opening lands on the page that holds the opened place and
    /// reports that page's first paragraph, which is rarely the opened place
    /// itself. While nothing has moved, that landing stands for the opened
    /// place too, so it isn't saved either.
    mutating func landed(on anchor: ReadingAnchor, holdingOpened: Bool) {
        if holdingOpened, openedAnchor != nil { openedAnchor = anchor }
    }

    /// Whether `anchor` is worth saving. Call it for every save the reader
    /// attempts, before any throttling, so a move away is never missed.
    mutating func allowsSave(of anchor: ReadingAnchor) -> Bool {
        if anchor != openedAnchor { openedAnchor = nil }
        return anchor != openedAnchor
    }
}

// MARK: - Reading statistics

/// A pure, `Sendable` snapshot of a `ReadingStat`, so the aggregation that
/// drives the Stats screen can be unit-tested away from SwiftData.
struct ReadingStatSnapshot: Sendable, Equatable {
    var ao3Id: Int
    var title: String
    var author: String
    var fandoms: [String]
    var categories: [String]
    var relationships: [String]
    var rating: String
    var wordCount: Int
    var firstReadAt: Date
    var lastReadAt: Date
    var totalSeconds: Double
    var daySeconds: [String: Double]
    /// Furthest reading position reached, 0…1.
    var maxProgress: Double = 0
    /// Whether the underlying AO3 work is a completed work.
    var workIsComplete: Bool = false

    /// Clamped progress, defensive against out-of-range stored values.
    var progress: Double { min(max(maxProgress, 0), 1) }

    /// Whether the reader finished the work — the same rule the Library row uses
    /// for its "Finished" badge (`ReadingCompletion`), so the two never disagree.
    /// Only finished works count toward "stories read", the yearly goal and the
    /// rating prompt; a work in progress read to its latest chapter is only
    /// caught up (#171).
    var isFinished: Bool { completion == .finished }

    /// Read to the end of what's posted: finished, or caught up on a work in
    /// progress. Either is a fair sample of the reader's pace.
    var reachedEnd: Bool { completion != nil }

    var completion: ReadingCompletion? {
        ReadingCompletion.of(progress: progress, isComplete: workIsComplete)
    }

    /// Words actually read: full length scaled by how far the reader got.
    /// Crediting the whole work for merely opening it is the bug this fixes.
    var wordsRead: Int { Int((Double(wordCount) * progress).rounded()) }
}

/// How far a reader has got with a work once they reach the end of what's
/// posted (#171). Progress is measured against the chapters posted, so reading
/// the latest chapter of a "10/40" work gives 1.0: that's being caught up, not
/// finishing it. One rule for the Library row, search badges and Stats.
enum ReadingCompletion: Equatable, Sendable {
    /// A complete work read to the end; 95% is enough, for end notes and comments.
    case finished
    /// A work in progress read to its latest chapter. Doesn't count as a story
    /// read, toward the yearly goal or for the rating prompt.
    case caughtUp

    /// nil while the reader is still partway.
    static func of(progress: Double, isComplete: Bool) -> ReadingCompletion? {
        guard progress.isFinite else { return nil }
        if isComplete { return progress >= 0.95 ? .finished : nil }
        return progress >= 0.99 ? .caughtUp : nil
    }

    /// A saved position (0…1 of the chapters posted when it was saved), capped
    /// at the share of today's chapters the reader has reached, so new chapters
    /// posted since read as partway again instead of staying at 100%. Progress
    /// within chapter n of N never passes n / N, so this only lowers stale values.
    static func progress(_ raw: Double, chapterReached: Int?, chaptersPosted: Int) -> Double {
        let p = raw.isFinite ? min(max(raw, 0), 1) : 0
        guard let chapter = chapterReached, chapter >= 1, chaptersPosted > chapter else { return p }
        return min(p, Double(chapter) / Double(chaptersPosted))
    }

    /// Two devices' furthest points for one work, merged in sync. When only one
    /// side knows the work is complete, its progress (restarted when the work
    /// was completed) wins over the other side's, which was measured against
    /// fewer chapters; otherwise the furthest point. nil (an older backup
    /// without the flag) is unknown, so it falls back to the furthest point.
    static func mergedProgress(_ a: Double, aComplete: Bool?, _ b: Double, bComplete: Bool?) -> Double {
        if aComplete == true && bComplete == false { return a }
        if bComplete == true && aComplete == false { return b }
        return max(a, b)
    }

    /// "Caught up (10/40)", or "(10/?)" while the total isn't known.
    static func caughtUpText(chaptersPosted: Int, totalChapters: Int?) -> String {
        "Caught up (\(chaptersPosted)/\(totalChapters.map { String($0) } ?? "?"))"
    }

    static func caughtUpAccessibilityLabel(chaptersPosted: Int, totalChapters: Int?) -> String {
        let posted = chaptersPosted == 1 ? "1 chapter" : "\(chaptersPosted) chapters"
        if let total = totalChapters { return "Caught up, \(posted) of \(total)" }
        return "Caught up, \(posted) so far"
    }
}

extension ReadingStat {
    /// A value-type copy for the pure aggregator and SwiftUI `@Query` callers.
    var snapshot: ReadingStatSnapshot {
        ReadingStatSnapshot(
            ao3Id: ao3Id, title: title, author: author,
            fandoms: fandoms, categories: categories, relationships: relationships,
            rating: rating, wordCount: wordCount,
            firstReadAt: firstReadAt, lastReadAt: lastReadAt,
            totalSeconds: totalSeconds, daySeconds: daySeconds,
            maxProgress: maxProgress, workIsComplete: workIsComplete
        )
    }
}

/// A name with an associated tally (work count) for the "top fandoms / ships /
/// authors" lists. `id` is the name so SwiftUI `ForEach` stays stable.
struct ReadingTagCount: Identifiable, Equatable, Sendable {
    var name: String
    var count: Int
    var id: String { name }
}

/// The aggregated numbers shown on the Stats screen for one scope — all-time or
/// a single week/month/year period.
struct ReadingStatsSummary: Equatable, Sendable {
    var storiesRead: Int
    var totalSeconds: Double
    var totalWords: Int
    var topFandoms: [ReadingTagCount]
    var topCategories: [ReadingTagCount]
    var topRelationships: [ReadingTagCount]
    var topAuthors: [ReadingTagCount]

    static let empty = ReadingStatsSummary(
        storiesRead: 0, totalSeconds: 0, totalWords: 0,
        topFandoms: [], topCategories: [], topRelationships: [], topAuthors: []
    )
}

/// Where the reader stands against their yearly goal (RM-011), from
/// `ReadingStatsAggregator.goalProgress`. The goal is per-device
/// (`@AppStorage(ReadingGoal.storageKey)`) and never synced.
struct ReadingGoalProgress: Equatable, Sendable {
    var goal: Int
    var finished: Int
    /// Stories an even pace would have finished by now.
    var expected: Int

    /// 0…1 for the progress ring; stays full once the goal is passed.
    var fraction: Double { goal > 0 ? min(Double(finished) / Double(goal), 1) : 0 }
    var isComplete: Bool { finished >= goal }
    /// Stories ahead of an even pace (negative when behind).
    var ahead: Int { finished - expected }

    /// "Goal reached", "On pace", "3 ahead", "2 behind".
    var paceLabel: String {
        if isComplete { return "Goal reached" }
        if ahead == 0 { return "On pace" }
        return ahead > 0 ? "\(ahead) ahead" : "\(-ahead) behind"
    }
}

enum ReadingGoal {
    /// Stories to finish this year; 0 means no goal. Per-device, not synced.
    static let storageKey = "reading.yearlyGoal"
}

/// Pure aggregation over `ReadingStatSnapshot`s. No SwiftData, no UI — fully
/// unit-testable (see `ReadingStatsTests`). Time is bucketed per calendar day,
/// so any `DateInterval` (a week, month, year, or nil for all-time) rolls up
/// from the same data.
enum ReadingStatsAggregator {
    /// "yyyy-MM-dd" in the given calendar's time zone — the `daySeconds` key.
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// Parse a "yyyy-MM-dd" key back to the start of that day.
    static func date(fromDayKey key: String, calendar: Calendar = .current) -> Date? {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: key)
    }

    /// The span from the earliest to the latest day with recorded reading time,
    /// used to bound the period navigator. nil when there's no data.
    static func dataDateRange(_ snapshots: [ReadingStatSnapshot], calendar: Calendar = .current) -> ClosedRange<Date>? {
        var dates: [Date] = []
        for snapshot in snapshots {
            for key in snapshot.daySeconds.keys {
                if let d = date(fromDayKey: key, calendar: calendar) { dates.append(d) }
            }
        }
        guard let lo = dates.min(), let hi = dates.max() else { return nil }
        return lo...hi
    }

    /// Aggregate snapshots for a scope. `interval == nil` means all-time;
    /// otherwise only days within `[interval.start, interval.end)` are counted —
    /// both for the time total and for which works/tags are included.
    static func summarize(_ snapshots: [ReadingStatSnapshot], interval: DateInterval?,
                          calendar: Calendar = .current, topCount: Int = 8) -> ReadingStatsSummary {
        // Per snapshot: seconds read inside the interval (all-time = total).
        func secondsInScope(_ s: ReadingStatSnapshot) -> Double {
            guard let interval else { return s.totalSeconds }
            var sum = 0.0
            for (key, secs) in s.daySeconds {
                guard let day = date(fromDayKey: key, calendar: calendar) else { continue }
                // Interval is [start, end); a day key is the start of its day.
                if day >= interval.start && day < interval.end { sum += secs }
            }
            return sum
        }

        // Whether the work was read on any day inside the interval. This, not
        // "time > 0", decides period membership so works backfilled from old
        // reading history — which have a read date but zero recorded time —
        // still show up in their week/month/year (and the yearly wrap). For
        // real reads the two are equivalent: every read day has positive time.
        func wasReadInScope(_ s: ReadingStatSnapshot) -> Bool {
            guard let interval else { return true }
            for key in s.daySeconds.keys {
                guard let day = date(fromDayKey: key, calendar: calendar) else { continue }
                if day >= interval.start && day < interval.end { return true }
            }
            return false
        }

        let scoped = snapshots.compactMap { s -> (ReadingStatSnapshot, Double)? in
            // All-time keeps every read work; a period keeps works read in it.
            if interval == nil || wasReadInScope(s) { return (s, secondsInScope(s)) }
            return nil
        }
        guard !scoped.isEmpty else { return .empty }

        let totalSeconds = scoped.reduce(0) { $0 + $1.1 }
        let works = scoped.map { $0.0 }
        // Words read reflects how far the reader actually got, not the full
        // length of every work they opened. Stories read counts only works the
        // reader finished (hit ~100%), not everything they dipped into.
        let totalWords = works.reduce(0) { $0 + $1.wordsRead }

        return ReadingStatsSummary(
            storiesRead: works.filter { $0.isFinished }.count,
            totalSeconds: totalSeconds,
            totalWords: totalWords,
            topFandoms: rank(works.flatMap { $0.fandoms }, topCount: topCount),
            topCategories: rank(works.flatMap { $0.categories }, topCount: topCount),
            topRelationships: rank(works.flatMap { $0.relationships }, topCount: topCount),
            topAuthors: rank(works.compactMap { $0.author.isEmpty ? nil : $0.author }, topCount: topCount)
        )
    }

    /// Progress toward a yearly goal of `goal` finished stories, given how many
    /// the reader has finished so far in the year containing `now`. nil when
    /// there's no goal (zero or negative), which hides the ring. Pace compares
    /// against an even spread across the year, rounded down so nobody starts
    /// January 1st already behind.
    static func goalProgress(finished: Int, goal: Int, now: Date = Date(),
                             calendar: Calendar = .current) -> ReadingGoalProgress? {
        guard goal > 0 else { return nil }
        let finished = max(finished, 0)
        var elapsed = 0.0
        if let year = calendar.dateInterval(of: .year, for: now), year.duration > 0 {
            elapsed = min(max(now.timeIntervalSince(year.start) / year.duration, 0), 1)
        }
        let expected = Int((Double(goal) * elapsed).rounded(.down))
        return ReadingGoalProgress(goal: goal, finished: finished, expected: expected)
    }

    /// Tally occurrences of each name, most common first. Ties break
    /// alphabetically so the order is deterministic (and testable).
    static func rank(_ names: [String], topCount: Int) -> [ReadingTagCount] {
        var counts: [String: Int] = [:]
        for raw in names {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            counts[name, default: 0] += 1
        }
        return counts
            .map { ReadingTagCount(name: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
            .prefix(topCount)
            .map { $0 }
    }
}

/// Reading-time estimates ("~45 min") from the reader's own pace. Pure and
/// unit-tested (`ReadingSpeedTests`); computed from `ReadingStat` on the fly,
/// so nothing new is persisted.
enum ReadingSpeed {
    /// The pace used until there's enough of the reader's own reading.
    static let defaultWordsPerMinute = 250.0
    /// Personal paces outside this range are almost always a reader left open
    /// or skimmed, so they're clamped rather than trusted.
    static let wordsPerMinuteRange: ClosedRange<Double> = 120...600
    /// Finished works with recorded time needed before the personal pace is used.
    static let minimumFinishedWorks = 3

    /// Personal words per minute: the median of each finished work's own pace
    /// (words read over active minutes, clamped to `wordsPerMinuteRange`),
    /// counting only works with recorded time (backfilled reads have none).
    /// Per work, so one long work skimmed to the end or a re-read can't swing
    /// every estimate. `defaultWordsPerMinute` until there are
    /// `minimumFinishedWorks` such works.
    static func wordsPerMinute(_ snapshots: [ReadingStatSnapshot]) -> Double {
        let paces = snapshots
            .filter { $0.reachedEnd && $0.totalSeconds > 0 && $0.wordsRead > 0 }
            .map { min(max(Double($0.wordsRead) / ($0.totalSeconds / 60), wordsPerMinuteRange.lowerBound),
                       wordsPerMinuteRange.upperBound) }
            .sorted()
        guard paces.count >= minimumFinishedWorks else { return defaultWordsPerMinute }
        let mid = paces.count / 2
        return paces.count.isMultiple(of: 2) ? (paces[mid - 1] + paces[mid]) / 2 : paces[mid]
    }

    /// Whole minutes to read `words` at `wordsPerMinute` (rounded), nil for no words.
    static func minutes(words: Int, wordsPerMinute: Double) -> Int? {
        guard words > 0 else { return nil }
        let pace = wordsPerMinute > 0 ? wordsPerMinute : defaultWordsPerMinute
        return Int((Double(words) / pace).rounded())
    }

    /// "<1 min", "~45 min", "~2 hr 5 min", or "~12 hr" (past ten hours the
    /// minutes are noise). nil when there's no word count to estimate from.
    static func estimate(words: Int, wordsPerMinute: Double = defaultWordsPerMinute) -> String? {
        guard let total = minutes(words: words, wordsPerMinute: wordsPerMinute) else { return nil }
        if total < 1 { return "<1 min" }
        if total < 60 { return "~\(total) min" }
        let hours = total / 60, rest = total % 60
        return rest == 0 || hours >= 10 ? "~\(hours) hr" : "~\(hours) hr \(rest) min"
    }

    /// The VoiceOver form of `estimate`: "About 2 hours 5 minutes to read".
    static func spokenEstimate(words: Int, wordsPerMinute: Double = defaultWordsPerMinute) -> String? {
        guard let total = minutes(words: words, wordsPerMinute: wordsPerMinute) else { return nil }
        if total < 1 { return "Under a minute to read" }
        func unit(_ n: Int, _ name: String) -> String { "\(n) \(name)\(n == 1 ? "" : "s")" }
        if total < 60 { return "About \(unit(total, "minute")) to read" }
        let hours = total / 60, rest = total % 60
        return rest == 0 || hours >= 10
            ? "About \(unit(hours, "hour")) to read"
            : "About \(unit(hours, "hour")) \(unit(rest, "minute")) to read"
    }
}

private struct ReadingWordsPerMinuteKey: EnvironmentKey {
    static let defaultValue = ReadingSpeed.defaultWordsPerMinute
}

extension EnvironmentValues {
    /// The reader's pace for reading-time estimates, set once near the root by
    /// `.readingSpeedFromStats()` so list rows don't each fetch every stat.
    var readingWordsPerMinute: Double {
        get { self[ReadingWordsPerMinuteKey.self] }
        set { self[ReadingWordsPerMinuteKey.self] = newValue }
    }
}

private struct ReadingSpeedProvider: ViewModifier {
    @Query private var stats: [ReadingStat]

    func body(content: Content) -> some View {
        content.environment(\.readingWordsPerMinute, ReadingSpeed.wordsPerMinute(stats.map(\.snapshot)))
    }
}

extension View {
    /// Supplies `readingWordsPerMinute` from the reader's `ReadingStat`s.
    func readingSpeedFromStats() -> some View { modifier(ReadingSpeedProvider()) }
}

/// Settings → Reading Stats: whether the app keeps reading stats. On unless
/// the reader turns it off. Off, nothing new is recorded, the Stats tab and
/// the Library's stats strip are hidden, and the backfill waits. What's
/// already recorded stays (and stays in the iCloud backup), so turning it
/// back on shows it again. Per device, like the other Settings toggles.
enum ReadingStatsSetting {
    static let storageKey = "reading.stats.enabled"

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: storageKey) as? Bool ?? true
    }
}

@MainActor
enum ReadingStatsStore {
    /// Record `seconds` of active reading for a work, creating or updating its
    /// `ReadingStat` row and refreshing the metadata snapshot. Time is bucketed
    /// into the calendar day of `date` so any period can be aggregated later.
    /// Non-empty metadata overwrites the snapshot; empty fields are left
    /// untouched so a later read that happens to lack metadata can't wipe it.
    /// Returns true when this call is what finished the story (it wasn't
    /// finished before, it is now) — the cue for the rating prompt.
    /// With Reading Stats turned off in Settings it records nothing and
    /// returns false.
    @discardableResult
    static func record(ao3Id: Int, title: String, author: String,
                       fandoms: [String], categories: [String], relationships: [String],
                       rating: String, wordCount: Int, seconds: Double,
                       progress: Double = 0, isComplete: Bool = false,
                       date: Date = .now, in context: ModelContext,
                       defaults: UserDefaults = .standard) -> Bool {
        guard ReadingStatsSetting.isEnabled(defaults) else { return false }
        guard seconds.isFinite, seconds >= 0 else { return false }
        let justFinished: Bool
        // Progress only ever advances — the furthest the reader has reached.
        let clampedProgress = progress.isFinite ? min(max(progress, 0), 1) : 0
        let dayKey = ReadingStatsAggregator.dayKey(for: date)
        let descriptor = FetchDescriptor<ReadingStat>(predicate: #Predicate { $0.ao3Id == ao3Id })
        if let stat = (try? context.fetch(descriptor))?.first {
            let wasFinished = stat.snapshot.isFinished
            if !title.isEmpty { stat.title = title }
            if !author.isEmpty { stat.author = author }
            if !fandoms.isEmpty { stat.fandoms = fandoms }
            if !categories.isEmpty { stat.categories = categories }
            if !relationships.isEmpty { stat.relationships = relationships }
            if !rating.isEmpty { stat.rating = rating }
            if wordCount > 0 { stat.wordCount = wordCount }
            stat.lastReadAt = date
            stat.totalSeconds += seconds
            stat.daySeconds[dayKey, default: 0] += seconds
            if isComplete && !stat.workIsComplete {
                // A work in progress has just been completed. Its furthest
                // point was measured against fewer chapters, so being caught
                // up then isn't having read it now (#171): start again from
                // where the reader is. A span still at the opening position
                // reports no progress, so wait for one that has some.
                if clampedProgress > 0 {
                    stat.maxProgress = clampedProgress
                    stat.workIsComplete = true
                }
            } else {
                stat.maxProgress = max(stat.maxProgress, clampedProgress)
            }
            justFinished = !wasFinished && stat.snapshot.isFinished
        } else {
            let stat = ReadingStat(
                ao3Id: ao3Id, title: title, author: author,
                fandoms: fandoms, categories: categories, relationships: relationships,
                rating: rating, wordCount: wordCount,
                firstReadAt: date, lastReadAt: date,
                totalSeconds: seconds, daySeconds: [dayKey: seconds],
                maxProgress: clampedProgress, workIsComplete: isComplete
            )
            context.insert(stat)
            justFinished = stat.snapshot.isFinished
        }
        try? context.save()
        return justFinished
    }

    /// Fetch every `ReadingStat` as a value-type snapshot for aggregation.
    static func snapshots(in context: ModelContext) -> [ReadingStatSnapshot] {
        let stats = (try? context.fetch(FetchDescriptor<ReadingStat>())) ?? []
        return stats.map(\.snapshot)
    }
}

// MARK: - One-time backfill from existing reading history

/// Seeds `ReadingStat` rows from the reading history that predates the Stats
/// feature, so people who'd already read fics don't open the Stats tab to a
/// blank "No Reading Stats Yet" screen.
///
/// The source is the user's existing on-device data: every `ReadingProgress`
/// row (the canonical "opened in the reader" set), enriched with the saved
/// `Work`'s metadata, plus any `Work` carrying a `lastReadAt` stamp. Words read
/// and "finished story" status come from each work's saved reading progress
/// (`Work.lastReadProgress`, or the chapter reached) — never the full length of
/// a work merely opened. Because the app never recorded historical reading
/// *time*, backfilled rows carry **zero seconds**: minutes stay honest at 0 and
/// accumulate for real from the next session on. A zero-valued day bucket on the
/// last-read date still dates each read so it lands in the right period.
///
/// It also enriches stat rows that already exist but predate progress tracking
/// (their `maxProgress` defaulted to 0 on migration), filling that in from saved
/// reading progress so their words-read / finished status are correct — without
/// touching their real recorded time.
///
/// This also covers the iCloud case: it runs after the launch restore, so works
/// and progress synced from another device are backfilled too. It's safe to run
/// every launch — a per-`ao3Id` lookup and a one-shot flag keep it from
/// duplicating rows or lowering progress the live recorder already set
/// (including stats an iCloud restore already brought over).
@MainActor
enum ReadingStatsBackfill {
    // v2: also enriches stat rows created before progress was tracked, so their
    // words-read / finished status come from saved reading progress rather than
    // the SwiftData default of zero.
    static let backfilledKey = "reading.stats.backfilled.v2"

    /// A value-type view of one previously-read work, assembled from
    /// `ReadingProgress` and (when saved) its `Work`. Kept SwiftData-free so the
    /// candidate gathering can be reasoned about and tested in isolation.
    struct Candidate: Equatable {
        var ao3Id: Int
        var title: String
        var author: String
        var fandoms: [String]
        var categories: [String]
        var relationships: [String]
        var rating: String
        var wordCount: Int
        /// Furthest progress the existing history shows, 0…1.
        var maxProgress: Double
        var isComplete: Bool
        var readDate: Date
    }

    /// Run the migration once. Inserts a `ReadingStat` for every previously-read
    /// work that doesn't already have one, then sets the flag. Gated so it's a
    /// no-op after the first successful pass.
    static func runIfNeeded(in context: ModelContext, defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: backfilledKey) else { return }
        // Reading Stats turned off: wait, unflagged, so it runs once they're
        // back on.
        guard ReadingStatsSetting.isEnabled(defaults) else { return }
        backfill(in: context)
        defaults.set(true, forKey: backfilledKey)
    }

    /// The insertion + enrichment pass, without the flag gate — exposed for
    /// tests. Returns the number of new rows inserted (enrichment of existing
    /// rows isn't counted).
    @discardableResult
    static func backfill(in context: ModelContext) -> Int {
        var inserted = 0
        var changed = false
        for c in candidates(in: context) {
            let id = c.ao3Id
            if let stat = (try? context.fetch(
                FetchDescriptor<ReadingStat>(predicate: #Predicate { $0.ao3Id == id })))?.first {
                // Enrich a row that predates progress tracking: only fill in a
                // missing (zero) progress, never lower a value the live recorder
                // already set. Time and day buckets are left untouched.
                if stat.maxProgress == 0 && c.maxProgress > 0 {
                    stat.maxProgress = c.maxProgress
                    changed = true
                }
                if c.isComplete && !stat.workIsComplete {
                    stat.workIsComplete = true
                    changed = true
                }
                continue
            }
            let dayKey = ReadingStatsAggregator.dayKey(for: c.readDate)
            context.insert(ReadingStat(
                ao3Id: c.ao3Id, title: c.title, author: c.author,
                fandoms: c.fandoms, categories: c.categories, relationships: c.relationships,
                rating: c.rating, wordCount: c.wordCount,
                firstReadAt: c.readDate, lastReadAt: c.readDate,
                totalSeconds: 0, daySeconds: [dayKey: 0],
                maxProgress: c.maxProgress, workIsComplete: c.isComplete
            ))
            inserted += 1
        }
        if inserted > 0 || changed { try? context.save() }
        return inserted
    }

    /// Gather one candidate per previously-read work: `ReadingProgress` rows
    /// joined to their saved `Work` for metadata, unioned with any `Work` that
    /// has a `lastReadAt` but no progress row. Progress-only works (read but
    /// never saved) carry just title/author — there's no metadata to recover.
    static func candidates(in context: ModelContext) -> [Candidate] {
        let works = (try? context.fetch(FetchDescriptor<Work>())) ?? []
        let worksById = Dictionary(works.map { ($0.ao3Id, $0) }, uniquingKeysWith: { first, _ in first })
        let progress = (try? context.fetch(FetchDescriptor<ReadingProgress>())) ?? []

        // How far through a work the existing data shows. Prefer the saved
        // `lastReadProgress` fraction; otherwise approximate from the chapter the
        // reader reached over the work's chapter count. Unknown ⇒ 0.
        func fraction(for work: Work?, chapter: Int?) -> Double {
            if let p = work?.lastReadProgress, p.isFinite, p > 0 { return min(1, p) }
            if let work, let ch = chapter ?? work.lastReadChapter, ch >= 1 {
                let total = max(work.totalChapters ?? 0, work.chapterCount)
                if total > 1 { return min(1, Double(ch) / Double(total)) }
            }
            return 0
        }

        var byId: [Int: Candidate] = [:]
        for p in progress {
            let work = worksById[p.ao3Id]
            byId[p.ao3Id] = Candidate(
                ao3Id: p.ao3Id,
                title: work?.title ?? p.title,
                author: work?.authorName ?? p.author,
                fandoms: work?.fandoms ?? [],
                categories: work?.categories ?? [],
                relationships: work?.relationships ?? [],
                rating: work?.rating ?? "",
                wordCount: work?.wordCount ?? 0,
                maxProgress: fraction(for: work, chapter: p.chapterIndex),
                isComplete: work?.isComplete ?? false,
                readDate: p.updatedAt
            )
        }
        for work in works where work.lastReadAt != nil && byId[work.ao3Id] == nil {
            byId[work.ao3Id] = Candidate(
                ao3Id: work.ao3Id,
                title: work.title,
                author: work.authorName,
                fandoms: work.fandoms,
                categories: work.categories,
                relationships: work.relationships,
                rating: work.rating,
                wordCount: work.wordCount,
                maxProgress: fraction(for: work, chapter: nil),
                isComplete: work.isComplete,
                readDate: work.lastReadAt ?? .now
            )
        }
        return Array(byId.values)
    }
}
