namespace Fanficly.Core;

/// <summary>
/// Fanficly Supporter (#271; the Swift <c>Supporter</c>): an optional,
/// one-time purchase, like a tip jar, that unlocks every app color and window
/// icon and an optional "Fanficly Supporter" badge on the shared Stats card.
/// Everything for reading stays free; purple, the default, is free for
/// everyone. It's a Microsoft Store durable add-on whose Product ID (the
/// license's <c>InAppOfferToken</c>) is <see cref="AddOnToken"/>; the Apple
/// app sells the same unlock through the App Store. The Store checks the
/// license on the PC, so nothing goes to a Fanficly server (there isn't one).
/// </summary>
public static class SupporterUnlock
{
    /// <summary>The add-on's Product ID in Partner Center.</summary>
    public const string AddOnToken = "supporter";

    /// <summary>The last known answer (this PC only), so launch paints the
    /// picked color at once. The Store's answer replaces it.</summary>
    public const string CacheKey = "app.supporterUnlocked";

    /// <summary>Whether a supporter's shared Stats card shows the badge (default on).</summary>
    public const string BadgeKey = "stats.supporterBadge";

    /// <summary>Whether a theme (color or icon) is free without the unlock.</summary>
    public static bool IsFree(ColorTheme theme) => theme == ColorThemes.Default;

    /// <summary>The theme the app shows: the stored one, or purple while it's
    /// locked (a refund, or a choice synced from a device that bought it).</summary>
    public static ColorTheme Effective(ColorTheme theme, bool unlocked) =>
        unlocked || IsFree(theme) ? theme : ColorThemes.Default;

    /// <summary>At launch: the cached answer. Demo mode (UI tests, screenshots)
    /// is unlocked unless a test sets <c>app.supporterUnlocked=false</c>.</summary>
    public static bool StartsUnlocked(IKeyValueStore settings, bool demoMode) =>
        settings.GetBool(CacheKey, fallback: demoMode);

    /// <summary>Whether the Store's add-on licenses hold an active one for this add-on.</summary>
    public static bool Unlocks(IEnumerable<(string? Token, bool IsActive)> addOnLicenses) =>
        addOnLicenses.Any(l => l.IsActive && string.Equals(l.Token, AddOnToken, StringComparison.Ordinal));

    /// <summary>Whether the shared Stats card shows the badge.</summary>
    public static bool ShowsBadge(IKeyValueStore settings, bool unlocked) =>
        unlocked && settings.GetBool(BadgeKey, fallback: true);
}
