import Foundation
import SwiftData

@Model
final class Work {
    @Attribute(.unique) var ao3Id: Int
    var title: String
    var authorName: String
    /// AO3 login for "more by this author"; "" when unknown. Additive field
    /// (defaulted) so SwiftData migrates existing stores automatically.
    var authorUsername: String = ""
    var summary: String
    var rating: String
    var warnings: [String]
    var categories: [String]
    var fandoms: [String]
    var characters: [String]
    var relationships: [String]
    var freeforms: [String]
    var language: String
    var wordCount: Int
    var chapterCount: Int
    var totalChapters: Int?
    var kudos: Int
    var hits: Int
    var bookmarksCount: Int
    var commentsCount: Int
    var isComplete: Bool
    var publishedAt: Date?
    var updatedAt: Date?
    var savedAt: Date
    var lastReadAt: Date?
    var lastReadChapter: Int?
    var lastReadProgress: Double?
    var epubLocalPath: String?

    /// Local "follow" — saved to the device without needing an AO3 login.
    /// Followed works are checked for new chapters by the background poller.
    var isFollowed: Bool = false
    var followedAt: Date?
    var lastSeenChapterCount: Int?
    /// When the poller last attempted a new-chapter check for this followed
    /// work — drives the oldest-first rotation in `runFullPoll`. Additive
    /// (optional) so SwiftData migrates existing stores automatically.
    var lastCheckedAt: Date?
    /// The poller's last check that read AO3's answer, the failed checks
    /// since then and what the last one ran into (#195): rows show these,
    /// not `lastCheckedAt`. This device only, not backed up.
    var lastSucceededAt: Date?
    var checkFailures: Int = 0
    var lastCheckFailure: String?

    var isStarred: Bool = false
    var isPinned: Bool = false

    /// The reader's own note and tags ("for a bad day", "reread at
    /// Christmas"), separate from AO3's tags. Additive (defaulted) so
    /// SwiftData migrates existing stores automatically.
    var note: String?
    var personalTags: [String] = []
    /// When the note or tags were last edited on any device; nil until then.
    /// The newest edit wins in backup merges, so clearing a note sticks.
    var notesUpdatedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Chapter.work)
    var chapters: [Chapter] = []

    var folder: CustomFolder?

    var folders: [CustomFolder] = []

    init(
        ao3Id: Int,
        title: String,
        authorName: String,
        summary: String = "",
        rating: String = "Not Rated",
        warnings: [String] = [],
        categories: [String] = [],
        fandoms: [String] = [],
        characters: [String] = [],
        relationships: [String] = [],
        freeforms: [String] = [],
        language: String = "en",
        wordCount: Int = 0,
        chapterCount: Int = 1,
        totalChapters: Int? = nil,
        kudos: Int = 0,
        hits: Int = 0,
        bookmarksCount: Int = 0,
        commentsCount: Int = 0,
        isComplete: Bool = false,
        publishedAt: Date? = nil,
        updatedAt: Date? = nil,
        savedAt: Date = .now
    ) {
        self.ao3Id = ao3Id
        self.title = title
        self.authorName = authorName
        self.summary = summary
        self.rating = rating
        self.warnings = warnings
        self.categories = categories
        self.fandoms = fandoms
        self.characters = characters
        self.relationships = relationships
        self.freeforms = freeforms
        self.language = language
        self.wordCount = wordCount
        self.chapterCount = chapterCount
        self.totalChapters = totalChapters
        self.kudos = kudos
        self.hits = hits
        self.bookmarksCount = bookmarksCount
        self.commentsCount = commentsCount
        self.isComplete = isComplete
        self.publishedAt = publishedAt
        self.updatedAt = updatedAt
        self.savedAt = savedAt
    }
}

