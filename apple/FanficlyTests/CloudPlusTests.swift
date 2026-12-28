import XCTest
@testable import Fanficly

/// Fanficly Cloud+ (#271): the optional subscription for colors and icons.
@MainActor
final class CloudPlusTests: XCTestCase {
    /// Fresh, empty defaults for one test, removed when it ends.
    private func makeDefaults() -> UserDefaults {
        let suite = "CloudPlusTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return defaults
    }

    func test_productsAndKeys_matchTheStoreSetupCloudAndWindows() {
        // App Store Connect's product IDs, Fanficly Cloud's entitlement, and
        // the Windows app's keys.
        XCTAssertEqual(CloudPlus.yearlyID, "io.github.yennster.fanficly.cloudplus.yearly")
        XCTAssertEqual(CloudPlus.monthlyID, "io.github.yennster.fanficly.cloudplus.monthly")
        XCTAssertEqual(CloudPlus.productIDs, [CloudPlus.yearlyID, CloudPlus.monthlyID])
        XCTAssertEqual(CloudPlus.groupName, "Fanficly Cloud+")
        XCTAssertEqual(CloudPlus.entitlement, "cloud_plus")
        XCTAssertEqual(CloudPlus.cacheKey, "app.cloudPlus")
        XCTAssertEqual(CloudPlus.passKey, "cloud.pass")
        XCTAssertEqual(CloudPlus.badgeKey, "stats.cloudPlusBadge")
    }

    func test_onlyPurpleIsFree() {
        XCTAssertTrue(CloudPlus.isFree(.purple))
        for theme in ColorTheme.allCases where theme != .purple {
            XCTAssertFalse(CloudPlus.isFree(theme), "\(theme)")
        }
    }

    func test_onlyPurplesIconIsFree() {
        XCTAssertTrue(CloudPlus.isFree(icon: .purple))
        for icon in AppIconOption.allCases where icon != .purple {
            XCTAssertFalse(CloudPlus.isFree(icon: icon), "\(icon)")
        }
    }

    func test_lockedShowsPurple_unlockedShowsTheChoice() {
        for theme in ColorTheme.allCases {
            XCTAssertEqual(CloudPlus.effective(theme, unlocked: true), theme)
            XCTAssertEqual(CloudPlus.effective(theme, unlocked: false), .purple)
        }
    }

    func test_eitherPlanUnlocks_aRefundOrOtherProductDoesNot() {
        for id in CloudPlus.productIDs {
            XCTAssertTrue(CloudPlus.unlocks(productID: id, revoked: false), id)
            XCTAssertFalse(CloudPlus.unlocks(productID: id, revoked: true), id)
        }
        XCTAssertFalse(CloudPlus.unlocks(productID: "io.github.yennster.fanficly.supporter", revoked: false))
    }

    func test_noAccountTokenSignedOut() {
        // Signed in, it's the Fanficly Cloud account in the pass (CloudSyncTests).
        CloudPlusStore.shared.applyPass(nil)
        XCTAssertNil(CloudPlus.appAccountToken)
    }

    func test_purchaseLinks_onlyWhileSignedIn_withoutCloudPlus_oncePerAccount() {
        let purchase = CloudPlusPurchase(originalID: 42, signedTransaction: "jws")
        let account = UUID()
        let key = CloudPlus.linkKey(purchase, account: account)
        let now = Date()
        let plus = CloudPass(account: account, entitlements: [CloudPlus.entitlement], expiresAt: now.addingTimeInterval(3600))
        let lapsed = CloudPass(account: account, entitlements: [CloudPlus.entitlement], expiresAt: now.addingTimeInterval(-1))
        let free = CloudPass(account: account, entitlements: [], expiresAt: now.addingTimeInterval(3600))
        XCTAssertFalse(CloudPlus.needsLink(signedIn: false, pass: nil, tried: [], key: key, now: now), "signed out")
        XCTAssertTrue(CloudPlus.needsLink(signedIn: true, pass: nil, tried: [], key: key, now: now), "no pass yet")
        XCTAssertTrue(CloudPlus.needsLink(signedIn: true, pass: free, tried: [], key: key, now: now), "bought before signing in")
        XCTAssertTrue(CloudPlus.needsLink(signedIn: true, pass: lapsed, tried: [], key: key, now: now), "the pass ran out")
        XCTAssertFalse(CloudPlus.needsLink(signedIn: true, pass: plus, tried: [], key: key, now: now), "the account already has Cloud+")
        XCTAssertFalse(CloudPlus.needsLink(signedIn: true, pass: free, tried: [key], key: key, now: now), "once a run")
        XCTAssertNotEqual(key, CloudPlus.linkKey(purchase, account: UUID()), "another account asks again")
    }

    func test_subscriptionLinks_areHTTPS() {
        for url in [CloudPlus.privacyURL, CloudPlus.termsURL, CloudPlus.manageURL] {
            XCTAssertEqual(url.scheme, "https", url.absoluteString)
        }
    }

    func test_passMovesFromDefaultsToTheKeychain() {
        let defaults = makeDefaults()
        defaults.set("a.b.c", forKey: CloudPlus.passKey)
        let passes = TestPassStore()
        _ = CloudPlusStore(defaults: defaults, arguments: [], passStore: passes, signedIn: true)
        XCTAssertNil(defaults.string(forKey: CloudPlus.passKey))
        XCTAssertEqual(passes.token, "a.b.c")
    }

