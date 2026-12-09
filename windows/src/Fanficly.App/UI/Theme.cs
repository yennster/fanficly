using Fanficly.Core;
using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;
using Windows.UI.Text;
using Windows.UI.ViewManagement;

namespace Fanficly.App.UI;

/// <summary>
/// The app's palette and type ramp. Built-in controls theme themselves; the
/// brushes here are for our own drawing (secondary text, chips, cards). They
/// are shared instances whose colours are swapped in place when the window's
/// light/dark/high-contrast theme changes, so nothing has to be rebuilt.
/// </summary>
public static class Theme
{
    /// <summary>The brand indigo (the Mac app's AccentColor): light / dark. The
    /// default color theme, and what the share card and store art always use.</summary>
    public static readonly Color BrandLight = Color.FromArgb(0xFF, 0x3B, 0x2E, 0x8C);
    public static readonly Color BrandDark = Color.FromArgb(0xFF, 0x84, 0x72, 0xE6);

    /// <summary>The app-wide accent the person picked (Settings → Appearance →
    /// App color &amp; icon, #271). Purple unless changed; never the reader's page themes.</summary>
    public static ColorTheme ColorTheme { get; private set; } = ColorThemes.Default;

    /// <summary>The color theme's accent for light / dark backgrounds.</summary>
    public static Color AccentLight => ToColor(ColorTheme.Light());
    public static Color AccentDark => ToColor(ColorTheme.Dark());

    public static readonly SolidColorBrush TextPrimary = new();
    public static readonly SolidColorBrush TextSecondary = new();
    public static readonly SolidColorBrush TextTertiary = new();
    public static readonly SolidColorBrush Accent = new();
    public static readonly SolidColorBrush AccentSubtle = new();
    public static readonly SolidColorBrush OnAccent = new(Colors.White);
    public static readonly SolidColorBrush CardBackground = new();
    public static readonly SolidColorBrush CardStroke = new();
    public static readonly SolidColorBrush Divider = new();
    public static readonly SolidColorBrush SubtleFill = new();
    public static readonly SolidColorBrush Danger = new();
    public static readonly SolidColorBrush Success = new();
    public static readonly SolidColorBrush Warning = new();
    public static readonly SolidColorBrush Transparent = new(Colors.Transparent);

    public static ElementTheme Current { get; private set; } = ElementTheme.Light;
    public static bool IsHighContrast { get; private set; }

    /// <summary>Raised after the palette changes (light ↔ dark, high contrast).</summary>
    public static event Action? Changed;

    public static FontFamily UIFont { get; } = new("Segoe UI Variable Text,Segoe UI");
    public static FontFamily DisplayFont { get; } = new("Segoe UI Variable Display,Segoe UI");
    /// <summary>The serif used where the Mac app uses New York (titles, reader).</summary>
    public static FontFamily SerifFont { get; } = new("Sitka Text,Georgia,Cambria");
    public static FontFamily SerifDisplayFont { get; } = new("Sitka Heading,Sitka Text,Georgia");