extension Work {
    /// The saved work as a summary, for the reader and the history row.
    var workSummary: AO3WorkSummary {
        AO3WorkSummary(
            id: ao3Id, title: title, author: authorName, authorUsername: authorUsername,
            summary: summary, rating: rating, warnings: warnings, categories: categories,
            fandoms: fandoms, characters: characters, relationships: relationships,
            freeforms: freeforms, wordCount: wordCount, chapterCount: chapterCount,
            totalChapters: totalChapters, language: language, kudos: kudos, hits: hits,
            isComplete: isComplete, updatedAt: updatedAt
        )
    }

    /// Splits the notes sheet's comma-separated tag field into tags: trimmed,
    /// empties dropped, duplicates (ignoring case) dropped, first spelling kept.
    static func personalTags(from text: String) -> [String] {
        var seen = Set<String>()
        var tags: [String] = []
        for part in text.split(separator: ",") {
            let tag = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, seen.insert(tag.lowercased()).inserted else { continue }
            tags.append(tag)
        }
        return tags
    }

    /// Stores what the notes sheet edited. A blank note is stored as nil.
    /// Stamps `notesUpdatedAt` only when something actually changed.
    func setNotes(note text: String, tagsText: String, now: Date = .now) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let newNote: String? = trimmed.isEmpty ? nil : trimmed
        let newTags = Work.personalTags(from: tagsText)
        guard newNote != note || newTags != personalTags else { return }
        note = newNote
        personalTags = newTags
        // Whole seconds, like the backup file's dates, so this device's stamp
        // and its own backed-up copy compare equal.
        notesUpdatedAt = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
    }
}

@Model
final class Chapter {
    var work: Work?
    var index: Int
    var title: String
    var bodyHTML: String
    /// AO3 chapter id, so a downloaded work can still load/post that chapter's
    /// comments. Optional (older saved chapters predate this / single-chapter
    /// works may lack it) → callers fall back to work-level comments.
    var aoId: Int?
    /// The author's chapter summary, beginning notes and end notes (HTML; see
    /// `AO3ChapterPayload`). Optional: chapters saved before #181 have none
    /// until the work is downloaded again.
    var summaryHTML: String?
    var notesHTML: String?
    var endNotesHTML: String?

    init(work: Work? = nil, index: Int, title: String, bodyHTML: String, aoId: Int? = nil,
         summaryHTML: String? = nil, notesHTML: String? = nil, endNotesHTML: String? = nil) {
        self.work = work
        self.index = index
        self.title = title
        self.bodyHTML = bodyHTML
        self.aoId = aoId
        self.summaryHTML = summaryHTML
        self.notesHTML = notesHTML
        self.endNotesHTML = endNotesHTML
    }

    /// This chapter as the reader shows it.
    var payload: AO3ChapterPayload {
        AO3ChapterPayload(index: index, title: title, bodyHTML: bodyHTML, aoId: aoId,
                          summaryHTML: summaryHTML, notesHTML: notesHTML, endNotesHTML: endNotesHTML)
    }
}

@Model
final class TagRecord {
    @Attribute(.unique) var name: String
    var kind: String

    init(name: String, kind: String) {
        self.name = name
        self.kind = kind
    }
}

@Model
final class BookmarkRecord {
    @Attribute(.unique) var ao3Id: Int
    var workAo3Id: Int
    var notes: String
    var tags: [String]
    var savedAt: Date

    init(ao3Id: Int, workAo3Id: Int, notes: String = "", tags: [String] = [], savedAt: Date = .now) {
        self.ao3Id = ao3Id
        self.workAo3Id = workAo3Id
        self.notes = notes
        self.tags = tags
        self.savedAt = savedAt
    }
}

@Model
final class SavedFilter {
    @Attribute(.unique) var name: String
    var filtersJSON: String
    var savedAt: Date

    init(name: String, filtersJSON: String, savedAt: Date = .now) {
        self.name = name
        self.filtersJSON = filtersJSON
        self.savedAt = savedAt
    }
}

@Model
final class ReadingProgress {
    @Attribute(.unique) var ao3Id: Int
    var chapterIndex: Int
    var paragraphIndex: Int
    var title: String
    var author: String
    var updatedAt: Date

