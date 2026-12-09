namespace Fanficly.Core;

/// <summary>
/// The app's color theme and matching app icon (#271), the Swift app's
/// <c>ColorTheme</c>: the same list, raw values, colors and key. The theme is
/// the app-wide accent (buttons, links, toggles, selection, progress, badges);
/// the reader's own page themes don't change. Purple, the original brand
/// indigo, is the default.
/// </summary>
public enum ColorTheme { Purple, Ao3Red, Blue, Green, Teal, Rose, Graphite }

/// <summary>An sRGB color as 0xRRGGBB.</summary>
public readonly record struct ThemeRgb(uint Hex)
{
    public byte R => (byte)(Hex >> 16);
    public byte G => (byte)(Hex >> 8);
    public byte B => (byte)Hex;

    /// <summary>Each channel moved a fraction <paramref name="t"/> of the way to <paramref name="other"/>.</summary>
    public ThemeRgb Mix(ThemeRgb other, double t)
    {
        static uint Channel(byte a, byte b, double t) => (uint)Math.Clamp(Math.Round(a + (b - a) * t), 0, 255);
        return new ThemeRgb((Channel(R, other.R, t) << 16) | (Channel(G, other.G, t) << 8) | Channel(B, other.B, t));
    }

    /// <summary>Each channel scaled by <paramref name="factor"/> (darker below 1).</summary>
    public ThemeRgb Scaled(double factor)
    {
        static uint Channel(byte c, double f) => (uint)Math.Clamp(Math.Round(c * f), 0, 255);
        return new ThemeRgb((Channel(R, factor) << 16) | (Channel(G, factor) << 8) | Channel(B, factor));
    }

    /// <summary>WCAG 2 relative luminance.</summary>
    public double Luminance
    {
        get
        {
            static double Linear(byte c)
            {
                var v = c / 255.0;
                return v <= 0.04045 ? v / 12.92 : Math.Pow((v + 0.055) / 1.055, 2.4);
            }
            return 0.2126 * Linear(R) + 0.7152 * Linear(G) + 0.0722 * Linear(B);
        }
    }

    /// <summary>WCAG 2 contrast ratio, 1 to 21.</summary>
    public double ContrastWith(ThemeRgb other)
    {
        var (a, b) = (Luminance, other.Luminance);
        return (Math.Max(a, b) + 0.05) / (Math.Min(a, b) + 0.05);
    }
}

/// <summary>The seven <c>SystemAccentColor*</c> shades WinUI's controls draw
/// from, and the text color on an accent fill in dark mode.</summary>
public readonly record struct AccentRamp(
    ThemeRgb Base, ThemeRgb Light1, ThemeRgb Light2, ThemeRgb Light3,
    ThemeRgb Dark1, ThemeRgb Dark2, ThemeRgb Dark3, ThemeRgb OnAccentDark);

public static class ColorThemes
{
    /// <summary>The color theme, in <c>KeyValueStores.Default</c> (this PC only,
    /// not in the backup). Not <c>app.theme</c>, which is light or dark.</summary>
    public const string StorageKey = "app.colorTheme";
    /// <summary>The theme whose icon the window shows.</summary>
    public const string IconStorageKey = "app.iconTheme";
    public const ColorTheme Default = ColorTheme.Purple;

    public static IReadOnlyList<ColorTheme> All { get; } =
    [
        ColorTheme.Purple, ColorTheme.Ao3Red, ColorTheme.Blue, ColorTheme.Green,
        ColorTheme.Teal, ColorTheme.Rose, ColorTheme.Graphite,
    ];

    /// <summary>The Swift raw values: "purple", "ao3Red", ….</summary>
    public static string RawValue(this ColorTheme theme) => theme switch
    {
        ColorTheme.Ao3Red => "ao3Red",
        ColorTheme.Blue => "blue",
        ColorTheme.Green => "green",
        ColorTheme.Teal => "teal",
        ColorTheme.Rose => "rose",
        ColorTheme.Graphite => "graphite",
        _ => "purple",
    };

    /// <summary>The stored value, or purple when nothing (or an unknown value
    /// from a newer version) is stored.</summary>
    public static ColorTheme FromRaw(string? raw) =>
        All.FirstOrDefault(t => t.RawValue() == raw, Default);

