import Observation
import StoreKit
import SwiftUI

/// Fanficly Cloud+ (#271): the optional subscription that unlocks every app
/// color and icon, and an optional "Fanficly Cloud+" badge on the shared Stats
/// card. Everything for reading stays free; purple, the default, is free for
/// everyone.
///
/// On Apple devices Cloud+ is an auto-renewable App Store subscription
/// (`productIDs`, in the "Fanficly Cloud+" group), set up in App Store Connect;
/// `CloudPlus.storekit` stands in for it when Xcode runs the app. StoreKit
/// checks it on the device. The same Cloud+ is sold on the web, and Fanficly
/// Cloud issues a signed pass for it (`CloudPass`), which every sync brings
/// while the reader is signed in to Fanficly Cloud. Either source unlocks:
/// `CloudPlusStore.isUnlocked` is the one answer every view reads.
enum CloudPlus {
    static let monthlyID = "io.github.yennster.fanficly.cloudplus.monthly"
    static let yearlyID = "io.github.yennster.fanficly.cloudplus.yearly"
    /// Yearly first: the order the plans are offered in.
    static let productIDs = [yearlyID, monthlyID]
    /// The subscription group's name in App Store Connect.
    static let groupName = "Fanficly Cloud+"
    /// The pass's entitlement from Fanficly Cloud (`ent`), shared with Windows.
    static let entitlement = "cloud_plus"
    /// The last known answer, in `UserDefaults` (this device only), so launch
    /// paints the picked color at once. StoreKit's answer replaces it.
    static let cacheKey = "app.cloudPlus"
    /// The last Cloud+ pass from Fanficly Cloud, checked again at each launch.
    static let passKey = "cloud.pass"
    /// Whether a subscriber's shared Stats card shows the badge (default on).
    static let badgeKey = "stats.cloudPlusBadge"
    /// What App Review asks a subscription screen to link to.
    static let privacyURL = URL(string: "https://fanficly.app/privacy")!
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    static let manageURL = URL(string: "https://apps.apple.com/account/subscriptions")!

    /// Whether a color is free without Cloud+.
    static func isFree(_ theme: ColorTheme) -> Bool {
        theme == .defaultTheme
    }

    /// Whether an app icon is free without Cloud+: only purple's. (Not an
    /// overload of `isFree(_:)`, where `.purple` would be ambiguous.)
    static func isFree(icon: AppIconOption) -> Bool {
        icon == .defaultIcon
    }

    /// The theme the app shows: the stored one, or purple while it's locked
    /// (a lapsed subscription, or a choice made on another device).
    static func effective(_ theme: ColorTheme, unlocked: Bool) -> ColorTheme {
        unlocked || isFree(theme) ? theme : .defaultTheme
    }

    /// Demo mode is unlocked, so UI tests and previews reach every color,
    /// unless `-cloudPlusLocked` asks for the locked screen. Nil outside demo
    /// mode, where StoreKit decides.
    static func demoUnlocked(arguments: [String]) -> Bool? {
        guard arguments.contains("-demoMode") else { return nil }
        return !arguments.contains("-cloudPlusLocked")
    }

    /// Whether a current entitlement unlocks: one of the Cloud+ plans, not
    /// refunded. (StoreKit's current entitlements already leave out lapsed
    /// subscriptions and keep ones in a billing grace period.)
    static func unlocks(productID: String, revoked: Bool) -> Bool {
        productIDs.contains(productID) && !revoked
    }

    /// The Fanficly Cloud account a purchase belongs to (StoreKit's
    /// `appAccountToken`), so Fanficly Cloud can tie the subscription to the
    /// account: the signed-in account's id from its pass, or none signed out.
    @MainActor static var appAccountToken: UUID? { CloudPlusStore.shared.pass?.account }

    /// Whether to offer a subscription to Fanficly Cloud: signed in, the
    /// account's pass doesn't already unlock, and not offered yet this run.
    static func needsLink(signedIn: Bool, pass: CloudPass?, tried: Set<String>, key: String, now: Date = .now) -> Bool {
        signedIn && pass?.unlocks(now: now) != true && !tried.contains(key)
    }

    static func linkKey(_ purchase: CloudPlusPurchase, account: UUID?) -> String {
        "\(account?.uuidString ?? "-")/\(purchase.originalID)"
    }

