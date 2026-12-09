using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Xaml;

namespace Fanficly.App.Views.Settings;

/// <summary>
/// The app color and window icon (#271), stored under <c>app.colorTheme</c> and
/// <c>app.iconTheme</c> (the same keys and values as the Apple app). Purple is
/// the default for both. The color is the app-wide accent and never touches
/// the reader's page themes; the icon is the window's own (title bar, Alt+Tab,
/// the taskbar button while open). Demo mode keeps its in-memory store, so
/// screenshots always start purple.
/// </summary>
public static class ColorThemeSettings
{
    /// <summary>The stored color (purple when unset or unknown).</summary>
    public static ColorTheme Color => ColorThemes.FromRaw(KeyValueStores.Default.GetString(ColorThemes.StorageKey));

    /// <summary>The stored window icon (purple when unset or unknown).</summary>
    public static ColorTheme Icon => ColorThemes.FromRaw(KeyValueStores.Default.GetString(ColorThemes.IconStorageKey));

    /// <summary>Raised after the color or the icon changes.</summary>
    public static event Action? Changed;

    /// <summary>Installs the stored color's accent before the window exists, so
    /// every control is built with it (App.OnLaunched, after AppHost.Initialize).</summary>
    public static void ApplyAtLaunch(ResourceDictionary resources)
    {
        var color = Color;
        // The window's first Theme.Apply colours the brushes.
        if (color != Theme.ColorTheme) Theme.SetColorTheme(color, resources, applyBrushes: false);
    }

    /// <summary>Stores and applies a color at once.</summary>
    public static void SetColor(ColorTheme theme)
    {
        KeyValueStores.Default.SetString(ColorThemes.StorageKey, theme.RawValue());
        Theme.SetColorTheme(theme, Application.Current.Resources);
        RefreshControlResources();
        Changed?.Invoke();
    }

    /// <summary>Stores the icon and puts it on the window.</summary>
    public static void SetIcon(ColorTheme theme)
    {
        KeyValueStores.Default.SetString(ColorThemes.IconStorageKey, theme.RawValue());
        MainWindow.Current?.SetAppIcon(theme);
        Changed?.Invoke();
    }

    /// <summary>
    /// Built-in controls read the accent through theme resources, which only
    /// resolve again when the element theme changes. Flipping the root to the
    /// other theme and back re-resolves them with the new accent ramp; the
    /// stored light/dark choice is put back straight away.
    /// </summary>
    private static void RefreshControlResources()
    {
        var root = MainWindow.Current?.RootElement;
        if (root is null) return;
        root.RequestedTheme = root.ActualTheme == ElementTheme.Dark ? ElementTheme.Light : ElementTheme.Dark;
        AppearanceSettings.Apply();
    }
}