    public static void Apply(ElementTheme theme)
    {
        Current = theme == ElementTheme.Default ? ElementTheme.Light : theme;
        var access = new Windows.UI.ViewManagement.AccessibilitySettings();
        IsHighContrast = access.HighContrast;
        var dark = Current == ElementTheme.Dark;
        if (IsHighContrast)
        {
            var ui = new UISettings();
            Color Sys(UIElementType t) => ui.UIElementColor(t);
            TextPrimary.Color = Sys(UIElementType.WindowText);
            TextSecondary.Color = Sys(UIElementType.WindowText);
            TextTertiary.Color = Sys(UIElementType.GrayText);
            Accent.Color = Sys(UIElementType.Hotlight);
            AccentSubtle.Color = Sys(UIElementType.Window);
            OnAccent.Color = Sys(UIElementType.HighlightText);
            CardBackground.Color = Sys(UIElementType.Window);
            CardStroke.Color = Sys(UIElementType.WindowText);
            Divider.Color = Sys(UIElementType.WindowText);
            SubtleFill.Color = Sys(UIElementType.Window);
            Danger.Color = Sys(UIElementType.WindowText);
            Success.Color = Sys(UIElementType.WindowText);
            Warning.Color = Sys(UIElementType.WindowText);
        }
        else
        {
            TextPrimary.Color = dark ? Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0xE4, 0, 0, 0);
            TextSecondary.Color = dark ? Color.FromArgb(0xC5, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x9E, 0, 0, 0);
            TextTertiary.Color = dark ? Color.FromArgb(0x8B, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x72, 0, 0, 0);
            var accent = dark ? AccentDark : AccentLight;
            Accent.Color = accent;
            AccentSubtle.Color = Color.FromArgb(dark ? (byte)0x40 : (byte)0x1F, accent.R, accent.G, accent.B);
            OnAccent.Color = dark ? ToColor(ColorTheme.Ramp().OnAccentDark) : Colors.White;
            CardBackground.Color = dark ? Color.FromArgb(0x0D, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0xB3, 0xFF, 0xFF, 0xFF);
            CardStroke.Color = dark ? Color.FromArgb(0x19, 0, 0, 0) : Color.FromArgb(0x0F, 0, 0, 0);
            Divider.Color = dark ? Color.FromArgb(0x15, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x0F, 0, 0, 0);
            SubtleFill.Color = dark ? Color.FromArgb(0x0F, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x09, 0, 0, 0);
            Danger.Color = dark ? Color.FromArgb(0xFF, 0xFF, 0x99, 0xA4) : Color.FromArgb(0xFF, 0xC4, 0x2B, 0x1C);
            Success.Color = dark ? Color.FromArgb(0xFF, 0x6C, 0xCB, 0x5F) : Color.FromArgb(0xFF, 0x0F, 0x7B, 0x0F);
            Warning.Color = dark ? Color.FromArgb(0xFF, 0xFC, 0xE1, 0x00) : Color.FromArgb(0xFF, 0x9D, 0x5D, 0x00);
        }
        Changed?.Invoke();
    }

    /// <summary>Overrides the system accent with the color theme's ramp (the
    /// brand indigo by default) so accent buttons, toggles, selection and focus
    /// visuals all match the Mac app.</summary>
    public static void InstallAccent(ResourceDictionary resources)
    {
        var ramp = ColorTheme.Ramp();
        resources["SystemAccentColor"] = ToColor(ramp.Base);
        resources["SystemAccentColorLight1"] = ToColor(ramp.Light1);
        resources["SystemAccentColorLight2"] = ToColor(ramp.Light2);
        resources["SystemAccentColorLight3"] = ToColor(ramp.Light3);
        resources["SystemAccentColorDark1"] = ToColor(ramp.Dark1);
        resources["SystemAccentColorDark2"] = ToColor(ramp.Dark2);
        resources["SystemAccentColorDark3"] = ToColor(ramp.Dark3);
    }

    /// <summary>Switches the color theme: the accent ramp in <paramref name="resources"/>,
    /// the built-in controls' accent brushes and our own brushes, all in place.</summary>
    public static void SetColorTheme(ColorTheme theme, ResourceDictionary resources, bool applyBrushes = true)
    {
        ColorTheme = theme;
        InstallAccent(resources);
        UpdateControlAccentBrushes();
        if (applyBrushes) Apply(Current);
    }

    // MARK: - Built-in controls' accent brushes (#271)

    /// <summary>(key, light-theme color, dark-theme color, opacity): the WinUI
    /// accent brushes built-in controls fill and draw with, and the ramp step
    /// each takes in WinUI's own theme dictionaries.</summary>
    private static readonly (string Key, Func<AccentRamp, ThemeRgb> Light, Func<AccentRamp, ThemeRgb> Dark, double Opacity)[] ControlAccentBrushes =
    [
        ("AccentFillColorDefaultBrush", r => r.Dark1, r => r.Light2, 1),
        ("AccentFillColorSecondaryBrush", r => r.Dark1, r => r.Light2, 0.9),
        ("AccentFillColorTertiaryBrush", r => r.Dark1, r => r.Light2, 0.8),
        ("AccentFillColorSelectedTextBackgroundBrush", r => r.Base, r => r.Base, 1),
        ("AccentTextFillColorPrimaryBrush", r => r.Dark2, r => r.Light3, 1),
        ("AccentTextFillColorSecondaryBrush", r => r.Dark3, r => r.Light3, 1),
        ("AccentTextFillColorTertiaryBrush", r => r.Dark1, r => r.Light2, 1),
        ("SystemControlHighlightAccentBrush", r => r.Base, r => r.Base, 1),
        ("SystemControlForegroundAccentBrush", r => r.Base, r => r.Base, 1),
        ("SystemControlBackgroundAccentBrush", r => r.Base, r => r.Base, 1),
        ("SystemAccentColorBrush", r => r.Base, r => r.Base, 1),
    ];

    private static readonly List<(SolidColorBrush Brush, Func<AccentRamp, ThemeRgb> Pick)> _controlAccentBrushes = [];

    /// <summary>
    /// Puts our own instances of the accent brushes in the app's Light and Dark
    /// theme dictionaries, ahead of WinUI's (app resources win the lookup), so
    /// a color change recolors every control at once, on screen or not, by
    /// changing these brushes' colors in place. Overriding only the
    /// <c>SystemAccentColor*</c> colors reaches controls just at startup: WinUI's
    /// own brushes are shared objects that don't re-read them later. Call once
    /// from OnLaunched, before any control exists; high contrast keeps WinUI's.
    /// </summary>
    public static void InstallControlAccentBrushes(ResourceDictionary resources)
    {
        foreach (var (themeKey, dark) in new[] { ("Light", false), ("Dark", true) })
        {
            if (!resources.ThemeDictionaries.TryGetValue(themeKey, out var existing) || existing is not ResourceDictionary dictionary)
            {
                dictionary = new ResourceDictionary();
                resources.ThemeDictionaries[themeKey] = dictionary;
            }
            foreach (var (key, light, darkPick, opacity) in ControlAccentBrushes)
            {
                var brush = new SolidColorBrush { Opacity = opacity };
                dictionary[key] = brush;
                _controlAccentBrushes.Add((brush, dark ? darkPick : light));
            }
        }
        UpdateControlAccentBrushes();
    }

    private static void UpdateControlAccentBrushes()
    {
        var ramp = ColorTheme.Ramp();
        foreach (var (brush, pick) in _controlAccentBrushes) brush.Color = ToColor(pick(ramp));
    }

    private static Color ToColor(ThemeRgb c) => Color.FromArgb(0xFF, c.R, c.G, c.B);

    // MARK: - Type ramp (the iOS text styles, on Windows' type ramp)

    public enum Style
    {
        LargeTitle, Title, Title2, Title3, Headline, Body, Callout, Subheadline, Footnote, Caption, Caption2,
    }

    public static (double Size, FontWeight Weight, FontFamily Family) Metrics(Style style) => style switch
    {
        Style.LargeTitle => (30, FontWeights.SemiBold, DisplayFont),
        Style.Title => (26, FontWeights.SemiBold, DisplayFont),
        Style.Title2 => (21, FontWeights.SemiBold, DisplayFont),
        Style.Title3 => (18, FontWeights.SemiBold, UIFont),
        Style.Headline => (14, FontWeights.SemiBold, UIFont),
        Style.Body => (14, FontWeights.Normal, UIFont),
        Style.Callout => (13.5, FontWeights.Normal, UIFont),
        Style.Subheadline => (13, FontWeights.Normal, UIFont),
        Style.Footnote => (12, FontWeights.Normal, UIFont),
        Style.Caption => (12, FontWeights.Normal, UIFont),
        _ => (11, FontWeights.Normal, UIFont),
    };
}