    /// "$3.99 a month" for the plan's button; the price is the App Store's,
    /// in the reader's own currency.
    static func priceLabel(_ product: Product) -> String {
        guard let period = product.subscription?.subscriptionPeriod else { return product.displayPrice }
        switch (period.unit, period.value) {
        case (.year, 1): return String(localized: "\(product.displayPrice) a year")
        case (.month, 1): return String(localized: "\(product.displayPrice) a month")
        default: return product.displayPrice
        }
    }
}

/// A current App Store subscription to Cloud+, as Fanficly Cloud needs it
/// to link the subscription to an account: the original transaction id and
/// the App Store's signed record of the transaction, which only this Apple
/// Account's devices hold.
struct CloudPlusPurchase: Equatable, Sendable {
    let originalID: UInt64
    let signedTransaction: String
}

/// Cloud+'s state and the App Store calls behind it. One for the app
/// (`shared`); views read it directly, so it also works in the App Clip,
/// which never sells it.
@MainActor
@Observable
final class CloudPlusStore {
    static let shared = CloudPlusStore()

    /// Whether Fanficly Cloud+ is on: an App Store subscription, or a
    /// current pass from Fanficly Cloud (Cloud+ bought on the web, or on
    /// another device's App Store account). Demo mode decides on its own.
    var isUnlocked: Bool {
        demoUnlocked ?? (storeUnlocked || pass?.unlocks() == true)
    }
    /// StoreKit's answer for this Apple Account.
    private(set) var storeUnlocked: Bool
    /// The signed-in Fanficly Cloud account's pass, if it checks out.
    private(set) var pass: CloudPass?
    /// The plans with their local prices, yearly first, once the App Store
    /// has answered.
    private(set) var products: [Product] = []
    /// The App Store answered and had no plans (or couldn't be reached).
    private(set) var productUnavailable = false
    private(set) var isBusy = false
    /// A message for an alert: a pending purchase, a failure, nothing to restore.
    var notice: String?

    private let defaults: UserDefaults
    private let demoUnlocked: Bool?
    @ObservationIgnored private var updates: Task<Void, Never>?
    /// Counts unlocks seen as they happen (a purchase), so a check that
    /// started before one can't lock the app again when it ends.
    @ObservationIgnored private var unlockCount = 0
    /// Purchases already offered to Fanficly Cloud this run, per account.
    @ObservationIgnored private var linksTried: Set<String> = []
    /// Whether a sync brought the account's pass this run, so the link
    /// check doesn't go by a pass saved on an earlier run.
    @ObservationIgnored private var passFromSync = false

    init(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.defaults = defaults
        demoUnlocked = CloudPlus.demoUnlocked(arguments: arguments)
        storeUnlocked = defaults.bool(forKey: CloudPlus.cacheKey)
        pass = demoUnlocked == nil ? defaults.string(forKey: CloudPlus.passKey).flatMap { CloudPass.verify($0) } : nil
    }

    /// Takes the pass from a Fanficly Cloud sync (nil: signed out, or the
    /// server had none to give). A pass that doesn't check out counts as none.
    func applyPass(_ token: String?) {
        let verified = token.flatMap { CloudPass.verify($0) }
        if pass != verified { pass = verified }
        defaults.set(verified == nil ? nil : token, forKey: CloudPlus.passKey)
        if token == nil {
            passFromSync = false
            linksTried.removeAll()
        } else {
            passFromSync = true
            #if !APP_CLIP
            if storeUnlocked { Task { await linkCurrentPurchase() } }
            #endif
        }
    }

