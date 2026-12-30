import XCTest
import SQLite3
import SwiftData
@testable import Fanficly

/// A store that can't be opened is moved aside instead of crashing every launch.
@MainActor
final class AppSchemaRecoveryTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("schema-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func test_moveAside_renamesTheStoreAndItsSideFiles() throws {
        let store = dir.appendingPathComponent("default.store")
        for suffix in ["", "-wal", "-shm"] {
            try Data("x".utf8).write(to: URL(fileURLWithPath: store.path + suffix))
        }
        XCTAssertNil(AppSchema.moveAside(dir.appendingPathComponent("missing.store")))
        let moved = AppSchema.moveAside(store, now: Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(moved?.lastPathComponent, "default.store.damaged-1000")
        for suffix in ["", "-wal", "-shm"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: store.path + suffix))
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.path + ".damaged-1000" + suffix))
        }
    }

    func test_openContainer_replacesAnUnreadableStore() throws {
        let store = dir.appendingPathComponent("default.store")
        try Data(repeating: 0xAB, count: 4096).write(to: store)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "schema-\(UUID().uuidString)"))
        defaults.set(Date(), forKey: iCloudSyncManager.lastRestoredStampKey)
        let container = AppSchema.openContainer(ModelConfiguration(url: store, cloudKitDatabase: .none), defaults: defaults, cloudSyncState: nil)
        XCTAssertNoThrow(try container.mainContext.fetch(FetchDescriptor<Work>()))
        XCTAssertNotNil(defaults.string(forKey: AppSchema.movedAsideKey))
        XCTAssertFalse(defaults.bool(forKey: AppSchema.openFailedKey))
        // The backup restores into the new library on the next check.
        XCTAssertNil(defaults.object(forKey: iCloudSyncManager.lastRestoredStampKey))
    }

    func test_isDamaged_onlyForWhatSQLiteCantRead() throws {
        let junk = dir.appendingPathComponent("junk.store")
        try Data(repeating: 0xAB, count: 4096).write(to: junk)
        XCTAssertTrue(AppSchema.isDamaged(junk))
        XCTAssertFalse(AppSchema.isDamaged(dir.appendingPathComponent("missing.store")))
        let good = dir.appendingPathComponent("good.store")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(good.path, &db), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE t (x INTEGER)", nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        XCTAssertFalse(AppSchema.isDamaged(good))
    }
}
