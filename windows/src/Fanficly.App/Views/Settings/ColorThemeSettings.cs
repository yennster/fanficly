using Fanficly.App.Platform;
using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;

namespace Fanficly.App.Views.Settings;

/// <summary>
/// The app color and window icon (#271), stored under <c>app.colorTheme</c> and
/// <c>app.iconTheme</c> (the same keys and values as the Apple app). Purple is
/// the default for both. The color is the app-wide accent and never touches
/// the reader's page themes; the icon (a color's, a cutesy or an incognito
/// one, <see cref="AppIcon"/>) is the window's own (title bar, Alt+Tab,
/// the taskbar button while open, where Windows allows). Demo mode keeps its in-memory store, so
/// screenshots always start purple. Every color and icon but purple comes
/// with Fanficly Cloud+ (<see cref="CloudPlusStore"/>): while it's locked
/// the app shows purple and keeps the stored choice for when it unlocks.
/// </summary>
public static class ColorThemeSettings
{
    /// <summary>The color in use: the stored one (purple when unset or
    /// unknown), or purple while Fanficly Cloud+ is locked.</summary>
    public static ColorTheme Color => CloudPlusUnlock.Effective(
        ColorThemes.FromRaw(KeyValueStores.Default.GetString(ColorThemes.StorageKey)), CloudPlusStore.IsUnlocked);

    /// <summary>The window icon in use, by the same rule as <see cref="Color"/>.</summary>
    public static AppIcon Icon => CloudPlusUnlock.Effective(
        AppIcons.FromRaw(KeyValueStores.Default.GetString(ColorThemes.IconStorageKey)), CloudPlusStore.IsUnlocked);

    /// <summary>Installs the stored color's accent before the window exists, so
    /// every control is built with it (App.OnLaunched, after AppHost.Initialize).</summary>
    public static void ApplyAtLaunch(ResourceDictionary resources)
    {
        CloudPlusStore.Initialize();
        CloudPlusStore.Changed += ApplyUnlockChange;
        var color = Color;
        // The window's first Theme.Apply colours the brushes.
        if (color != Theme.ColorTheme) Theme.SetColorTheme(color, resources, applyBrushes: false);
    }

    /// <summary>The unlock came or went (a purchase, the launch license
    /// check, a refund): show the stored color and icon, or purple.</summary>
    private static void ApplyUnlockChange()
    {
        ShowColor(Color);
        MainWindow.Current?.SetAppIcon(Icon);
    }

    /// <summary>Shows a color app-wide without storing it: a locked color
    /// being tried in Settings, or the one in use again afterwards.</summary>
    public static void ShowColor(ColorTheme theme)
    {
        if (theme == Theme.ColorTheme) return;
        Theme.SetColorTheme(theme, Application.Current.Resources);
        RefreshControlResources();
    }

    /// <summary>Stores and applies a color at once.</summary>
    public static void SetColor(ColorTheme theme)
    {
        KeyValueStores.Default.SetString(ColorThemes.StorageKey, theme.RawValue());
        Theme.SetColorTheme(theme, Application.Current.Resources);
        RefreshControlResources();
    }

    /// <summary>Stores the icon and puts it on the window.</summary>
    public static void SetIcon(AppIcon icon)
    {
        KeyValueStores.Default.SetString(ColorThemes.IconStorageKey, icon.RawValue());
        MainWindow.Current?.SetAppIcon(icon);
    }

    /// <summary>
    /// Built-in controls read the accent through theme resources, which only
    /// resolve again when the element theme changes, so the root flips to the
    /// other theme and back (the stored light/dark choice is put back at once).
    /// A UI test checks the pixels of a built-in switch on screen and of one on
    /// the Settings page behind (ScreenshotTests.CaptureColorThemes). Overriding
    /// WinUI's accent brushes in the app's theme dictionaries instead didn't
    /// reach the built-in controls at all.
    /// </summary>
    private static void RefreshControlResources()
    {
        var root = MainWindow.Current?.RootElement;
        if (root is null) return;
        var xamlRoot = root.XamlRoot;
        var focused = xamlRoot is null ? null : FocusManager.GetFocusedElement(xamlRoot) as Control;
        root.RequestedTheme = root.ActualTheme == ElementTheme.Dark ? ElementTheme.Light : ElementTheme.Dark;
        AppearanceSettings.Apply();
        // Re-templating a control in the flip can drop keyboard focus (seen on
        // an accent button), and with focus nowhere the window's keys, Alt+Left
        // included, stop working. Put it back where it was, unless it moved on.
        if (focused is null || xamlRoot is null) return;
        root.DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, () =>
        {
            var now = FocusManager.GetFocusedElement(xamlRoot);
            var lost = now is null || now is FrameworkElement { IsLoaded: false };
            if (lost && focused.IsLoaded) focused.Focus(FocusState.Programmatic);
        });
    }
}
