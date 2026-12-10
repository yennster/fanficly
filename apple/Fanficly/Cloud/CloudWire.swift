import CryptoKit
import Foundation

// What the app and Fanficly Cloud exchange on POST /api/v1/sync, and the pure
// rules the app merges the server's answers with. The server's side is
// fanficly-cloud's src/sync (protocol.ts and merge.ts); keep the field names,
// limits and rules in step with it and with the Windows app's port.
//
// Only AO3 works sync (ao3Id > 0): an imported book's text and details stay
// on the device. Chapter text never leaves it either.

/// One library work as Fanficly Cloud stores it.
struct CloudWork: Codable, Equatable, Sendable {
    var ao3Id: Int
    var title: String
    var author: String
    var authorUsername: String = ""
    /// Plain text, one paragraph a line (the app keeps AO3's HTML).
    var summary: String = ""
    var rating: String = ""
    var warnings: [String] = []
    var categories: [String] = []
    var fandoms: [String] = []
    var characters: [String] = []
    var relationships: [String] = []
    var freeforms: [String] = []
    var language: String = ""
    var words: Int?
    var chaptersWritten: Int?
    var chaptersTotal: Int?
    var complete: Bool = false
    var kudos: Int?
    var hits: Int?
    var bookmarks: Int?
    var comments: Int?
    var published: Date?
    var updated: Date?
    var savedAt: Date
    var lastReadAt: Date?
    var lastReadChapter: Int?
    /// How far through the work, 0 to 1.
    var progress: Double?
    var starred: Bool = false
    var starredAt: Date?
    var pinned: Bool = false
    var following: Bool = false
    /// When pinned or following last changed.
    var flagsAt: Date?
    var folders: [String] = []
    var foldersAt: Date?
    var note: String?
    var personalTags: [String] = []
    var notesAt: Date?
    var downloaded: Bool = false
    /// Only in the server's answers: saved from an assistant or the web to read later.
    var wantToRead: Bool?
}

struct CloudDeletion: Codable, Equatable, Sendable {
    var ao3Id: Int
    var deletedAt: Date
}

struct CloudPosition: Codable, Equatable, Sendable {
    var ao3Id: Int
    var chapterIndex: Int
    var paragraphIndex: Int
    var title: String = ""
    var author: String = ""
    var updatedAt: Date
}

struct CloudStat: Codable, Equatable, Sendable {
    var ao3Id: Int
    var title: String = ""
    var author: String = ""
    var fandoms: [String] = []
    var categories: [String] = []
    var relationships: [String] = []
    var rating: String = ""
    var wordCount: Int = 0
    var firstReadAt: Date
    var lastReadAt: Date
    var totalSeconds: Double
    /// Seconds read on each day, by the reader's local date (YYYY-MM-DD).
    var daySeconds: [String: Double]
    var maxProgress: Double = 0
    var workComplete: Bool = false
}

struct CloudSyncRequest: Encodable, Sendable {
    var cursor: String?
    var works: [CloudWork] = []
    var deleted: [CloudDeletion] = []
    var positions: [CloudPosition] = []
    var stats: [CloudStat] = []

    /// The most of each kind one request may carry (the server's `PUSH_LIMITS`).
    static let limits = (works: 500, deleted: 2000, positions: 2000, stats: 1000)

    var isEmpty: Bool { works.isEmpty && deleted.isEmpty && positions.isEmpty && stats.isEmpty }

    // `cursor` must go out as null for a first sync, not be left out.
    enum CodingKeys: String, CodingKey { case cursor, works, deleted, positions, stats }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(cursor, forKey: .cursor)
        try c.encode(works, forKey: .works)
        try c.encode(deleted, forKey: .deleted)
        try c.encode(positions, forKey: .positions)
        try c.encode(stats, forKey: .stats)
    }
}

struct CloudSyncResponse: Decodable, Sendable {
    struct Account: Decodable, Sendable, Equatable {
        var email: String
        var plan: String
    }
    struct Pass: Decodable, Sendable {
        var token: String?
    }
    var cursor: String
    var more: Bool
    var works: [CloudWork]
    var deleted: [CloudDeletion]
    var positions: [CloudPosition]
    var stats: [CloudStat]
    var account: Account?
    var pass: Pass?
}

// MARK: - Limits and plain text

/// The server's limits, applied before sending: a value it would refuse
/// would fail the whole request, every sync.
enum CloudLimits {
    static let maxId = 1 << 40

