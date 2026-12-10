import Observation
import StoreKit
import SwiftUI

/// Fanficly Supporter (#271): an optional, one-time purchase, like a tip jar,
/// that unlocks every app color and icon and an optional "Fanficly Supporter"
/// badge on the shared Stats card. Everything for reading stays free; purple,
/// the default, is free for everyone.
///
/// It's an App Store non-consumable (`productID`), set up in App Store
/// Connect; `Supporter.storekit` stands in for it when Xcode runs the app.
/// StoreKit checks the purchase on the device, so nothing goes to a Fanficly
/// server (there isn't one). The Windows app sells the same unlock as a
/// Microsoft Store durable add-on (`SupporterUnlock.cs`).
enum Supporter {
    static let productID = "io.github.yennster.fanficly.supporter"
    /// The last known answer, in `UserDefaults` (this device only), so launch
    /// paints the picked color at once. StoreKit's answer replaces it.
    static let cacheKey = "app.supporterUnlocked"
    /// Whether a supporter's shared Stats card shows the badge (default on).
    static let badgeKey = "stats.supporterBadge"

    /// Whether a theme (color or icon) is free without the unlock.
    static func isFree(_ theme: ColorTheme) -> Bool {
        theme == .defaultTheme
    }

    /// The theme the app shows: the stored one, or purple while it's locked
    /// (a refund, or a choice synced from a device that bought it).
    static func effective(_ theme: ColorTheme, unlocked: Bool) -> ColorTheme {
        unlocked || isFree(theme) ? theme : .defaultTheme
    }

    /// Demo mode is unlocked, so UI tests and previews reach every color,
    /// unless `-supporterLocked` asks for the locked screen. Nil outside demo
    /// mode, where StoreKit decides.
    static func demoUnlocked(arguments: [String]) -> Bool? {
        guard arguments.contains("-demoMode") else { return nil }
        return !arguments.contains("-supporterLocked")
    }

    /// Whether a current entitlement unlocks: this product, not refunded.
    static func unlocks(productID: String, revoked: Bool) -> Bool {
        productID == Self.productID && !revoked
    }
}

/// The unlock's state and the App Store calls behind it. One for the app
/// (`shared`); views read it directly, so it also works in the App Clip,
/// which never sells it.
@MainActor
@Observable
final class SupporterStore {
    static let shared = SupporterStore()

    private(set) var isUnlocked: Bool
    /// The product with its local price, once the App Store has answered.
    private(set) var product: Product?
    /// The App Store answered and had no product (or couldn't be reached).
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

    init(defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.defaults = defaults
        demoUnlocked = Supporter.demoUnlocked(arguments: arguments)
        isUnlocked = demoUnlocked ?? defaults.bool(forKey: Supporter.cacheKey)
    }

    /// At launch: checks what this Apple Account owns and listens for
    /// purchases made elsewhere (another device, a family member's, an Ask to
    /// Buy approval) and for refunds. Once; not in demo mode or the App Clip.
    func start() {
        #if !APP_CLIP
        guard updates == nil, demoUnlocked == nil else { return }
        // StoreKit's sequences are walked off the main actor (their
        // iterators aren't Sendable), and only the answer comes back to it.
        updates = Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result, transaction.productID == Supporter.productID {
                    await transaction.finish()
                }
                await self?.refresh()
            }
        }
        Task { await refresh() }
        #endif
    }

    /// Asks StoreKit (on the device; it works offline) whether the unlock is owned.
    func refresh() async {
        guard demoUnlocked == nil else { return }
        let unlocksBefore = unlockCount
        let owned = await Self.ownsUnlock()
        // A purchase that finished while this check ran wins over its "no".
        if !owned && unlockCount != unlocksBefore { return }
        setUnlocked(owned)
    }

    /// Whether a current, verified entitlement unlocks.
    nonisolated private static func ownsUnlock() async -> Bool {
        #if APP_CLIP
        return false
        #else
        var owned = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               Supporter.unlocks(productID: transaction.productID, revoked: transaction.revocationDate != nil) {
                owned = true
            }
        }
        return owned
        #endif
    }

    /// Loads the product and its price for the Unlock button.
    func loadProduct() async {
        guard product == nil, demoUnlocked == nil else { return }
        #if APP_CLIP
        productUnavailable = true
        #else
        productUnavailable = false
        do {
            product = try await Product.products(for: [Supporter.productID]).first
            productUnavailable = product == nil
        } catch {
            productUnavailable = true
        }
        #endif
    }

    /// Buys the unlock through SwiftUI's `purchase` action (it finds the
    /// window for the App Store's sheet on iPhone, iPad and Mac).
    func buy(with purchase: PurchaseAction) async -> Bool {
        guard let product, !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        do {
            switch try await purchase(product) {
            case .success(.verified(let transaction)):
                await transaction.finish()
                setUnlocked(true)
                return true
            case .success(.unverified(_, _)):
                notice = String(localized: "The App Store couldn't confirm the purchase. Try Restore Purchase in a moment.")
            case .pending:
                notice = String(localized: "Your purchase is waiting for approval. Fanficly unlocks as soon as it goes through.")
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

    /// Restore Purchase: syncs with the App Store, then checks again.
    func restore() async {
        guard !isBusy, demoUnlocked == nil else { return }
        isBusy = true
        defer { isBusy = false }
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
            notice = String(localized: "No Fanficly Supporter purchase was found for this Apple Account.")
        }
    }

    private func setUnlocked(_ value: Bool) {
        if value { unlockCount += 1 }
        if isUnlocked != value { isUnlocked = value }
        defaults.set(value, forKey: Supporter.cacheKey)
    }
}
