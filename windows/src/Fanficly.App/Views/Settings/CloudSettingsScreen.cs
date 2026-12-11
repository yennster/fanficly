using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Settings;

/// <summary>
/// Settings → Fanficly Cloud (Swift: <c>CloudSettingsView</c>): the optional
/// sign-in that syncs this PC's library with the reader's other devices, the
/// web and their AI assistant, and brings Cloud+ bought on the web. Signing in
/// opens Fanficly Cloud's own page in the default browser (an emailed code, no
/// password), which comes back to a one-time listener on 127.0.0.1
/// (<see cref="CloudLoopback"/>).
/// </summary>
public sealed class CloudSettingsScreen : Screen
{
    /// <summary>How long the browser has to come back before the sign-in gives up.</summary>
    private static readonly TimeSpan BrowserTimeout = TimeSpan.FromMinutes(10);

    private readonly Grid _host = new();
    private bool _appearing;

    public CloudSettingsScreen() => Title = "Fanficly Cloud";

    private static CloudSync? Cloud => CloudSync.Shared;

    protected override FrameworkElement Build()
    {
        Render();
        return _host;
    }

    public override void OnAppearing()
    {
        if (_appearing) return;
        _appearing = true;
        if (Cloud is { } cloud) cloud.Changed += OnCloudChanged;
        if (IsBuilt) Render();
    }

    public override void OnDisappearing()
    {
        if (!_appearing) return;
        _appearing = false;
        if (Cloud is { } cloud) cloud.Changed -= OnCloudChanged;
    }

    /// <summary>The sync engine reports from its own threads.</summary>
    private void OnCloudChanged() => MainWindow.Current?.DispatcherQueue.TryEnqueue(() =>
    {
        if (_appearing && IsBuilt) Render();
    });

    private void Render()
    {
        var offset = _host.Children.Count > 0 && _host.Children[0] is ScrollViewer old ? old.VerticalOffset : 0;
        var sections = Cloud is { IsSignedIn: true } cloud ? SignedIn(cloud) : SignedOut(Cloud);
        var page = SettingsKit.Page(UI.UI.VStack(18, [.. sections]), "settings.cloud.page");
        if (offset > 0) page.Loaded += (_, _) => page.ChangeView(null, offset, null, disableAnimation: true);
        _host.Children.Clear();
        _host.Children.Add(page);
    }

    // MARK: - Signed in

    private List<UIElement> SignedIn(CloudSync cloud)
    {
        var account = new List<UIElement>
        {
            UI.UI.SettingsRow("Signed in as", UI.UI.Secondary(cloud.Email ?? "…", Theme.Style.Body), sfSymbol: "person.crop.circle")
                .Also(r => AutomationProperties.SetAutomationId(r, "settings.cloud.email")),
        };
        if (cloud.PlanName is { } plan)
            account.Add(UI.UI.SettingsRow("Plan", UI.UI.Secondary(plan, Theme.Style.Body), sfSymbol: "star"));

        var syncRows = new List<UIElement>
        {
            SettingsKit.ActionRow(cloud.IsSyncing ? "Syncing…" : "Sync Now", () => _ = cloud.SyncNowAsync(),
                "arrow.triangle.2.circlepath", automationId: "settings.cloud.syncNow").Also(b => b.IsEnabled = !cloud.IsSyncing),
            UI.UI.SettingsRow("Last synced", UI.UI.Secondary(
                cloud.LastSyncedAt is { } at ? at.ToLocalTime().ToString("g") : "Not yet", Theme.Style.Body)),
        };
        if (cloud.LastError is { } error) syncRows.Add(ErrorRow(error));

        return
        [
            UI.UI.Section("Account", account,
                footer: "Your library, notes, tags, folders, stars, reading places and reading time sync with Fanficly Cloud and your other devices automatically. Chapter text stays on this PC."),
            UI.UI.Section("Sync", syncRows),
            UI.UI.Section(null,
            [
                SettingsKit.LinkRow("Open Fanficly Cloud", () => _ = SettingsKit.OpenUriAsync(FanficlyCloud.Origin),
                    "arrow.up.right.square", chevron: false, automationId: "settings.cloud.open"),
                SettingsKit.LinkRow("Connect Claude or ChatGPT", () => _ = SettingsKit.OpenUriAsync(FanficlyCloud.ConnectUrl),
                    "arrow.up.right.square", chevron: false, automationId: "settings.cloud.connect"),
            ]),
            UI.UI.Section(null,
            [
                SettingsKit.ActionRow("Sign Out", () => _ = SignOutAsync(cloud), destructive: true, automationId: "settings.cloud.signOut"),
            ]),
        ];
    }

