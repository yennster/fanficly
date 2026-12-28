using Fanficly.App.Platform;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;
using Windows.UI;

namespace Fanficly.App.Views.Settings;

/// <summary>
/// The Fanficly Cloud+ unlock dialog (the Swift <c>CloudPlusUnlockView</c>):
/// the window icons on a shelf under a night sky, what Cloud+ adds
/// (<see cref="CloudPlusUnlock.Features"/>), and Get Cloud+, which opens the
/// plans on the web (<see cref="CloudPlusUnlock.WebUrl"/>): the Windows app
/// sells nothing itself. Opened from App color &amp; icon. The hero is purple
/// in every color theme, like the share card; high contrast draws it in the
/// system colours.
/// </summary>
public static class CloudPlusUnlockDialog
{
    public static async Task ShowAsync()
    {
        var content = new ScrollViewer
        {
            Content = Body(),
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollMode = ScrollMode.Disabled,
            Padding = new Thickness(0, 0, 12, 0),
        };
        AutomationProperties.SetAutomationId(content, "cloudPlus.unlock");
        var dialog = new ContentDialog
        {
            Content = content,
            PrimaryButtonText = "Get Cloud+",
            CloseButtonText = "Not now",
            DefaultButton = ContentDialogButton.Primary,
        };
        dialog.Resources["ContentDialogMaxWidth"] = 560.0;
        dialog.Resources["ContentDialogMinWidth"] = 320.0;
        dialog.Resources["ContentDialogMaxHeight"] = 900.0;
        AutomationProperties.SetName(dialog, "Fanficly Cloud+");
        void CloseOnUnlock() { if (CloudPlusStore.IsUnlocked) dialog.Hide(); }
        CloudPlusStore.Changed += CloseOnUnlock;
        ContentDialogResult result;
        try { result = await Dialogs.ShowAsync(dialog); }
        finally { CloudPlusStore.Changed -= CloseOnUnlock; }
        if (result == ContentDialogResult.Primary && !CloudPlusStore.IsUnlocked)
            await SettingsKit.OpenUriAsync(CloudPlusUnlock.WebUrl);
    }

    private static StackPanel Body()
    {
        var body = UI.UI.VStack(16, Hero(), FeatureCard(),
            UI.UI.Caption("Cloud+ is a subscription on the Fanficly website. Signed in to Fanficly Cloud, the app unlocks it."));
        body.Padding = new Thickness(0, 0, 0, 4);
        return body;
    }

    private static readonly Color Night = Color.FromArgb(0xFF, 0x0B, 0x0A, 0x1A);
    private static readonly Color Dusk = Color.FromArgb(0xFF, 0x1D, 0x16, 0x50);

    private static readonly (AppIconGroup Group, string Title, AppIcon[] Icons, AppIcon Large)[] Shelves =
    [
        (AppIconGroup.Colors, "Colors", [AppIcon.Ao3Red, AppIcon.Blue], AppIcon.Blue),
        (AppIconGroup.Cutesy, "Cute", [AppIcon.CherryBlossom, AppIcon.Spellbook], AppIcon.CherryBlossom),
        (AppIconGroup.Incognito, "Incognito", [AppIcon.Memo, AppIcon.Moon], AppIcon.Moon),
    ];

    private static FrameworkElement Hero()
    {
        var contrast = Theme.IsHighContrast;
        Brush text = contrast ? Theme.TextPrimary : new SolidColorBrush(Colors.White);
        var sky = new Canvas { IsHitTestVisible = false }.A11yHidden();

        var eyebrow = UI.UI.Text("Fanficly Cloud+", Theme.Style.Headline, text);
        eyebrow.Opacity = contrast ? 1 : 0.8;
        eyebrow.Margin = new Thickness(0, 0, 0, 4);
        var title = UI.UI.Text("Make Fanficly yours.", Theme.Style.LargeTitle, text).A11yHeading();
        title.FontWeight = Microsoft.UI.Text.FontWeights.Bold;

        var shelf = UI.UI.Grid("*,*,*", columnSpacing: 8);
        for (var i = 0; i < Shelves.Length; i++)
        {
            var (_, name, icons, large) = Shelves[i];
            var pictures = UI.UI.HStack(8, icons.Select(icon => (UIElement)IconPicture(icon, icon == large ? 52 : 42)).ToArray());
            var fitted = new Viewbox
            {
                Child = pictures,
                Stretch = Stretch.Uniform,
                StretchDirection = StretchDirection.DownOnly,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Bottom,
            };
            var label = UI.UI.Text(name, Theme.Style.Footnote, text, wrap: false);
            label.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
            label.HorizontalAlignment = HorizontalAlignment.Center;
            var column = UI.UI.VStack(10, fitted, label);
            column.VerticalAlignment = VerticalAlignment.Bottom;
            shelf.Children.Add(column.Col(i));
        }

        var ruler = new Canvas { Height = 16, IsHitTestVisible = false }.A11yHidden();
        ruler.SizeChanged += (_, e) => DrawRuler(ruler, e.NewSize.Width, text);

        var shelfGroup = new Library.AccessibleGroup("Window icons: colors, cute and incognito", shelf) { ControlType = AutomationControlType.Image };
        var stack = UI.UI.VStack(0, eyebrow, title, Spacer(24), shelfGroup, Spacer(10), ruler);
        stack.Padding = new Thickness(22, 26, 22, 22);

        var layers = new Grid();
        layers.Children.Add(sky);
        layers.Children.Add(stack);
        if (!contrast) layers.SizeChanged += (_, e) => DrawStars(sky, e.NewSize);

        return new Border
        {
            CornerRadius = new CornerRadius(12),
            Background = contrast ? Theme.CardBackground : SkyBrush(),
            BorderBrush = contrast ? Theme.CardStroke : null,
            BorderThickness = contrast ? new Thickness(1) : new Thickness(0),
            Child = layers,
        };
    }