    /// At launch: checks what this Apple Account is subscribed to and listens
    /// for changes made elsewhere (another device, a family member's, an Ask
    /// to Buy approval, a renewal, a lapse or a refund). Once; not in demo
    /// mode or the App Clip.
    func start() {
        #if !APP_CLIP
        guard updates == nil, demoUnlocked == nil else { return }
        // StoreKit's sequences are walked off the main actor (their
        // iterators aren't Sendable), and only the answer comes back to it.
        updates = Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result, CloudPlus.productIDs.contains(transaction.productID) {
                    await transaction.finish()
                }
                await self?.refresh()
            }
        }
        Task { await refresh() }
        #endif
    }

    /// Asks StoreKit (on the device; it works offline) whether Cloud+ is current.
    func refresh() async {
        guard demoUnlocked == nil else { return }
        let unlocksBefore = unlockCount
        let purchase = await Self.currentPurchase()
        let owned = purchase != nil
        // A purchase that finished while this check ran wins over its "no".
        if !owned && unlockCount != unlocksBefore { return }
        setUnlocked(owned)
        #if !APP_CLIP
        if let purchase, passFromSync { linkIfNeeded(purchase) }
        #endif
    }

    /// After signing in to Fanficly Cloud: a subscription this Apple Account
    /// already has joins the account.
    func linkAfterSignIn() async {
        #if !APP_CLIP
        guard storeUnlocked else { return }
        await linkCurrentPurchase()
        #endif
    }

    #if !APP_CLIP
    private func linkCurrentPurchase() async {
        guard demoUnlocked == nil, let purchase = await Self.currentPurchase() else { return }
        linkIfNeeded(purchase)
    }

    private func linkIfNeeded(_ purchase: CloudPlusPurchase) {
        let key = CloudPlus.linkKey(purchase, account: pass?.account)
        guard CloudPlus.needsLink(signedIn: CloudSync.shared.isSignedIn, pass: pass, tried: linksTried, key: key) else { return }
        linksTried.insert(key)
        Task { await CloudSync.shared.linkPurchase(purchase, context: FanficlyApp.sharedModelContainer.mainContext) }
    }
    #endif

    /// The current, verified entitlement that unlocks, if there is one.
    nonisolated private static func currentPurchase() async -> CloudPlusPurchase? {
        #if APP_CLIP
        return nil
        #else
        var found: CloudPlusPurchase?
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               CloudPlus.unlocks(productID: transaction.productID, revoked: transaction.revocationDate != nil) {
                found = CloudPlusPurchase(originalID: transaction.originalID, signedTransaction: result.jwsRepresentation)
            }
        }
        return found
        #endif
    }

    /// Loads the plans and their prices for the subscribe buttons.
    func loadProducts() async {
        guard products.isEmpty, demoUnlocked == nil else { return }
        #if APP_CLIP
        productUnavailable = true
        #else
        productUnavailable = false
        do {
            let found = try await Product.products(for: CloudPlus.productIDs)
            products = CloudPlus.productIDs.compactMap { id in found.first { $0.id == id } }
            productUnavailable = products.isEmpty
        } catch {
            productUnavailable = true
        }
        #endif
    }

    /// Subscribes through SwiftUI's `purchase` action (it finds the window for
    /// the App Store's sheet on iPhone, iPad and Mac).
    func buy(_ product: Product, with purchase: PurchaseAction) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        var options: Set<Product.PurchaseOption> = []
        if let token = CloudPlus.appAccountToken { options.insert(.appAccountToken(token)) }
        do {
            switch try await purchase(product, options: options) {
            case .success(let verification):
                guard case .verified(let transaction) = verification else {
                    notice = String(localized: "The App Store couldn't confirm the subscription. Try Restore Purchases in a moment.")
                    return false
                }
                await transaction.finish()
                setUnlocked(true)
                #if !APP_CLIP
                linkIfNeeded(CloudPlusPurchase(originalID: transaction.originalID,
                                               signedTransaction: verification.jwsRepresentation))
                #endif
                return true
            case .pending:
                notice = String(localized: "Your subscription is waiting for approval. Fanficly unlocks as soon as it goes through.")
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            notice = error.localizedDescription
        }
        return false
    }

    /// Restore Purchases: syncs with the App Store, then checks again.
    func restore() async {
        guard !isBusy, demoUnlocked == nil else { return }
        isBusy = true
        defer { isBusy = false }
        linksTried.removeAll()
        do {
            try await AppStore.sync()
        } catch StoreKitError.userCancelled {
            return
        } catch {
            notice = error.localizedDescription
            return
        }
        await refresh()
        if !isUnlocked {
            notice = String(localized: "No current Fanficly Cloud+ subscription was found for this Apple Account.")
        }
    }

    private func setUnlocked(_ value: Bool) {
        if value { unlockCount += 1 }
        if storeUnlocked != value { storeUnlocked = value }
        defaults.set(value, forKey: CloudPlus.cacheKey)
    }
}
