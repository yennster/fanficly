using Fanficly.App.Shell;
using Fanficly.Core;
using Windows.Services.Store;

namespace Fanficly.App.Platform;

/// <summary>
/// Fanficly Supporter's state and the Microsoft Store calls behind it (#271;
/// the Swift <c>SupporterStore</c>). The unlock is a durable add-on whose
/// Product ID is <see cref="SupporterUnlock.AddOnToken"/>; the Store keeps its
/// license with the Microsoft account, so a second PC (or a reinstall) gets
/// it back at the next launch with no Restore button. Launch starts from the
/// cached answer (<see cref="SupporterUnlock.CacheKey"/>) and the license
/// check replaces it. An unpackaged run has no Store: it stays as cached.
/// Everything runs on the UI thread.
/// </summary>
public static class SupporterStore
{
    public enum PurchaseOutcome { Unlocked, Cancelled, Failed }

    private static StoreContext? _context;
    private static StoreProduct? _product;
    private static bool _listening;

    public static bool IsUnlocked { get; private set; }

    /// <summary>The add-on's price in the reader's currency, once the Store answered.</summary>
    public static string? Price => _product?.Price?.FormattedPrice;

    /// <summary>The Store answered without the add-on, or couldn't be reached.</summary>
    public static bool ProductUnavailable { get; private set; }

    /// <summary>Raised on the UI thread when <see cref="IsUnlocked"/> changes.</summary>
    public static event Action? Changed;

    private static bool HasStore => !AppHost.IsDemoMode && Services.AppPaths.IsPackaged;

    /// <summary>Before the window: the cached answer, so the picked color paints at once.</summary>
    public static void Initialize() =>
        IsUnlocked = SupporterUnlock.StartsUnlocked(KeyValueStores.Default, AppHost.IsDemoMode);

    private static StoreContext? Context()
    {
        if (_context is not null) return _context;
        if (!HasStore || MainWindow.Current is null) return null;
        var context = StoreContext.GetDefault();
        // A desktop app's purchase dialog needs its window.
        WinRT.Interop.InitializeWithWindow.Initialize(context, WinRT.Interop.WindowNative.GetWindowHandle(MainWindow.Current));
        _context = context;
        return context;
    }

    /// <summary>Asks the Store (it answers from the PC's license cache
    /// offline) whether the add-on is owned. At launch, and when the Store says
    /// the licenses changed (a purchase on another PC, a refund).</summary>
    public static async Task RefreshAsync()
    {
        if (Context() is not { } context) return;
        if (!_listening)
        {
            _listening = true;
            var queue = MainWindow.Current?.DispatcherQueue;
            context.OfflineLicensesChanged += (_, _) => queue?.TryEnqueue(() => _ = RefreshAsync());
        }
        try
        {
            var license = await context.GetAppLicenseAsync();
            if (license is null) return;
            SetUnlocked(SupporterUnlock.Unlocks(
                license.AddOnLicenses.Values.Select(l => ((string?)l.InAppOfferToken, l.IsActive))));
        }
        catch (Exception e)
        {
            // Keep the cached answer: an error isn't a "no".
            AppHost.Log($"Supporter license check failed: {e.Message}");
        }
    }

    /// <summary>Loads the add-on and its price for the Unlock button.</summary>
    public static async Task LoadProductAsync()
    {
        if (_product is not null) return;
        if (Context() is not { } context)
        {
            ProductUnavailable = true;
            return;
        }
        try
        {
            var result = await context.GetAssociatedStoreProductsAsync(["Durable"]);
            if (result.ExtendedError is { } error) AppHost.Log($"Supporter add-on lookup: {error.Message}");
            _product = result.Products?.Values.FirstOrDefault(p => p.InAppOfferToken == SupporterUnlock.AddOnToken);
        }
        catch (Exception e)
        {
            AppHost.Log($"Supporter add-on lookup failed: {e.Message}");
        }
        ProductUnavailable = _product is null;
    }

    /// <summary>The Store's purchase dialog for the add-on.</summary>
    public static async Task<PurchaseOutcome> PurchaseAsync()
    {
        if (_product is null || Context() is not { } context) return PurchaseOutcome.Failed;
        try
        {
            var result = await context.RequestPurchaseAsync(_product.StoreId);
            if (result.ExtendedError is { } error) AppHost.Log($"Supporter purchase: {result.Status} ({error.Message})");
            switch (result.Status)
            {
                case StorePurchaseStatus.Succeeded:
                case StorePurchaseStatus.AlreadyPurchased:
                    SetUnlocked(true);
                    return PurchaseOutcome.Unlocked;
                case StorePurchaseStatus.NotPurchased:
                    return PurchaseOutcome.Cancelled;
                default:
                    return PurchaseOutcome.Failed;
            }
        }
        catch (Exception e)
        {
            AppHost.Log($"Supporter purchase failed: {e.Message}");
            return PurchaseOutcome.Failed;
        }
    }

    private static void SetUnlocked(bool unlocked)
    {
        KeyValueStores.Default.SetBool(SupporterUnlock.CacheKey, unlocked);
        if (IsUnlocked == unlocked) return;
        IsUnlocked = unlocked;
        Changed?.Invoke();
    }
}