    init(ao3Id: Int, chapterIndex: Int = 1, paragraphIndex: Int = 0, title: String = "", author: String = "", updatedAt: Date = .now) {
        self.ao3Id = ao3Id
        self.chapterIndex = chapterIndex
        self.paragraphIndex = paragraphIndex
        self.title = title
        self.author = author
        self.updatedAt = updatedAt
    }
}

/// A lightweight history entry for a work the user opened. Kept separate from
/// `Work` so merely *viewing* a fic doesn't create a full saved/followed Work
/// row — this mirrors `ReadingProgress`'s per-work-id footprint.
@Model
final class RecentlyViewed {
    @Attribute(.unique) var ao3Id: Int
    var title: String
    var author: String
    var fandom: String
    var viewedAt: Date

    // The story's details as of the last view, so the row can show what an
    // AO3 History row shows and its bookmark button can save the story with
    // full metadata. Additive (defaulted) so SwiftData migrates existing
    // stores automatically; entries recorded before them have
    // `hasDetails == false` until the story is opened again.
    var hasDetails: Bool = false
    var authorUsername: String = ""
    var summary: String = ""
    var rating: String = ""
    var warnings: [String] = []
    var categories: [String] = []
    var fandoms: [String] = []
    var characters: [String] = []
    var relationships: [String] = []
    var freeforms: [String] = []
    var language: String = ""
    var wordCount: Int = 0
    var chapterCount: Int = 0
    var totalChapters: Int?
    var kudos: Int = 0
    var hits: Int = 0
    var isComplete: Bool = false
    var updatedAt: Date?

    init(ao3Id: Int, title: String, author: String = "", fandom: String = "", viewedAt: Date = .now) {
        self.ao3Id = ao3Id
        self.title = title
        self.author = author
        self.fandom = fandom
        self.viewedAt = viewedAt
    }

    convenience init(summary: AO3WorkSummary, viewedAt: Date = .now) {
        self.init(ao3Id: summary.id, title: summary.title, author: summary.author,
                  fandom: summary.fandoms.first ?? "", viewedAt: viewedAt)
        update(from: summary)
    }

    /// Copies a fresh summary's details into the entry.
    func update(from s: AO3WorkSummary) {
        title = s.title
        author = s.author
        fandom = s.fandoms.first ?? ""
        hasDetails = true
        authorUsername = s.authorUsername
        summary = s.summary
        rating = s.rating
        warnings = s.warnings
        categories = s.categories
        fandoms = s.fandoms
        characters = s.characters
        relationships = s.relationships
        freeforms = s.freeforms
        language = s.language
        wordCount = s.wordCount
        chapterCount = s.chapterCount
        totalChapters = s.totalChapters
        kudos = s.kudos
        hits = s.hits
        isComplete = s.isComplete
        updatedAt = s.updatedAt
    }

    /// The entry as a summary for `WorkRow`. Older entries without details
    /// carry only the title, author and fandom.
    var workSummary: AO3WorkSummary {
        AO3WorkSummary(
            id: ao3Id, title: title, author: author, authorUsername: authorUsername,
            summary: summary, rating: rating, warnings: warnings, categories: categories,
            fandoms: hasDetails ? fandoms : (fandom.isEmpty ? [] : [fandom]),
            characters: characters, relationships: relationships, freeforms: freeforms,
            wordCount: wordCount, chapterCount: chapterCount, totalChapters: totalChapters,
            language: language, kudos: kudos, hits: hits, isComplete: isComplete,
            updatedAt: updatedAt
        )
    }
}