    private static Brush SkyBrush()
    {
        var brush = new RadialGradientBrush
        {
            Center = new Point(0.8, 0),
            GradientOrigin = new Point(0.8, 0),
            RadiusX = 1.1,
            RadiusY = 1.0,
            FallbackColor = Theme.BrandLight,
        };
        brush.GradientStops.Add(new GradientStop { Color = Theme.BrandLight, Offset = 0 });
        brush.GradientStops.Add(new GradientStop { Color = Dusk, Offset = 0.5 });
        brush.GradientStops.Add(new GradientStop { Color = Night, Offset = 1 });
        return brush;
    }

    private static Border Spacer(double height) => new() { Height = height };

    private static FrameworkElement IconPicture(AppIcon icon, double size) => new Border
    {
        Width = size,
        Height = size,
        CornerRadius = new CornerRadius(size * 0.225),
        Child = new Image
        {
            Source = new BitmapImage(new Uri("ms-appx:///" + icon.PreviewPath().Replace('\\', '/'))),
            Stretch = Stretch.UniformToFill,
        },
    }.A11yHidden();

    private static void DrawRuler(Canvas ruler, double width, Brush brush)
    {
        ruler.Children.Clear();
        if (width <= 0) return;
        const int steps = 30;
        var first = width / (Shelves.Length * 2);
        var last = width - first;
        for (var step = 0; step <= steps; step++)
        {
            var major = step % (steps / (Shelves.Length - 1)) == 0;
            var mark = new Rectangle
            {
                Width = major ? 3 : 2,
                Height = major ? 16 : 7,
                RadiusX = 1,
                RadiusY = 1,
                Fill = brush,
                Opacity = major ? 1 : 0.35,
            };
            Canvas.SetLeft(mark, first + (last - first) * step / steps - mark.Width / 2);
            Canvas.SetTop(mark, 16 - mark.Height);
            ruler.Children.Add(mark);
        }
    }

    private static void DrawStars(Canvas sky, Size size)
    {
        sky.Children.Clear();
        var random = new Random(7);
        var white = new SolidColorBrush(Colors.White);
        for (var i = 0; i < 60; i++)
        {
            var radius = 0.3 + random.NextDouble() * 1.3;
            var star = new Ellipse { Width = radius * 2, Height = radius * 2, Fill = white, Opacity = 0.25 + random.NextDouble() * 0.6 };
            Canvas.SetLeft(star, random.NextDouble() * size.Width);
            Canvas.SetTop(star, random.NextDouble() * size.Height * 0.75);
            sky.Children.Add(star);
        }
    }

    private static FrameworkElement FeatureCard()
    {
        var rows = UI.UI.VStack(0);
        var features = CloudPlusUnlock.Features;
        for (var i = 0; i < features.Count; i++)
        {
            if (i > 0) rows.Children.Add(new Rectangle { Height = 1, Fill = Theme.Divider, Margin = new Thickness(62, 0, 0, 0) }.A11yHidden());
            rows.Children.Add(FeatureRow(features[i]));
        }
        return new Border
        {
            Background = Theme.CardBackground,
            BorderBrush = Theme.CardStroke,
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(0, 4, 0, 4),
            Child = rows,
        };
    }

    private static FrameworkElement FeatureRow(CloudPlusFeature feature)
    {
        var grid = UI.UI.Grid("Auto,*,Auto", columnSpacing: 12);
        grid.Padding = new Thickness(14, 10, 16, 10);
        var badge = new Border
        {
            Width = 36,
            Height = 36,
            CornerRadius = new CornerRadius(18),
            Background = Theme.AccentSubtle,
            VerticalAlignment = VerticalAlignment.Center,
            Child = UI.UI.Icon(feature.Symbol, 16, Theme.Accent).Also(i =>
            {
                i.HorizontalAlignment = HorizontalAlignment.Center;
                i.VerticalAlignment = VerticalAlignment.Center;
            }),
        }.A11yHidden();
        grid.Children.Add(badge.Col(0));
        var title = UI.UI.Text(feature.Title, Theme.Style.Headline);
        var labels = UI.UI.VStack(2, title, UI.UI.Secondary(feature.Detail, Theme.Style.Footnote));
        labels.VerticalAlignment = VerticalAlignment.Center;
        grid.Children.Add(labels.Col(1));
        grid.Children.Add(UI.UI.Icon("checkmark", 14, Theme.Success)
            .Also(i => i.VerticalAlignment = VerticalAlignment.Center).A11yHidden().Col(2));
        var row = new Library.AccessibleGroup($"{feature.Title}. {feature.Detail}", grid);
        AutomationProperties.SetAutomationId(row, $"cloudPlus.feature.{feature.Id}");
        return row;
    }
}
