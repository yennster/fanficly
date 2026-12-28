using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Library;

/// <summary>
/// The Library's Fanficly Cloud line over the search box (Swift:
/// <c>LibraryCloudStatus</c>): whether the library syncs, and a click opens
/// Settings → Fanficly Cloud to sign in or check the sync.
/// </summary>
public sealed class LibraryCloudStatus
{
    public enum State { Off, Syncing, Synced, Failed }

    public Button Element { get; }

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
        AutomationProperties.SetAutomationId(Element, "library.cloudStatus");
        Element.Click += (_, _) => open();
        Update();
    }

    public static State Of(CloudSync? cloud) => cloud switch
    {
        null => State.Off,
        { IsSignedIn: false, IsSigningIn: true } => State.Syncing,
        { IsSignedIn: false } => State.Off,
        { IsSyncing: true } => State.Syncing,
        { LastError: not null } => State.Failed,
        _ => State.Synced,
    };

    public static string Title(State state) => state switch
    {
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
        Element.Content = UI.UI.Label(symbol, title, Theme.Style.Subheadline, brush, spacing: 6, maxLines: 1);
        Element.Foreground = brush;
        AutomationProperties.SetName(Element, title);
        var help = state == State.Off ? "Sign in to Fanficly Cloud" : "Fanficly Cloud settings";
        AutomationProperties.SetHelpText(Element, help);
        ToolTipService.SetToolTip(Element, help);
    }
}
