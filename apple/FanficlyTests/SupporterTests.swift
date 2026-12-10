import XCTest
@testable import Fanficly

/// Fanficly Supporter (#271): the optional unlock for colors and icons.
@MainActor
final class SupporterTests: XCTestCase {
    /// Fresh, empty defaults for one test, removed when it ends.
    private func makeDefaults() -> UserDefaults {
        let suite = "SupporterTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    func test_productAndKeys_matchTheStoreSetupAndWindows() {
        // App Store Connect's product ID, and the Windows app's cache key.
        XCTAssertEqual(Supporter.productID, "io.github.yennster.fanficly.supporter")
        XCTAssertEqual(Supporter.cacheKey, "app.supporterUnlocked")
        XCTAssertEqual(Supporter.badgeKey, "stats.supporterBadge")
    }

    func test_onlyPurpleIsFree() {
        XCTAssertTrue(Supporter.isFree(.purple))
        for theme in ColorTheme.allCases where theme != .purple {
            XCTAssertFalse(Supporter.isFree(theme), "\(theme)")
        }
    }

    func test_lockedShowsPurple_unlockedShowsTheChoice() {
        for theme in ColorTheme.allCases {
            XCTAssertEqual(Supporter.effective(theme, unlocked: true), theme)
            XCTAssertEqual(Supporter.effective(theme, unlocked: false), .purple)
        }
    }

    func test_aRefundedOrOtherProductDoesNotUnlock() {
        XCTAssertTrue(Supporter.unlocks(productID: Supporter.productID, revoked: false))
        XCTAssertFalse(Supporter.unlocks(productID: Supporter.productID, revoked: true))
        XCTAssertFalse(Supporter.unlocks(productID: "io.github.yennster.fanficly.other", revoked: false))
    }

    func test_newInstall_isLocked() {
        let defaults = makeDefaults()
        let store = SupporterStore(defaults: defaults, arguments: [])
        XCTAssertFalse(store.isUnlocked)
    }

    func test_launch_usesTheLastKnownAnswer() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: Supporter.cacheKey)
        XCTAssertTrue(SupporterStore(defaults: defaults, arguments: []).isUnlocked)
        defaults.set(false, forKey: Supporter.cacheKey)
        XCTAssertFalse(SupporterStore(defaults: defaults, arguments: []).isUnlocked)
    }

    func test_demoMode_isUnlockedUnlessAskedForTheLockedScreen() {
        XCTAssertNil(Supporter.demoUnlocked(arguments: []))
        XCTAssertEqual(Supporter.demoUnlocked(arguments: ["-demoMode"]), true)
        XCTAssertEqual(Supporter.demoUnlocked(arguments: ["-demoMode", "-supporterLocked"]), false)
        let defaults = makeDefaults()
        // Demo mode ignores what a real run stored.
        defaults.set(false, forKey: Supporter.cacheKey)
        XCTAssertTrue(SupporterStore(defaults: defaults, arguments: ["-demoMode"]).isUnlocked)
        defaults.set(true, forKey: Supporter.cacheKey)
        XCTAssertFalse(SupporterStore(defaults: defaults, arguments: ["-demoMode", "-supporterLocked"]).isUnlocked)
    }

    func test_theStoreKitTestFile_sellsTheSameProduct() throws {
        // Supporter.storekit, which Xcode's Run uses, must name the real product.
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Supporter.storekit")
        guard let data = try? Data(contentsOf: file) else {
            throw XCTSkip("The source tree isn't readable from this test run")
        }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let products = try XCTUnwrap(json["products"] as? [[String: Any]])
        XCTAssertEqual(products.count, 1)
        XCTAssertEqual(products.first?["productID"] as? String, Supporter.productID)
        XCTAssertEqual(products.first?["type"] as? String, "NonConsumable")
        XCTAssertEqual(products.first?["displayPrice"] as? String, "4.99")
    }
}
