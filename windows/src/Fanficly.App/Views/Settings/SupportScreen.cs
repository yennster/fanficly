using Fanficly.App.Services;
using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Settings;

/// <summary>Settings → About → Get Help (Swift's <c>SupportView</c>): GitHub
/// Discussions (public) and email (private). Both open with the diagnostics,
/// read when clicked, already in the text, in the browser and the default mail
/// app, where the reader sees and can edit them before sending.</summary>
public sealed class SupportScreen : Screen
{
    public SupportScreen() => Title = Strings.Get("Support_Title");

    protected override FrameworkElement Build()
    {
        var discussion = Destination(Strings.Get("Support_Discussion"), Strings.Get("Support_Public"),
            "bubble.left.and.bubble.right", UI.UI.ButtonKind.Accent,
            () => _ = SettingsKit.OpenUriAsync(SupportLinks.Discussion(SupportDiagnosticsSource.Current(), DateTimeOffset.Now).AbsoluteUri),
            "support.discussion");
        var email = Destination(Strings.Get("Support_Email"), Strings.Get("Support_Private"),
            "envelope", UI.UI.ButtonKind.Standard,
            () => _ = SettingsKit.OpenUriAsync(SupportLinks.Email(SupportDiagnosticsSource.Current(), DateTimeOffset.Now).AbsoluteUri),
            "support.email");
        return SettingsKit.Page(UI.UI.VStack(10, discussion, email), "settings.support.page");
    }

    /// <summary>A full-width button: the destination, and under it whether it's
    /// public or private, read together by Narrator.</summary>
    private static Button Destination(string title, string tag, string sfSymbol, UI.UI.ButtonKind kind, Action onClick, string automationId)
    {
        var label = UI.UI.Grid("Auto,*", columnSpacing: 10);
        label.HorizontalAlignment = HorizontalAlignment.Center;
        label.Children.Add(UI.UI.Icon(sfSymbol, 18).Also(i => i.VerticalAlignment = VerticalAlignment.Center).A11yHidden().Col(0));
        label.Children.Add(UI.UI.VStack(0,
            UI.UI.Text(title, Theme.Style.Body).Also(t => t.FontWeight = FontWeights.SemiBold),
            UI.UI.Text(tag, Theme.Style.Caption)).Col(1));
        var button = new Button
        {
            Content = label,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Center,
            Padding = new Thickness(16, 10, 16, 10),
            MinHeight = 56,
        };
        UI.UI.ApplyKind(button, kind);
        AutomationProperties.SetName(button, $"{title}, {tag}");
        AutomationProperties.SetAutomationId(button, automationId);
        button.Click += (_, _) => onClick();
        return button;
    }
}