    func test_aPassThatDoesntCheckOut_isNotKept() {
        let passes = TestPassStore()
        passes.token = "old.pass.token"
        let store = CloudPlusStore(defaults: makeDefaults(), arguments: [], passStore: passes, signedIn: true)
        store.applyPass("not.a.pass")
        XCTAssertNil(store.pass)
        XCTAssertNil(passes.token)
    }

    func test_newInstall_isLocked() {
        let defaults = makeDefaults()
        let store = CloudPlusStore(defaults: defaults, arguments: [])
        XCTAssertFalse(store.isUnlocked)
    }

    func test_launch_usesTheLastKnownAnswer() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: CloudPlus.cacheKey)
        XCTAssertTrue(CloudPlusStore(defaults: defaults, arguments: []).isUnlocked)
        defaults.set(false, forKey: CloudPlus.cacheKey)
        XCTAssertFalse(CloudPlusStore(defaults: defaults, arguments: []).isUnlocked)
    }

    func test_demoMode_isUnlockedUnlessAskedForTheLockedScreen() {
        XCTAssertNil(CloudPlus.demoUnlocked(arguments: []))
        XCTAssertEqual(CloudPlus.demoUnlocked(arguments: ["-demoMode"]), true)
        XCTAssertEqual(CloudPlus.demoUnlocked(arguments: ["-demoMode", "-cloudPlusLocked"]), false)
        let defaults = makeDefaults()
        // Demo mode ignores what a real run stored.
        defaults.set(false, forKey: CloudPlus.cacheKey)
        XCTAssertTrue(CloudPlusStore(defaults: defaults, arguments: ["-demoMode"]).isUnlocked)
        defaults.set(true, forKey: CloudPlus.cacheKey)
        XCTAssertFalse(CloudPlusStore(defaults: defaults, arguments: ["-demoMode", "-cloudPlusLocked"]).isUnlocked)
    }

    func test_unlockSheet_listsEachFeatureOnce_withCurrentCounts() {
        let features = CloudPlus.features
        XCTAssertEqual(features.map(\.id), ["colors", "icons", "badge", "edits", "extension", "shelves", "stats"])
        XCTAssertEqual(Set(features.map(\.symbol)).count, features.count, "each row has its own symbol")
        let details = features.map { String(localized: $0.detail) }
        XCTAssertTrue(details[0].hasPrefix("\(ColorTheme.allCases.count) colors"), details[0])
        XCTAssertTrue(details[1].hasPrefix("\(AppIconOption.allCases.count) icons"), details[1])
    }

    func test_plans_nameTheirPeriod_inPriceAndTerms() {
        let yearly = CloudPlusPlan(id: CloudPlus.yearlyID, period: .year, displayPrice: "$24.99")
        let monthly = CloudPlusPlan(id: CloudPlus.monthlyID, period: .month, displayPrice: "$2.99")
        XCTAssertEqual(String(localized: yearly.name), "Yearly")
        XCTAssertEqual(String(localized: monthly.name), "Monthly")
        XCTAssertEqual(yearly.priceLabel, "$24.99 a year")
        XCTAssertEqual(monthly.priceLabel, "$2.99 a month")
        // App Review: the period and how to cancel, on the screen that sells.
        XCTAssertTrue(yearly.renewalTerms.contains("renews every year"), yearly.renewalTerms)
        XCTAssertTrue(monthly.renewalTerms.contains("renews every month"), monthly.renewalTerms)
        for plan in [yearly, monthly] {
            XCTAssertTrue(plan.renewalTerms.contains("24 hours before the end of the period"), plan.renewalTerms)
        }
    }

    func test_demoPlans_yearlyFirst_andOnlyOnTheLockedDemoScreen() {
        XCTAssertEqual(CloudPlus.demoPlans.map(\.id), CloudPlus.productIDs)
        XCTAssertEqual(CloudPlus.demoPlans.map(\.period), [.year, .month])
        let defaults = makeDefaults()
        let demo = CloudPlusStore(defaults: defaults, arguments: ["-demoMode", "-cloudPlusLocked"])
        XCTAssertEqual(demo.plans, CloudPlus.demoPlans)
        XCTAssertTrue(demo.plans.allSatisfy { demo.product(for: $0) == nil }, "demo mode never sells")
        // A real run offers only what the App Store answered: nothing yet.
        XCTAssertEqual(CloudPlusStore(defaults: defaults, arguments: []).plans, [])
    }

    func test_theStoreKitTestFile_sellsTheSamePlans() throws {
        // CloudPlus.storekit, which Xcode's Run uses, must name the real plans.
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CloudPlus.storekit")
        guard let data = try? Data(contentsOf: file) else {
            throw XCTSkip("The source tree isn't readable from this test run")
        }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual((json["products"] as? [Any])?.count, 0, "Cloud+ is only a subscription")
        let groups = try XCTUnwrap(json["subscriptionGroups"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups.first?["name"] as? String, CloudPlus.groupName)
        let plans = try XCTUnwrap(groups.first?["subscriptions"] as? [[String: Any]])
        XCTAssertEqual(Set(plans.compactMap { $0["productID"] as? String }), Set(CloudPlus.productIDs))
        for plan in plans {
            XCTAssertEqual(plan["type"] as? String, "RecurringSubscription")
            let period = plan["recurringSubscriptionPeriod"] as? String
            XCTAssertEqual(period, plan["productID"] as? String == CloudPlus.yearlyID ? "P1Y" : "P1M")
        }
    }
}
