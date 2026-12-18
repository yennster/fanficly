using System.Globalization;
using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Settings;

/// <summary>Settings → About → What's New (#422; the Swift WhatsNewHistoryView):
/// every release's highlights, newest first, from the changelog both apps share,
/// headed by date rather than the Apple app's version numbers. The app doesn't
/// pop it up after an update; readers find it here.</summary>
public sealed class WhatsNewScreen : Screen
{
    public WhatsNewScreen() => Title = "What's New";

    protected override FrameworkElement Build()
    {
        var page = UI.UI.VStack(18);
        var releases = WhatsNew.Releases;
        if (releases.Count == 0)
            page.Children.Add(UI.UI.EmptyState("sparkles", "No updates listed"));
        foreach (var release in releases)
        {
            // By date: the changelog's versions are the Apple app's, and this
            // app's own version numbers (Settings → About) differ.
            var header = release.Date is { } date ? LongDate(date) : "Coming soon";
            page.Children.Add(UI.UI.Section(header,
                release.Themes.Select(t => (UIElement)ThemeRow(t).Margin(14, 10, 14, 10))));
        }
        return SettingsKit.Page(page, "settings.whatsNew.page");
    }

    internal static string LongDate(DateOnly date) => date.ToString("D", CultureInfo.CurrentCulture);

    /// <summary>One theme: its icon, title and line, read as one item.</summary>
    internal static FrameworkElement ThemeRow(WhatsNewTheme theme)
    {
        var row = UI.UI.Grid("Auto,*", columnSpacing: 12);
        row.Children.Add(UI.UI.Icon(theme.Icon, 16, Theme.Accent)
            .Also(i => { i.VerticalAlignment = VerticalAlignment.Top; i.Margin = new Thickness(0, 2, 0, 0); })
            .A11yHidden().Col(0));
        row.Children.Add(UI.UI.VStack(2,
            UI.UI.Text(theme.Title, Theme.Style.Headline),
            UI.UI.Secondary(theme.Detail, Theme.Style.Body)).Col(1));
        AutomationProperties.SetName(row, $"{theme.Title}. {theme.Detail}");
        return row;
    }
}
