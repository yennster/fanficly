using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Library;

/// <summary>
/// The Library's Fanficly Cloud line over the search box (Swift:
/// <c>LibraryCloudStatus</c>): whether the library syncs, and a click opens
/// Settings → Fanficly Cloud to sign in or check the sync. Demo mode, which has
/// no Fanficly Cloud, leaves it out (the README and Store pictures) unless
/// launched with <c>-demoCloudStatus</c>.
/// </summary>
public sealed class LibraryCloudStatus
{
    public enum State { Off, SigningIn, Waiting, Syncing, Synced, Failed }

    public static bool IsShown => !AppHost.IsDemoMode || Environment.GetCommandLineArgs().Contains("-demoCloudStatus");

    public Button Element { get; }
    /// <summary>The line in the search box's centered column.</summary>
    public Grid Host { get; }

    public LibraryCloudStatus(Action open)
    {
        Element = new Button
        {
            Background = Theme.SubtleFill,
            BorderBrush = Theme.Transparent,
            CornerRadius = new CornerRadius(14),
            Padding = new Thickness(10, 4, 12, 4),
            HorizontalAlignment = HorizontalAlignment.Left,
        };
        Host = new Grid { MaxWidth = 912, Margin = new Thickness(24, 4, 24, 4) };
        Host.Children.Add(Element);
        AutomationProperties.SetAutomationId(Element, "library.cloudStatus");
        Element.Click += (_, _) => open();
        Update();
    }

    public static State Of(CloudSync? cloud) => cloud switch
    {
        null => State.Off,
        { IsSignedIn: false, IsSigningIn: true } => State.SigningIn,
        { IsSignedIn: false } => State.Off,
        { IsSyncing: true } => State.Syncing,
        { LastError: not null } => State.Failed,
        { LastSyncedAt: null } => State.Waiting,
        _ => State.Synced,
    };

    public static string Title(State state) => state switch
    {
        State.SigningIn => "Signing in to Fanficly Cloud",
        State.Waiting => "Not synced with Fanficly Cloud yet",
        State.Syncing => "Syncing with Fanficly Cloud",
        State.Synced => "Synced with Fanficly Cloud",
        State.Failed => "Couldn't sync with Fanficly Cloud",
        _ => "Not on Fanficly Cloud",
    };

    public void Update()
    {
        var state = Of(CloudSync.Shared);
        var (symbol, brush) = state switch
        {
            State.Synced => ("checkmark.circle", Theme.Success),
            State.Failed => ("exclamationmark.triangle", Theme.Warning),
            _ => ("icloud", Theme.TextSecondary),
        };
        var title = Title(state);
        var label = UI.UI.Label(symbol, title, Theme.Style.Subheadline, Theme.TextPrimary, spacing: 6, maxLines: 1);
        if (label.Children[0] is FrameworkElement icon)
        {
            if (icon is IconElement glyph) glyph.Foreground = brush;
            icon.A11yHidden();
        }
        Element.Content = label;
        AutomationProperties.SetName(Element, title);
        var help = state == State.Off ? "Sign in to Fanficly Cloud" : "Fanficly Cloud settings";
        AutomationProperties.SetHelpText(Element, help);
        ToolTipService.SetToolTip(Element, help);
    }
}