    public static string Title(this ColorTheme theme) => theme switch
    {
        ColorTheme.Ao3Red => "AO3 Red",
        ColorTheme.Blue => "Blue",
        ColorTheme.Green => "Green",
        ColorTheme.Teal => "Teal",
        ColorTheme.Rose => "Rose",
        ColorTheme.Graphite => "Graphite",
        _ => "Purple",
    };

    /// <summary>The accent in light mode; at least 4.5:1 on white (WCAG AA).</summary>
    public static ThemeRgb Light(this ColorTheme theme) => new(theme switch
    {
        ColorTheme.Ao3Red => 0x990000u,
        ColorTheme.Blue => 0x1D5FC2u,
        ColorTheme.Green => 0x1E7A3Cu,
        ColorTheme.Teal => 0x0B6E75u,
        ColorTheme.Rose => 0xB0275Fu,
        ColorTheme.Graphite => 0x4A4A55u,
        _ => 0x3B2E8Cu,
    });

    /// <summary>The accent in dark mode, lighter so it reads on a dark background.</summary>
    public static ThemeRgb Dark(this ColorTheme theme) => new(theme switch
    {
        ColorTheme.Ao3Red => 0xF26D68u,
        ColorTheme.Blue => 0x5C9EFFu,
        ColorTheme.Green => 0x4CC774u,
        ColorTheme.Teal => 0x3CC4C9u,
        ColorTheme.Rose => 0xF27AA8u,
        ColorTheme.Graphite => 0xAEAEB8u,
        _ => 0x8472E6u,
    });

    /// <summary>The asset name after <c>AppIcon-</c> (the Swift app's too).</summary>
    public static string AssetName(this ColorTheme theme) => theme switch
    {
        ColorTheme.Ao3Red => "AO3Red",
        ColorTheme.Blue => "Blue",
        ColorTheme.Green => "Green",
        ColorTheme.Teal => "Teal",
        ColorTheme.Rose => "Rose",
        ColorTheme.Graphite => "Graphite",
        _ => "Purple",
    };

    /// <summary>The window icon under the app's folder: purple keeps
    /// <c>Assets\Fanficly.ico</c>; the others are
    /// <c>Assets\Themes\AppIcon-&lt;name&gt;.ico</c> (<c>scripts/make_theme_icons.py</c>).</summary>
    public static string IconPath(this ColorTheme theme) => theme == ColorTheme.Purple
        ? Path.Combine("Assets", "Fanficly.ico")
        : Path.Combine("Assets", "Themes", $"AppIcon-{theme.AssetName()}.ico");

    /// <summary>The 128 px picture of the icon, for the picker and the title bar.</summary>
    public static string PreviewPath(this ColorTheme theme) =>
        Path.Combine("Assets", "Themes", $"AppIcon-{theme.AssetName()}.png");

    /// <summary>
    /// The shades WinUI's accent resources take. Purple keeps the exact values
    /// the app has always installed; the others follow the same pattern: the
    /// light-mode accent is Dark2 (light-theme accent text), Dark1 a little
    /// darker for light-theme fills, and the dark-mode accent Light2, with the
    /// rest stepped between and beyond them.
    /// </summary>
    public static AccentRamp Ramp(this ColorTheme theme)
    {
        if (theme == ColorTheme.Purple)
            return new AccentRamp(
                Base: new(0x4B3BC0), Light1: new(0x6352D3), Light2: new(0x8472E6), Light3: new(0xA99CF0),
                Dark1: new(0x4334A8), Dark2: new(0x3B2E8C), Dark3: new(0x2A2066), OnAccentDark: new(0x100C24));
        var light = theme.Light();
        var dark = theme.Dark();
        var white = new ThemeRgb(0xFFFFFF);
        return new AccentRamp(
            Base: light.Mix(dark, 0.3),
            Light1: light.Mix(dark, 0.65),
            Light2: dark,
            Light3: dark.Mix(white, 0.35),
            // Light-theme accent fills (buttons, switches): a little darker than
            // the accent, so white on them stays at AA when hovered (90 % opacity).
            Dark1: light.Scaled(0.9),
            Dark2: light,
            Dark3: light.Scaled(0.73),
            OnAccentDark: light.Scaled(0.27));
    }
}
