using Fanficly.App.Services;
using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.ApplicationModel.DataTransfer;

namespace Fanficly.App.Views.Settings;

/// <summary>Settings → About → Get Help (Swift's <c>SupportView</c>): the
/// diagnostics a report carries, shown in full before anything is sent, then
/// GitHub Discussions (public) and email (private). Both open with the
/// diagnostics already in the text, in the browser and the default mail app,
/// where the reader can still edit them.</summary>
public sealed class SupportScreen : Screen
{
    private static FontFamily? _mono;
    private static FontFamily Mono => _mono ??= new FontFamily("Cascadia Mono,Consolas");

    private readonly SupportDiagnostics _diagnostics = SupportDiagnosticsSource.Current();
    private readonly DateTimeOffset _now = DateTimeOffset.Now;
    private string DiagnosticsText => _diagnostics.Text(_now);

    public SupportScreen() => Title = Strings.Get("Support_Title");

    protected override FrameworkElement Build()
    {
        var text = UI.UI.Text(DiagnosticsText, Theme.Style.Footnote, selectable: true);
        text.FontFamily = Mono;
        text.TextWrapping = TextWrapping.Wrap;
        text.Margin = new Thickness(14, 12, 14, 12);
        AutomationProperties.SetAutomationId(text, "support.diagnostics");

        Button? copy = null;
        copy = SettingsKit.ActionRow(Strings.Get("Support_Copy"), () => Copy(copy!), "doc.on.doc", automationId: "support.copy");

        var discussion = Destination(Strings.Get("Support_Discussion"), Strings.Get("Support_Public"),
            "bubble.left.and.bubble.right", UI.UI.ButtonKind.Accent,
            () => _ = SettingsKit.OpenUriAsync(SupportLinks.Discussion(_diagnostics, _now).AbsoluteUri), "support.discussion");
        var email = Destination(Strings.Get("Support_Email"), Strings.Get("Support_Private"),
            "envelope", UI.UI.ButtonKind.Standard,
            () => _ = SettingsKit.OpenUriAsync(SupportLinks.Email(_diagnostics, _now).AbsoluteUri), "support.email");

        var page = UI.UI.VStack(18,
            UI.UI.Section(Strings.Get("Support_Sent"), [text, copy]),
            UI.UI.VStack(10, discussion, email));
        return SettingsKit.Page(page, "settings.support.page");
    }

    /// <summary>A full-width button: the destination, and under it whether it's
    /// public or private, read together by Narrator.</summary>
    private static Button Destination(string title, string tag, string sfSymbol, UI.UI.ButtonKind kind, Action onClick, string automationId)
    {
        var label = UI.UI.Grid("Auto,Auto", columnSpacing: 10);
        label.HorizontalAlignment = HorizontalAlignment.Center;
        label.Children.Add(UI.UI.Icon(sfSymbol, 18).Also(i => i.VerticalAlignment = VerticalAlignment.Center).A11yHidden().Col(0));
        label.Children.Add(UI.UI.VStack(0,
            UI.UI.Text(title, Theme.Style.Body).Also(t => t.FontWeight = FontWeights.SemiBold),
            UI.UI.Text(tag, Theme.Style.Caption).Also(t => t.Opacity = 0.8)).Col(1));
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

    private void Copy(Button row)
    {
        try
        {
            var package = new DataPackage { RequestedOperation = DataPackageOperation.Copy };
            package.SetText(DiagnosticsText.ReplaceLineEndings("\r\n"));
            Clipboard.SetContent(package);
            Clipboard.Flush();
            MainWindow.Current?.ShowMessage(Strings.Get("Support_Copied"));
        }
        catch (Exception e)
        {
            AppHost.Log($"Copying the diagnostics failed: {e.GetType().Name}");
            MainWindow.Current?.ShowMessage(Strings.Get("Support_CopyFailed"), null, InfoBarSeverity.Error);
        }
        row.Focus(FocusState.Programmatic);
    }
}
