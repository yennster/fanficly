using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.System;
using Windows.UI;
using Windows.UI.Core;

namespace Fanficly.App.Views.Settings;

/// <summary>
/// Settings → Appearance → App color &amp; icon (#271; the Swift
/// <c>AppearanceSettingsView</c>): the color swatches, a live preview of the
/// accent on real controls, and the window icon. Picking a color that isn't the
/// icon's offers to switch the icon too; the two stay separate choices. The
/// offer is an InfoBar under the swatches, not a dialog (Apple's alert), since
/// the arrow keys move a RadioButtons selection one color at a time.
/// </summary>
public sealed class ColorThemeScreen : Screen
{
    private readonly Dictionary<ColorTheme, SolidColorBrush> _swatches = [];
    private RadioButtons? _colors;
    private RadioButtons? _icons;
    private InfoBar? _offer;
    private Reader.RegionGrid? _preview;
    private bool _updating;
    private bool _appearing;

    public ColorThemeScreen() => Title = "App color & icon";

    protected override FrameworkElement Build()
    {
        foreach (var theme in ColorThemes.All) _swatches[theme] = new SolidColorBrush();
        UpdateSwatches();

        _colors = Choices("App color", "settings.colorTheme", ColorThemeSettings.Color, theme => theme.Title(), theme =>
        {
            var dot = new Ellipse { Width = 20, Height = 20, Fill = _swatches[theme] }.A11yHidden();
            return SwatchLabel(dot, theme.Title());
        }, OnColorPicked);

        _offer = new InfoBar
        {
            Severity = InfoBarSeverity.Informational,
            IsClosable = true,
            IsOpen = false,
            Margin = new Thickness(0, 4, 0, 0),
        };
        AutomationProperties.SetAutomationId(_offer, "settings.colorTheme.offer");
        _preview = new Reader.RegionGrid("settings.colorTheme.preview");
        _preview.Children.Add(PreviewControls());
        UpdatePreviewName();

        var page = UI.UI.VStack(18,
            UI.UI.VStack(0,
                UI.UI.Section("Color", [_colors],
                    footer: "The color of buttons, links, switches and tags across the app. Stories keep their own page theme."),
                _offer),
            UI.UI.Section("Preview", [_preview]));

        _icons = Choices("App icon", "settings.iconTheme", ColorThemeSettings.Icon, theme => $"{theme.Title()} icon", theme =>
        {
            var picture = new Image
            {
                Width = 32,
                Height = 32,
                Source = new BitmapImage(new Uri("ms-appx:///" + theme.PreviewPath().Replace('\\', '/'))),
            }.A11yHidden();
            return SwatchLabel(picture, theme.Title());
        }, OnIconPicked);
        page.Children.Add(UI.UI.Section("App icon", [_icons],
            footer: "Changes Fanficly's window icon: the title bar, Alt+Tab and, where Windows allows, its taskbar button while open. "
                + "Start, a pinned taskbar icon and the Microsoft Store keep the purple icon: Windows doesn't let apps change those."));

        return SettingsKit.Page(page, "settings.colorTheme.page");
    }

    public override void OnAppearing()
    {
        if (_appearing) return;
        _appearing = true;
        Theme.Changed += UpdateSwatches;
    }

    public override void OnDisappearing()
    {
        if (!_appearing) return;
        _appearing = false;
        Theme.Changed -= UpdateSwatches;
    }

    /// <summary>Each swatch in the accent it would give on the current background.</summary>
    private void UpdateSwatches()
    {
        var dark = Theme.Current == ElementTheme.Dark;
        foreach (var (theme, brush) in _swatches)
        {
            var c = dark ? theme.Dark() : theme.Light();
            brush.Color = Color.FromArgb(0xFF, c.R, c.G, c.B);
        }
    }

    private static Grid SwatchLabel(FrameworkElement picture, string title)
    {
        var grid = UI.UI.Grid("Auto,*", columnSpacing: 8);
        picture.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(picture.Col(0));
        grid.Children.Add(UI.UI.Text(title).Also(t => t.VerticalAlignment = VerticalAlignment.Center).Col(1));
        return grid;
    }

