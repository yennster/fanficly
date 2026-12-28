namespace Fanficly.Core;

/// <summary>
/// Fanficly Cloud+ (#271; the Swift <c>CloudPlus</c>): the optional
/// subscription that unlocks every app color and window icon and an optional
/// "Fanficly Cloud+" badge on the shared Stats card. Everything for reading
/// stays free; purple, the default, is free for everyone. Cloud+ is sold on
/// the web (<see cref="WebUrl"/>) and, in the Apple app, through the App
/// Store; the Windows app has no Store purchase. It unlocks with the signed
/// Cloud+ pass Fanficly Cloud issues after signing in (entitlement
/// <see cref="Entitlement"/>), which arrives with signing in to Fanficly
/// Cloud; until then it stays locked outside demo mode.
/// </summary>
public static class CloudPlusUnlock
{
    /// <summary>The pass's entitlement (its <c>ent</c> claim), shared with the Apple app.</summary>
    public const string Entitlement = "cloud_plus";

    /// <summary>Where Cloud+ is bought and managed.</summary>
    public const string WebUrl = "https://cloud.fanficly.app/plus";

    /// <summary>The last known answer (this PC only), so launch paints the
    /// picked color at once. The pass's answer replaces it.</summary>
    public const string CacheKey = "app.cloudPlus";

    /// <summary>Whether a subscriber's shared Stats card shows the badge (default on).</summary>
    public const string BadgeKey = "stats.cloudPlusBadge";

    /// <summary>Whether a color is free without Cloud+.</summary>
    public static bool IsFree(ColorTheme theme) => theme == ColorThemes.Default;

    /// <summary>Whether a window icon is free without Cloud+: only purple's.</summary>
    public static bool IsFree(AppIcon icon) => icon == AppIcons.Default;

    /// <summary>The theme the app shows: the stored one, or purple while it's
    /// locked (a lapsed subscription, or a choice made on another device).</summary>
    public static ColorTheme Effective(ColorTheme theme, bool unlocked) =>
        unlocked || IsFree(theme) ? theme : ColorThemes.Default;

    /// <summary>The window icon shown, by the same rule.</summary>
    public static AppIcon Effective(AppIcon icon, bool unlocked) =>
        unlocked || IsFree(icon) ? icon : AppIcons.Default;

    /// <summary>At launch: the cached answer. Demo mode (UI tests, screenshots)
    /// is unlocked unless a test sets <c>app.cloudPlus=false</c>.</summary>
    public static bool StartsUnlocked(IKeyValueStore settings, bool demoMode) =>
        settings.GetBool(CacheKey, fallback: demoMode);

    /// <summary>Whether a verified pass unlocks: it names Cloud+ and hasn't
    /// expired. (Checking its signature is the caller's job.)</summary>
    public static bool PassUnlocks(IEnumerable<string> entitlements, DateTimeOffset expiresAt, DateTimeOffset now) =>
        now < expiresAt && entitlements.Contains(Entitlement, StringComparer.Ordinal);

    /// <summary>What the unlock dialog lists, in order (the Swift
    /// <c>CloudPlus.features</c>): an id, an SF Symbol name for
    /// <c>Symbols</c>, a title and one line.</summary>
    public static IReadOnlyList<CloudPlusFeature> Features { get; } =
    [
        new("colors", "paintpalette", "Every app color", $"{ColorThemes.All.Count} colors, in light and dark."),
        new("icons", "square.grid.2x2", "Every window icon", $"{AppIcons.All.Count} icons, from cute to incognito."),
        new("badge", "rosette", "Cloud+ badge", "On the Stats card you share."),
        new("edits", "sparkles", "Unlimited assistant edits", "With Fanficly Cloud, in Claude or ChatGPT."),
        new("extension", "puzzlepiece.extension", "Browser extension", "Save AO3 works from Safari, Chrome or Opera."),
        new("shelves", "books.vertical", "Smart shelves", "Up to 100 on Fanficly Cloud, some that fill themselves."),
        new("stats", "chart.bar.xaxis", "Deeper stats & yearly recap", "On Fanficly Cloud, all your reading charted."),
    ];

    /// <summary>Whether the shared Stats card shows the badge.</summary>
    public static bool ShowsBadge(IKeyValueStore settings, bool unlocked) =>
        unlocked && settings.GetBool(BadgeKey, fallback: true);
}

/// <summary>One line of the Cloud+ unlock dialog's feature card.</summary>
public sealed record CloudPlusFeature(string Id, string Symbol, string Title, string Detail);
