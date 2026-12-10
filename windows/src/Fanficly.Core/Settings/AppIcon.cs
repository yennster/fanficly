namespace Fanficly.Core;

/// <summary>
/// A window icon the reader can pick (#271; the Swift <c>AppIconOption</c>,
/// the same list and raw values): a color theme's, a cutesy one (the Fanficly
/// book with cherry blossoms, flowers, a crown, a spellbook…) or an incognito one that
/// doesn't look like a reading app. Purple is the default and free; the others
/// come with Fanficly Cloud+. The cutesy and incognito pictures are drawn by
/// <c>apple/bin/make-extra-icons.mjs</c>, which writes both apps' copies.
/// </summary>
public enum AppIcon
{
    Purple, Ao3Red, Blue, Green, Teal, Rose, Graphite,
    CherryBlossom, Flowers, Crown, Hearts, Sparkle, Spellbook,
    Memo, Sunny, Shapes, Moon, Plant,
}

/// <summary>The picker's groups.</summary>
public enum AppIconGroup { Colors, Cutesy, Incognito }

public static class AppIcons
{
    public const AppIcon Default = AppIcon.Purple;

    public static IReadOnlyList<AppIcon> All { get; } =
    [
        AppIcon.Purple, AppIcon.Ao3Red, AppIcon.Blue, AppIcon.Green, AppIcon.Teal, AppIcon.Rose, AppIcon.Graphite,
        AppIcon.CherryBlossom, AppIcon.Flowers, AppIcon.Crown, AppIcon.Hearts, AppIcon.Sparkle, AppIcon.Spellbook,
        AppIcon.Memo, AppIcon.Sunny, AppIcon.Shapes, AppIcon.Moon, AppIcon.Plant,
    ];

    public static IReadOnlyList<AppIcon> In(AppIconGroup group) => All.Where(i => i.Group() == group).ToList();

    /// <summary>The icon that matches a color theme.</summary>
    public static AppIcon For(ColorTheme theme) => FromRaw(theme.RawValue());

    /// <summary>The color theme this icon matches, or null for a cutesy or incognito one.</summary>
    public static ColorTheme? MatchingTheme(this AppIcon icon) =>
        icon.Group() == AppIconGroup.Colors ? ColorThemes.FromRaw(icon.RawValue()) : null;

    public static AppIconGroup Group(this AppIcon icon) => icon switch
    {
        AppIcon.CherryBlossom or AppIcon.Flowers or AppIcon.Crown or AppIcon.Hearts or AppIcon.Sparkle or AppIcon.Spellbook => AppIconGroup.Cutesy,
        AppIcon.Memo or AppIcon.Sunny or AppIcon.Shapes or AppIcon.Moon or AppIcon.Plant => AppIconGroup.Incognito,
        _ => AppIconGroup.Colors,
    };

    /// <summary>The Swift raw values: a theme icon's is its color's ("ao3Red"),
    /// the others camel case ("cherryBlossom"), stored under
    /// <see cref="ColorThemes.IconStorageKey"/>.</summary>
    public static string RawValue(this AppIcon icon)
    {
        var name = icon.ToString();
        return char.ToLowerInvariant(name[0]) + name[1..];
    }

    /// <summary>The stored value, or purple when nothing (or an unknown value
    /// from a newer version) is stored.</summary>
    public static AppIcon FromRaw(string? raw) => All.FirstOrDefault(i => i.RawValue() == raw, Default);

    public static string Title(this AppIcon icon) => icon.MatchingTheme() is { } theme ? theme.Title() : icon switch
    {
        AppIcon.CherryBlossom => "Cherry Blossom",
        _ => icon.ToString(),
    };

    /// <summary>The asset name after <c>AppIcon-</c> (the Swift app's too).</summary>
    public static string AssetName(this AppIcon icon) => icon.MatchingTheme() is { } theme ? theme.AssetName() : icon.ToString();

    /// <summary>The window icon under the app's folder: purple keeps
    /// <c>Assets\Fanficly.ico</c>; the others are <c>Assets\Themes\AppIcon-&lt;name&gt;.ico</c>.</summary>
    public static string IconPath(this AppIcon icon) => icon.MatchingTheme() is { } theme
        ? theme.IconPath()
        : Path.Combine("Assets", "Themes", $"AppIcon-{icon.AssetName()}.ico");

    /// <summary>The 128 px picture of the icon, for the picker, the title bar and About.</summary>
    public static string PreviewPath(this AppIcon icon) =>
        Path.Combine("Assets", "Themes", $"AppIcon-{icon.AssetName()}.png");
}