    private static async Task SignOutAsync(CloudSync cloud)
    {
        if (!await Dialogs.ConfirmAsync("Sign out of Fanficly Cloud?",
                "Your library stays on this PC and on Fanficly Cloud, but they stop syncing until you sign in again.",
                "Sign Out", destructive: true)) return;
        cloud.SignOut();
        MainWindow.Current?.Announce("Signed out of Fanficly Cloud");
    }

    // MARK: - Signed out

    private List<UIElement> SignedOut(CloudSync? cloud)
    {
        var rows = new List<UIElement>
        {
            UI.UI.Text("Fanficly Cloud is an optional account. Signed in, your library, notes, tags, folders, stars, reading places and reading time sync on their own between this PC, your other Fanficly apps on iPhone, iPad, Mac and Windows, and the web, and an AI assistant like Claude or ChatGPT can find and update your library when you ask it to. Chapter text stays on your PC.", wrap: true)
                .Also(t => t.Margin = new Thickness(16, 12, 16, 12)),
        };
        if (cloud is { IsSigningIn: true })
        {
            var grid = UI.UI.Grid("*,Auto", columnSpacing: 8);
            grid.Children.Add(UI.UI.Text("Waiting for your browser…", foreground: Theme.Accent).Col(0));
            grid.Children.Add(new ProgressRing { IsActive = true, Width = 18, Height = 18 }.Col(1));
            rows.Add(UI.UI.NavRow(grid, () => { }, "Waiting for your browser", chevron: false).Also(b => b.IsEnabled = false));
            rows.Add(SettingsKit.ActionRow("Cancel", cloud.CancelSignIn, "xmark", automationId: "settings.cloud.cancel"));
        }
        else
        {
            rows.Add(SettingsKit.ActionRow(cloud is { IsSyncing: true } ? "Syncing…" : "Sign In to Fanficly Cloud",
                    () => _ = SignInAsync(), "person.crop.circle", automationId: "settings.cloud.signIn")
                .Also(b => b.IsEnabled = cloud is not null));
        }
        if (cloud?.LastError is { } error) rows.Add(ErrorRow(error));

        return
        [
            UI.UI.Section(null, rows,
                footer: cloud is null
                    ? "Fanficly Cloud isn't available while this copy of Fanficly can't open your library, or in demo mode."
                    : "Signing in opens Fanficly Cloud in your browser and sends a 6-digit code to your email; there's no password. A new account starts free. Without signing in, Fanficly never talks to any server but AO3."),
            UI.UI.Section(null,
            [
                SettingsKit.LinkRow("About Fanficly Cloud", () => _ = SettingsKit.OpenUriAsync(FanficlyCloud.Origin),
                    "arrow.up.right.square", chevron: false, automationId: "settings.cloud.about"),
                SettingsKit.LinkRow("Fanficly Cloud's privacy policy", () => _ = SettingsKit.OpenUriAsync(FanficlyCloud.PrivacyUrl),
                    "arrow.up.right.square", chevron: false, automationId: "settings.cloud.privacy"),
            ]),
        ];
    }

    private static Grid ErrorRow(string error)
    {
        var row = UI.UI.SettingsRow(error, sfSymbol: "exclamationmark.triangle");
        AutomationProperties.SetAutomationId(row, "settings.cloud.error");
        AutomationProperties.SetName(row, error);
        return row;
    }

    /// <summary>Opens the sign-in page in the browser and waits for it to come
    /// back to the loopback listener (or for Cancel, or ten minutes).</summary>
    private static async Task SignInAsync()
    {
        if (Cloud is not { } cloud) return;
        var ui = MainWindow.Current?.DispatcherQueue;
        await cloud.SignInAsync(async ct =>
        {
            using var loopback = new CloudLoopback();
            var request = new CloudSignInRequest(loopback.RedirectUri);
            if (!await Windows.System.Launcher.LaunchUriAsync(request.AuthorizeUrl))
                throw new CloudException(CloudErrorKind.SignInRefused, "Fanficly couldn't open your browser.");
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(BrowserTimeout);
            try
            {
                var callback = await loopback.WaitForCallbackAsync(request.State, timeout.Token);
                // Back from the browser: bring Fanficly forward again.
                ui?.TryEnqueue(() => MainWindow.Current?.Activate());
                return (request, callback);
            }
            catch (OperationCanceledException) when (!ct.IsCancellationRequested)
            {
                return null;
            }
        });
    }
}