@Model
final class SavedSearch {
    @Attribute(.unique) var name: String
    var prompt: String
    var sortColumn: String
    var sortDirection: String
    var savedAt: Date
    // New-fic alerts (#309, `SavedSearchAlerts`). All additive with defaults,
    // so existing stores migrate with alerts off.
    /// The poller checks this search for newly posted works.
    var alertsEnabled: Bool = false
    /// When alerts were last switched on or off; the newer switch wins a
    /// backup merge, so turning alerts off reaches every device.
    var alertsChangedAt: Date?
    /// Work ids already seen in this search's newest results, so only works
    /// posted after them alert. Like `FollowedAuthor.knownWorkIds`.
    var alertKnownWorkIds: [Int] = []
    /// When the baseline was first taken. Nil until then: the first check
    /// only records what's there, so it never alerts for the back catalogue.
    var alertsBaselineAt: Date?
    /// When a check last read this search's results. A check that was cut
    /// off, failed or got a guest page doesn't count.
    var alertsLastCheckedAt: Date?
    /// When a check last started, whatever came of it: the full poll's
    /// rotation, so a search that keeps failing can't hold the front of the
    /// queue. This device only; not backed up.
    var alertsAttemptedAt: Date?
    /// Works that alerted and haven't been looked at yet (the "New" count).
    /// This device only; not backed up.
    var alertNewWorkIds: [Int] = []

    init(name: String, prompt: String, sortColumn: String = "_score", sortDirection: String = "desc", savedAt: Date = .now) {
        self.name = name
        self.prompt = prompt
        self.sortColumn = sortColumn
        self.sortDirection = sortDirection
        self.savedAt = savedAt
    }
}

/// A work the user has hidden ("block objectionable content" — App Store
/// guideline 1.2). Hidden ids are filtered out of Search and Browse results.
@Model
final class HiddenWork {
    @Attribute(.unique) var ao3Id: Int
    var title: String
    var hiddenAt: Date

    init(ao3Id: Int, title: String = "", hiddenAt: Date = .now) {
        self.ao3Id = ao3Id
        self.title = title
        self.hiddenAt = hiddenAt
    }
}

/// A tag or author the user has blocked (RM-006). Works carrying a blocked
/// tag, or by a blocked author, are filtered out of search and browse lists
/// by `ContentFilter.apply`, never out of works the user opened on purpose.
@Model
final class BlockedTerm {
    /// `BlockedTermKind.rawValue`: "tag" or "author".
    var kind: String
    /// As blocked: AO3's tag name, or the author's login.
    var value: String
    /// `BlockedTerm.key(kind:value:)`, so a term can't be blocked twice in
    /// different case.
    @Attribute(.unique) var key: String
    var createdAt: Date

    init(kind: BlockedTermKind, value: String, createdAt: Date = .now) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kind = kind.rawValue
        self.value = trimmed
        self.key = Self.key(kind: kind.rawValue, value: trimmed)
        self.createdAt = createdAt
    }

    static func key(kind: String, value: String) -> String {
        "\(kind):\(Blocklist.fold(value))"
    }
}

enum BlockedTermKind: String, CaseIterable, Sendable {
    case tag, author
}

@Model
final class SubscriptionRecord {
    @Attribute(.unique) var key: String
    var kind: String
    var displayName: String
    var authorName: String = ""
    var lastSeenChapterCount: Int?
    /// When the poller last tried this record (drives the rotation).
    var lastCheckedAt: Date?
    /// See `Work.lastSucceededAt` (#195). This device only, not backed up.
    var lastSucceededAt: Date?
    var checkFailures: Int = 0
    var lastCheckFailure: String?
    /// AO3's Updated date for the work, from the poller's last good check
    /// (#197); the Subscriptions widget sorts by it. Nil until then. Additive
    /// (optional) so SwiftData migrates existing stores automatically; not
    /// backed up, since the next check fills it in.
    var updatedAt: Date?

    init(key: String, kind: String, displayName: String, authorName: String = "") {
        self.key = key
        self.kind = kind
        self.displayName = displayName
        self.authorName = authorName
    }
}