    /// At most `max` UTF-16 units (what JavaScript's length counts), cut on a character.
    static func clip(_ s: String, _ max: Int) -> String {
        guard s.utf16.count > max else { return s }
        var out = ""
        var count = 0
        for ch in s {
            let n = String(ch).utf16.count
            if count + n > max { break }
            out.append(ch)
            count += n
        }
        return out
    }

    static func list(_ items: [String], _ count: Int, _ max: Int = 500) -> [String] {
        Array(items.prefix(count)).map { clip($0, max) }
    }

    static func count(_ n: Int?) -> Int? { n.map { Swift.max(0, $0) } }

    static func fraction(_ d: Double?) -> Double? {
        guard let d, d.isFinite else { return nil }
        return Swift.min(Swift.max(d, 0), 1)
    }

    /// Whole seconds, the server's precision, so a date read back compares equal.
    static func second(_ d: Date) -> Date {
        Date(timeIntervalSince1970: d.timeIntervalSince1970.rounded(.down))
    }

    static func second(_ d: Date?) -> Date? { d.map(second) }
}

enum CloudText {
    /// Each line with its spaces collapsed, blank lines dropped: how the apps
    /// write summaries as text, so two spellings of one summary compare equal.
    static func lines(_ text: String) -> String {
        text.components(separatedBy: .newlines)
            .map { $0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }

    /// A plain-text summary from the server as the HTML the app keeps (a
    /// paragraph a line), which reads back as the same text.
    static func html(_ text: String) -> String {
        lines(text).components(separatedBy: "\n")
            .filter { !$0.isEmpty }
            .map { "<p>\(escape($0))</p>" }
            .joined()
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Sanitizing

extension CloudWork {
    /// This work within the server's limits.
    func sanitized() -> CloudWork {
        var w = self
        w.title = CloudLimits.clip(title.isEmpty ? String(ao3Id) : title, 1000)
        w.author = CloudLimits.clip(author, 500)
        w.authorUsername = CloudLimits.clip(authorUsername, 200)
        w.summary = CloudLimits.clip(summary, 20000)
        w.rating = CloudLimits.clip(rating, 100)
        w.warnings = CloudLimits.list(warnings, 10, 200)
        w.categories = CloudLimits.list(categories, 10, 100)
        w.fandoms = CloudLimits.list(fandoms, 100)
        w.characters = CloudLimits.list(characters, 200)
        w.relationships = CloudLimits.list(relationships, 200)
        w.freeforms = CloudLimits.list(freeforms, 300)
        w.language = CloudLimits.clip(language, 100)
        w.words = CloudLimits.count(words)
        w.chaptersWritten = CloudLimits.count(chaptersWritten)
        w.chaptersTotal = CloudLimits.count(chaptersTotal)
        w.kudos = CloudLimits.count(kudos)
        w.hits = CloudLimits.count(hits)
        w.bookmarks = CloudLimits.count(bookmarks)
        w.comments = CloudLimits.count(comments)
        w.published = CloudLimits.second(published)
        w.updated = CloudLimits.second(updated)
        w.savedAt = CloudLimits.second(savedAt)
        w.lastReadAt = CloudLimits.second(lastReadAt)
        w.lastReadChapter = CloudLimits.count(lastReadChapter)
        w.progress = CloudLimits.fraction(progress)
        w.starredAt = CloudLimits.second(starredAt)
        w.flagsAt = CloudLimits.second(flagsAt)
        w.folders = CloudLimits.list(folders.sorted(), 100, 200)
        w.foldersAt = CloudLimits.second(foldersAt)
        let trimmed = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        w.note = trimmed.isEmpty ? nil : CloudLimits.clip(trimmed, 20000)
        w.personalTags = CloudLimits.list(personalTags, 200, 200)
        w.notesAt = CloudLimits.second(notesAt)
        w.wantToRead = nil
        return w
    }

    /// The work as the app compares it: no stamps or device-only flags,
    /// summary lines tidied, folders in order.
    func comparable() -> CloudWork {
        var w = sanitized()
        w.summary = CloudText.lines(w.summary)
        // The app keeps these as numbers, so "not known" reads back as 0.
        w.words = w.words ?? 0
        w.kudos = w.kudos ?? 0
        w.hits = w.hits ?? 0
        w.bookmarks = w.bookmarks ?? 0
        w.comments = w.comments ?? 0
        w.starredAt = nil
        w.flagsAt = nil
        w.foldersAt = nil
        w.notesAt = nil
        w.downloaded = false
        return w
    }
}

extension CloudPosition {
    func sanitized() -> CloudPosition {
        var p = self
        p.chapterIndex = min(max(chapterIndex, 0), 100_000)
        p.paragraphIndex = min(max(paragraphIndex, 0), 10_000_000)
        p.title = CloudLimits.clip(title, 1000)
        p.author = CloudLimits.clip(author, 500)
        p.updatedAt = CloudLimits.second(updatedAt)
        return p
    }
}

extension CloudStat {
    /// A YYYY-MM-DD key.
    static func isDay(_ key: String) -> Bool {
        let chars = Array(key.utf8)
        guard chars.count == 10 else { return false }
        for (i, c) in chars.enumerated() {
            if i == 4 || i == 7 { if c != UInt8(ascii: "-") { return false } }
            else if !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(c) { return false }
        }
        return true
    }

    func sanitized() -> CloudStat {
        var s = self
        s.title = CloudLimits.clip(title, 1000)
        s.author = CloudLimits.clip(author, 500)
        s.fandoms = CloudLimits.list(fandoms, 100)
        s.categories = CloudLimits.list(categories, 10, 100)
        s.relationships = CloudLimits.list(relationships, 200)
        s.rating = CloudLimits.clip(rating, 100)
        s.wordCount = max(0, wordCount)
        s.firstReadAt = CloudLimits.second(firstReadAt)
        s.lastReadAt = CloudLimits.second(lastReadAt)
        var days: [String: Double] = [:]
        // The newest 3660 days (ten years), each within a day.
        for key in daySeconds.keys.filter(Self.isDay).sorted(by: >).prefix(3660) {
            guard let v = daySeconds[key], v.isFinite else { continue }
            days[key] = min(max(v, 0), 86400)
        }
        s.daySeconds = days
        s.totalSeconds = totalSeconds.isFinite ? min(max(totalSeconds, 0), 1e9) : 0
        s.maxProgress = CloudLimits.fraction(maxProgress) ?? 0
        return s
    }
}

// MARK: - Change detection

/// Digests of a work as last agreed with the server: the whole work, and each
/// part that carries an edit stamp. A part that changed on the device since
/// goes out with a fresh stamp, so the edit beats an older one made elsewhere;
/// a part that didn't goes out without one, so the server keeps its own.
struct CloudWorkHashes: Codable, Equatable, Sendable {
    var all: String
    var notes: String
    var star: String
    var flags: String
    var folders: String

    /// Marks a work whose agreed copy isn't what the device holds, so it goes out again.
    static let dirty = CloudWorkHashes(all: "", notes: "", star: "", flags: "", folders: "")
}

enum CloudHash {
    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()

    static func of<T: Encodable>(_ value: T) -> String {
        let data = (try? encoder.encode(value)) ?? Data()
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    static func work(_ w: CloudWork) -> CloudWorkHashes {
        let c = w.comparable()
        struct Notes: Encodable { let note: String?; let tags: [String] }
        struct Flags: Encodable { let pinned: Bool; let following: Bool }
        return CloudWorkHashes(
            all: of(c),
            notes: of(Notes(note: c.note, tags: c.personalTags)),
            star: of([c.starred]),
            flags: of(Flags(pinned: c.pinned, following: c.following)),
            folders: of(c.folders)
        )
    }

    static func position(_ p: CloudPosition) -> String { of(p.sanitized()) }
    static func stat(_ s: CloudStat) -> String { of(s.sanitized()) }
}

// MARK: - Merging the server's answer

enum CloudMerge {
    /// Which stamped parts of a work changed on the device while a request was out.
    struct Changed: OptionSet, Sendable {
        let rawValue: Int
        static let notes = Changed(rawValue: 1)
        static let star = Changed(rawValue: 2)
        static let flags = Changed(rawValue: 4)
        static let folders = Changed(rawValue: 8)
        static let all: Changed = [.notes, .star, .flags, .folders]

        init(rawValue: Int) { self.rawValue = rawValue }

        init(from before: CloudWorkHashes, to now: CloudWorkHashes) {
            var c: Changed = []
            if before.notes != now.notes { c.insert(.notes) }
            if before.star != now.star { c.insert(.star) }
            if before.flags != now.flags { c.insert(.flags) }
            if before.folders != now.folders { c.insert(.folders) }
            self = c
        }
    }

    private static func t(_ d: Date?) -> TimeInterval { d.map { CloudLimits.second($0).timeIntervalSince1970 } ?? -.infinity }

    /// Whether `a` carries newer AO3 details than `b` (the server's `fresherDetails`).
    static func fresherDetails(_ a: CloudWork, than b: CloudWork) -> Bool {
        if t(a.updated) != t(b.updated) { return t(a.updated) > t(b.updated) }
        if (a.chaptersWritten ?? -1) != (b.chaptersWritten ?? -1) { return (a.chaptersWritten ?? -1) > (b.chaptersWritten ?? -1) }
        return (a.hits ?? -1) > (b.hits ?? -1)
    }

    /// The device's work after taking the server's copy in.
    ///
    /// - `known`: the device had synced this work before. Then each stamped
    ///   part (notes, star, pin and follow, folders) is the server's, which
    ///   already holds this device's last edit, unless the device changed it
    ///   while the request was out (`changed`). The first time, the device's
    ///   and the server's copies are joined the way the iCloud backup joins
    ///   two devices (newest note, star and flags OR'd, folders unioned), and
    ///   whatever the server lacks goes back to it on the next request.
    /// - AO3 details come from the fresher copy, the reading place from the
    ///   one read last, and the saved date is the later one, either way.
    static func work(local: CloudWork, server: CloudWork, known: Bool, changed: Changed) -> CloudWork {
        let s = server.sanitized()
        var out = local
        if !fresherDetails(local, than: s) {
            // A tie keeps the server's, like the server does.
            out.title = s.title
            out.author = s.author
            out.authorUsername = s.authorUsername.isEmpty ? local.authorUsername : s.authorUsername
            out.summary = CloudText.lines(local.summary) == CloudText.lines(s.summary) ? local.summary : s.summary
            out.rating = s.rating
            out.warnings = s.warnings
            out.categories = s.categories
            out.fandoms = s.fandoms
            out.characters = s.characters
            out.relationships = s.relationships
            out.freeforms = s.freeforms
            out.language = s.language
            out.words = s.words
            out.chaptersWritten = s.chaptersWritten
            out.chaptersTotal = s.chaptersTotal
            out.complete = s.complete
            out.kudos = s.kudos
            out.hits = s.hits
            out.bookmarks = s.bookmarks
            out.comments = s.comments
            out.published = s.published
            out.updated = s.updated
        }
        out.savedAt = max(CloudLimits.second(local.savedAt), s.savedAt)
        if t(s.lastReadAt) > t(local.lastReadAt) {
            out.lastReadAt = s.lastReadAt
            out.lastReadChapter = s.lastReadChapter
            out.progress = s.progress
        }

        if known {
            if !changed.contains(.notes) { (out.note, out.personalTags, out.notesAt) = (s.note, s.personalTags, s.notesAt) }
            if !changed.contains(.star) { out.starred = s.starred }
            if !changed.contains(.flags) { (out.pinned, out.following) = (s.pinned, s.following) }
            if !changed.contains(.folders) { out.folders = s.folders }
        } else {
            let notes = iCloudSyncManager.mergedNotes(
                local: WorkNotes(note: local.note, personalTags: local.personalTags, updatedAt: local.notesAt),
                other: WorkNotes(note: s.note, personalTags: s.personalTags, updatedAt: s.notesAt)
            )
            (out.note, out.personalTags, out.notesAt) = (notes.note, notes.personalTags, notes.updatedAt)
            out.starred = local.starred || s.starred
            out.pinned = local.pinned || s.pinned
            out.following = local.following || s.following
            out.folders = local.folders + s.folders.filter { !local.folders.contains($0) }
        }
        return out
    }

    /// The reading place moved last; a tie keeps the device's.
    static func position(local: CloudPosition, server: CloudPosition) -> CloudPosition {
        CloudLimits.second(server.updatedAt) > CloudLimits.second(local.updatedAt) ? server : local
    }

    /// Reading time merges like the iCloud backup's: the most for each day,
    /// the widest span of dates, and a total never below the days' sum.
    static func stat(local: CloudStat, server: CloudStat) -> CloudStat {
        var days = local.daySeconds
        for (day, seconds) in server.daySeconds { days[day] = max(days[day] ?? 0, seconds) }
        var out = local
        if out.title.isEmpty { out.title = server.title }
        if out.author.isEmpty { out.author = server.author }
        if out.fandoms.isEmpty { out.fandoms = server.fandoms }
        if out.categories.isEmpty { out.categories = server.categories }
        if out.relationships.isEmpty { out.relationships = server.relationships }
        if out.rating.isEmpty { out.rating = server.rating }
        if out.wordCount <= 0 { out.wordCount = server.wordCount }
        out.firstReadAt = min(local.firstReadAt, server.firstReadAt)
        out.lastReadAt = max(local.lastReadAt, server.lastReadAt)
        out.daySeconds = days
        out.totalSeconds = max(local.totalSeconds, server.totalSeconds, days.values.reduce(0, +))
        out.maxProgress = max(local.maxProgress, server.maxProgress)
        out.workComplete = local.workComplete || server.workComplete
        return out
    }
}
