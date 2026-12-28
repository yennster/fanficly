import Foundation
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

    /// Opens the store. One that can't be opened (damaged, or from a build it
    /// can't migrate) is moved aside with its -wal and -shm files and a new one
    /// opened in its place, so the app starts instead of crashing at every
    /// launch. If even that fails, the library lives in memory until the next
    /// launch.
    static func openContainer(_ config: ModelConfiguration, defaults: UserDefaults = .standard) -> ModelContainer {
        if let container = try? ModelContainer(for: schema, configurations: config) { return container }
        if config.isStoredInMemoryOnly {
            return try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        }
        let moved = moveAside(config.url)
        // What Fanficly Cloud last agreed with described the old library: kept,
        // the next sync would send every work in it as deleted. Forgotten, the
        // server sends the whole library back.
        if let state = CloudSync.defaultStateURL { try? FileManager.default.removeItem(at: state) }
        defaults.set(moved?.lastPathComponent ?? config.url.lastPathComponent, forKey: movedAsideKey)
        if let container = try? ModelContainer(for: schema, configurations: config) { return container }
        return try! ModelContainer(for: schema, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    }

    /// Renames the store and its side files to "<name>.damaged-<time>"; the new name, or nil if nothing moved.
    static func moveAside(_ store: URL, now: Date = Date()) -> URL? {
        let fm = FileManager.default
        let stamp = Int(now.timeIntervalSince1970)
        var movedMain: URL?
        for suffix in ["", "-wal", "-shm"] {
            let from = URL(fileURLWithPath: store.path + suffix)
            guard fm.fileExists(atPath: from.path) else { continue }
            let to = URL(fileURLWithPath: store.path + ".damaged-\(stamp)" + suffix)
            do {
                try fm.moveItem(at: from, to: to)
                if suffix.isEmpty { movedMain = to }
            } catch {
                try? fm.removeItem(at: from)
            }
        }
        return movedMain
    }
}