/// An AO3 author the user follows locally (no login required), mirroring the
/// per-work `isFollowed` flow. The background poller checks each followed
/// author's works page for newly-published works and fires a local
/// notification. `knownWorkIds` is the set of work ids already seen, so a new
/// work notifies exactly once (see `SubscriptionPoller.newlyPostedWorks` for
/// which unknown ones count as new); it's seeded when the user follows so previously
/// published works don't all alert on the first poll.
@Model
final class FollowedAuthor {
    @Attribute(.unique) var username: String
    var displayName: String
    var followedAt: Date
    /// When the poller last tried this author (drives the rotation).
    var lastCheckedAt: Date?
    var knownWorkIds: [Int]
    /// See `Work.lastSucceededAt` (#195). This device only, not backed up.
    var lastSucceededAt: Date?
    var checkFailures: Int = 0
    var lastCheckFailure: String?

    init(username: String, displayName: String, followedAt: Date = .now,
         lastCheckedAt: Date? = nil, knownWorkIds: [Int] = []) {
        self.username = username
        self.displayName = displayName
        self.followedAt = followedAt
        self.lastCheckedAt = lastCheckedAt
        self.knownWorkIds = knownWorkIds
    }
}

/// Aggregated reading statistics for a single work the user has read — the
/// source of truth for the Stats tab and the "wrap-up". One row per work (keyed
/// by `ao3Id`, like `ReadingProgress`), updated whenever the reader records
/// active reading time. It snapshots the work's metadata at read time (so stats
/// work even for fics the user never saved to the Library) plus the accumulated
/// active reading seconds, bucketed per calendar **day** so the Stats screen can
/// roll up any period — week, month, year, or all-time. Additive @Model —
/// SwiftData migrates existing stores automatically.
@Model
final class ReadingStat {
    @Attribute(.unique) var ao3Id: Int
    var title: String
    var author: String
    var fandoms: [String]
    var categories: [String]
    var relationships: [String]
    var rating: String
    var wordCount: Int
    var firstReadAt: Date
    var lastReadAt: Date
    /// Total active reading time across all sessions, in seconds.
    var totalSeconds: Double
    /// Active reading seconds keyed by calendar day ("2026-06-26" → seconds), so
    /// any period (week/month/year/all-time) can be aggregated from one row.
    var daySeconds: [String: Double]
    /// Furthest reading position reached, 0…1. Drives "words read" (full length ×
    /// this) and whether the work counts as a finished "story read" — so opening
    /// a work no longer credits its whole word count. Additive/defaulted.
    var maxProgress: Double = 0
    /// Whether the work itself is a completed AO3 work. Only a complete work can
    /// be finished (≥95%); a work in progress read to its latest chapter is
    /// only caught up (`ReadingCompletion`, #171). Additive.
    var workIsComplete: Bool = false

    init(ao3Id: Int, title: String = "", author: String = "",
         fandoms: [String] = [], categories: [String] = [], relationships: [String] = [],
         rating: String = "", wordCount: Int = 0,
         firstReadAt: Date = .now, lastReadAt: Date = .now,
         totalSeconds: Double = 0, daySeconds: [String: Double] = [:],
         maxProgress: Double = 0, workIsComplete: Bool = false) {
        self.ao3Id = ao3Id
        self.title = title
        self.author = author
        self.fandoms = fandoms
        self.categories = categories
        self.relationships = relationships
        self.rating = rating
        self.wordCount = wordCount
        self.firstReadAt = firstReadAt
        self.lastReadAt = lastReadAt
        self.totalSeconds = totalSeconds
        self.daySeconds = daySeconds
        self.maxProgress = maxProgress
        self.workIsComplete = workIsComplete
    }
}

@Model
final class CustomFolder {
    @Attribute(.unique) var name: String
    var createdAt: Date
    
    @Relationship(deleteRule: .nullify, inverse: \Work.folders)
    var works: [Work] = []
    
    init(name: String, createdAt: Date = .now) {
        self.name = name
        self.createdAt = createdAt
    }
}