    private RadioButtons Choices(string accessibleName, string automationId, ColorTheme selected,
                                 Func<ColorTheme, string> name, Func<ColorTheme, UIElement> content, Action<ColorTheme> onPicked)
    {
        var radios = new RadioButtons { MaxColumns = 2, Margin = new Thickness(14, 6, 14, 10) };
        foreach (var theme in ColorThemes.All)
        {
            var rb = new RadioButton { Content = content(theme), Tag = theme.RawValue(), MinWidth = 150 };
            AutomationProperties.SetName(rb, name(theme));
            AutomationProperties.SetAutomationId(rb, $"{automationId}.{theme.RawValue()}");
            radios.Items.Add(rb);
        }
        radios.SelectedIndex = IndexOf(selected);
        AutomationProperties.SetName(radios, accessibleName);
        AutomationProperties.SetAutomationId(radios, $"{automationId}.list");
        // RadioButtons takes the arrow keys, Alt+Left included, which would
        // pick the color to the left instead of going back as everywhere else.
        radios.PreviewKeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Left
                || !InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Menu).HasFlag(CoreVirtualKeyStates.Down)) return;
            e.Handled = true;
            Navigator.GoBack();
        };
        radios.SelectionChanged += (_, _) =>
        {
            if (_updating || radios.SelectedItem is not RadioButton { Tag: string raw }) return;
            onPicked(ColorThemes.FromRaw(raw));
        };
        return radios;
    }

    private static int IndexOf(ColorTheme theme) => ColorThemes.All.ToList().IndexOf(theme);

    private void OnColorPicked(ColorTheme theme)
    {
        if (theme == ColorThemeSettings.Color) return;
        ColorThemeSettings.SetColor(theme);
        UpdatePreviewName();
        MainWindow.Current?.Announce($"App color: {theme.Title()}");
        UpdateOffer();
    }

    /// <summary>"Change the app icon too?" while the color and the icon differ.</summary>
    private void UpdateOffer()
    {
        if (_offer is null) return;
        var color = ColorThemeSettings.Color;
        if (color == ColorThemeSettings.Icon)
        {
            _offer.IsOpen = false;
            return;
        }
        var title = color.Title();
        var use = new Button { Content = $"Use {title} icon" };
        AutomationProperties.SetAutomationId(use, "settings.colorTheme.offer.use");
        use.Click += (_, _) =>
        {
            ColorThemeSettings.SetIcon(color);
            Select(_icons, color);
            _offer.IsOpen = false;
            MainWindow.Current?.Announce($"App icon: {title}");
        };
        _offer.Title = "Change the app icon too?";
        _offer.Message = $"The {title} icon matches the new color. The icon is its own choice, below.";
        _offer.ActionButton = use;
        _offer.IsOpen = true;
    }

    private void UpdatePreviewName()
    {
        if (_preview is null) return;
        AutomationProperties.SetName(_preview,
            $"Preview of {ColorThemeSettings.Color.Title()} on a button, a link, a switch, a progress bar and tags");
    }

    private void OnIconPicked(ColorTheme theme)
    {
        if (theme == ColorThemeSettings.Icon) return;
        ColorThemeSettings.SetIcon(theme);
        MainWindow.Current?.Announce($"App icon: {theme.Title()}");
        UpdateOffer();
    }

    private void Select(RadioButtons? radios, ColorTheme theme)
    {
        if (radios is null) return;
        _updating = true;
        radios.SelectedIndex = IndexOf(theme);
        _updating = false;
    }

    /// <summary>The accent on the controls that carry it, not interactive: an
    /// accent button, a link, a switch, a progress bar and tag chips.</summary>
    private static FrameworkElement PreviewControls()
    {
        var read = new Button
        {
            Content = "Read",
            Style = (Style)Application.Current.Resources["AccentButtonStyle"],
        };
        var link = new HyperlinkButton { Content = "Open on AO3" };
        var toggle = new ToggleSwitch { IsOn = true, OnContent = "", OffContent = "", MinWidth = 0 };
        var progress = new ProgressBar { Value = 60, Maximum = 100, Width = 220, HorizontalAlignment = HorizontalAlignment.Left };
        var chips = new FlowPanel { Spacing = 6, LineSpacing = 6 };
        chips.Children.Add(UI.UI.Chip("Fluff"));
        chips.Children.Add(UI.UI.Chip("Found Family"));
        chips.Children.Add(UI.UI.Chip("Slow Burn"));

        var controls = new FlowPanel { Spacing = 12, LineSpacing = 8 };
        controls.Children.Add(read);
        controls.Children.Add(link);
        controls.Children.Add(toggle);

        var stack = UI.UI.VStack(12, controls, progress, chips);
        stack.Padding = new Thickness(14, 12, 14, 14);
        stack.IsHitTestVisible = false;
        foreach (var control in new Control[] { read, link, toggle }) control.IsTabStop = false;
        foreach (var child in new UIElement[] { controls, progress, chips }) child.A11yHidden();
        // A plain panel has no automation peer: the RegionGrid around it gives
        // Narrator one name for it all (UpdatePreviewName).
        return stack;
    }
}
