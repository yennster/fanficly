import Foundation
import SQLite3
import SwiftData

/// Every SwiftData model, for the app's container and the App Clip's (#292),
/// so the two can't drift apart.
enum AppSchema {
    static var schema: Schema {
        Schema([
            Work.self,
            Chapter.self,
            TagRecord.self,
            BookmarkRecord.self,
            SubscriptionRecord.self,
            SavedSearch.self,
            ReadingProgress.self,
            SavedFilter.self,
            RecentlyViewed.self,
            HiddenWork.self,
            CustomFolder.self,
            FollowedAuthor.self,
            ReadingStat.self,
            BlockedTerm.self,
        ])
    }
}

extension AppSchema {
    /// Set to the damaged store's new file name when a launch had to move it
    /// aside; the app tells the reader once and clears it.
    static let movedAsideKey = "store.movedAside"
    /// Set while the store couldn't be opened and the library lives in memory
    /// this run; cleared by the next launch that opens it.
    static let openFailedKey = "store.openFailed"

    /// Opens the store. A store that is damaged (SQLite can't read it) is moved
    /// aside with its -wal and -shm files and a new one opened in its place, so
    /// the app starts instead of crashing at every launch. Any other failure (a
    /// full disk, a migration this build can't do) moves and deletes nothing:
    /// the library lives in memory this run and the file waits for a fix.
    static func openContainer(_ config: ModelConfiguration, defaults: UserDefaults = .standard,
                              cloudSyncState: URL? = CloudSync.defaultStateURL) -> ModelContainer {
        if let container = try? ModelContainer(for: schema, configurations: config) {
            defaults.removeObject(forKey: openFailedKey)
            return container
        }
        if !config.isStoredInMemoryOnly, isDamaged(config.url), let moved = moveAside(config.url) {
            // Fanficly Cloud's last agreement and the backup's restore stamp
            // describe the old library: forgotten, sync and the backup fill
            // the new one again instead of reading it as deletions.
            if let cloudSyncState { try? FileManager.default.removeItem(at: cloudSyncState) }
            defaults.removeObject(forKey: iCloudSyncManager.lastRestoredStampKey)
            defaults.set(moved.lastPathComponent, forKey: movedAsideKey)
            if let container = try? ModelContainer(for: schema, configurations: config) { return container }
        }
        defaults.set(true, forKey: openFailedKey)
        return try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// Whether SQLite itself finds the file damaged: not a database, or a
    /// failed quick check. A file it can't open for another reason (locked,
    /// missing, no permission) isn't damaged.
    static func isDamaged(_ store: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: store.path) else { return false }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(store.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return false }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        let prepared = sqlite3_prepare_v2(db, "PRAGMA quick_check", -1, &statement, nil)
        if prepared == SQLITE_NOTADB || prepared == SQLITE_CORRUPT { return true }
        guard prepared == SQLITE_OK else { return false }
        let step = sqlite3_step(statement)
        if step == SQLITE_NOTADB || step == SQLITE_CORRUPT { return true }
        guard step == SQLITE_ROW, let text = sqlite3_column_text(statement, 0) else { return false }
        return String(cString: text) != "ok"
    }

    /// Renames the store to "<name>.damaged-<time>", then its side files with
    /// it. Nil, with nothing changed, when the store itself can't be moved;
    /// nothing is ever deleted.
    static func moveAside(_ store: URL, now: Date = Date()) -> URL? {
        let fm = FileManager.default
        let aside = URL(fileURLWithPath: store.path + ".damaged-\(Int(now.timeIntervalSince1970))")
        do { try fm.moveItem(at: store, to: aside) } catch { return nil }
        for suffix in ["-wal", "-shm"] where fm.fileExists(atPath: store.path + suffix) {
            try? fm.moveItem(at: URL(fileURLWithPath: store.path + suffix), to: URL(fileURLWithPath: aside.path + suffix))
        }
        return aside
    }
}
