using System.ComponentModel;
using Fanficly.App.Platform;
using Fanficly.App.Services;
using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.App.Views.Account;
using Fanficly.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Settings;

/// <summary>
/// The Settings tab (SettingsView): account, reader, appearance, library,
/// sync, notifications, content &amp; safety, input, privacy and about, as
/// grouped cards in the Windows 11 Settings style. Reader settings, sync,
/// keyboard shortcuts, privacy and about open as sub-pages.
/// </summary>
public sealed class SettingsScreen : Screen
{
    /// <summary>"library.showReadingProgress": the Library rows' progress bar.</summary>
    public const string ShowReadingProgressKey = "library.showReadingProgress";

    private readonly StackPanel _accountHost = new();
    private readonly StackPanel _notificationsHost = new();
    private readonly StackPanel _storageHost = new();
    private Expander? _controllerExpander;
    private TextBlock? _controllerStatus;
    private Button? _syncRow;
    private Button? _colorThemeRow;
    private bool _signingOut;
    private bool _appearing;

    public SettingsScreen() => Title = "Settings";

    protected override FrameworkElement Build()
    {
        AutomationProperties.SetAutomationId(_accountHost, "settings.account");
        RefreshAccount();
        RefreshNotifications();
        RefreshStorage();

        var page = UI.UI.VStack(18,
            _accountHost,
            UI.UI.Section("Reader",
            [
                SettingsKit.LinkRow("Theme & typography", () => Navigator.Push(new ReaderSettingsScreen()), "textformat",
                    "Profiles, fonts, spacing, page layout and Listen", automationId: "settings.reader"),
            ]),
            AppearanceSection(),
            UI.UI.Section("Library",
            [
                SettingsKit.ToggleRow("Show reading progress",
                    KeyValueStores.Default.GetBool(ShowReadingProgressKey, true),
                    on => KeyValueStores.Default.SetBool(ShowReadingProgressKey, on),
                    "chart.bar.xaxis", automationId: "settings.showReadingProgress"),
            ], footer: "Shows a progress bar and percentage on works you've started. Your reading position is always saved — this only hides the display."),
            UI.UI.Section("Reading Stats",
            [
                SettingsKit.ToggleRow("Keep reading stats",
                    ReadingStatsSetting.IsEnabled(),
                    on => KeyValueStores.Default.SetBool(ReadingStatsSetting.Key, on),
                    "chart.bar.xaxis", automationId: "settings.readingStats"),
            ], footer: "Records your reading time and the stories you finish for the Stats tab. Turned off, nothing new is recorded, Stats is hidden and your reading streak pauses. What's already recorded is kept, and comes back if you turn this on again."),
            _storageHost,
            SyncSection(),
            _notificationsHost,
            // The Content & Safety section (mature filter, hidden works, content policy):
            Views.Account.ContentSafetyViews.Section(),
            InputSection(),
            UI.UI.Section("Privacy",
            [
                SettingsKit.LinkRow("What this app sees and stores", () => Navigator.Push(new PrivacyScreen()), "hand.raised",
                    automationId: "settings.privacy"),
            ]),
            UI.UI.Section("About",
            [
                SettingsKit.LinkRow("About Fanficly", () => Navigator.Push(new AboutScreen()), "info.circle",
                    $"Version {AppHost.AppVersion}", automationId: "settings.about"),
                // Every release's highlights (#422), as the dialog after an update shows them.
                SettingsKit.LinkRow("What's New", () => Navigator.Push(new WhatsNewScreen()), "sparkles",
                    automationId: "settings.whatsNew"),
                SettingsKit.LinkRow(Strings.Get("Support_Title"), () => Navigator.Push(new SupportScreen()), "questionmark.circle",
                    automationId: "settings.support"),
            ]));
        return SettingsKit.Page(page, "settings.list");
    }

    public override void OnAppearing()
    {
        if (_appearing) return;
        _appearing = true;
        AppHost.Auth.PropertyChanged += OnAuthChanged;
        GamepadInput.ControllersChanged += RefreshController;
        if (MainWindow.Current is { } window) window.Activated += OnWindowActivated;
        if (IsBuilt)
        {
            // Sign-in, sync and notification state can change while away
            // (the sign-in page, Windows Settings, a controller plugged in).
            RefreshAccount();
            RefreshNotifications();
            RefreshSyncRow();
            RefreshColorThemeRow();
            RefreshController();
            RefreshStorage();
        }
    }

    /// <summary>Settings → Storage (#173): how much room the saved EPUB files
    /// take, and a button that removes them all. The saved chapter text stays,
    /// so every story still reads offline, still shows as Downloaded and still
    /// exports as EPUB (built from the text).</summary>
    private void RefreshStorage()
    {
        var storage = WorkPersistence.SavedEpubStorage();
        var summary = storage.Count == 0
            ? "None"
            : $"{storage.Count} {(storage.Count == 1 ? "file" : "files")}, {FormatBytes(storage.Bytes)}";
        var size = UI.UI.SettingsRow("Saved EPUB files", UI.UI.Secondary(summary, Theme.Style.Body), sfSymbol: "book");
        AutomationProperties.SetName(size, $"Saved EPUB files: {summary}");
        AutomationProperties.SetAutomationId(size, "settings.storage.epubs");
        var exportAll = SettingsKit.ActionRow("Export All Downloaded EPUBs…", () => _ = ExportAllEpubsAsync(), "books.vertical",
            automationId: "settings.storage.exportEpubs");
        var remove = SettingsKit.ActionRow("Remove Saved EPUB Files…", () => _ = RemoveEpubsAsync(storage.Count), "trash",
            destructive: true, automationId: "settings.storage.removeEpubs").Also(b => b.IsEnabled = storage.Count > 0);
        _storageHost.Children.Clear();
        _storageHost.Children.Add(UI.UI.Section("Storage", [size, exportAll, remove],
            footer: "Download keeps AO3's EPUB file of each story as well as its text, so you can export it to another app even when you're offline. Removing the files frees up space; your stories, reading progress and Downloaded badges stay. Books you imported keep their original files."));
    }

    private async Task RemoveEpubsAsync(int count)
    {
        var confirmed = await Dialogs.ConfirmAsync(
            $"Remove {count} saved EPUB {(count == 1 ? "file" : "files")}?",
            "Your stories stay saved and still read offline. Export can still make an EPUB of any saved story.",
            "Remove EPUB Files", destructive: true);
        if (!confirmed) return;
        var removed = WorkPersistence.RemoveAllSavedEpubs();
        RefreshStorage();
        MainWindow.Current.ShowMessage("EPUB files removed", $"Removed {removed} {(removed == 1 ? "file" : "files")}.");
    }

    private bool _exportingEpubs;

    /// <summary>Export All Downloaded EPUBs (#417; Swift: <c>BulkEPUBExporter</c>):
    /// the count and an estimated size, a folder to write into, then one
    /// <c>.epub</c> per downloaded story, made offline (<see cref="BulkEpubExport"/>),
    /// with progress and Cancel.</summary>
    private async Task ExportAllEpubsAsync()
    {
        if (_exportingEpubs) return;
        _exportingEpubs = true;
        try
        {
            var plan = BulkEpubExport.MakePlan(AppHost.Library, id => UndoQueue.Shared.IsPending(UndoQueue.Keys.Work(id)));
            if (plan.Count == 0)
            {
                await Dialogs.AlertAsync("Nothing to Export", "There were no downloaded stories to export.");
                return;
            }
            var confirmed = await Dialogs.ConfirmAsync(
                $"Export {plan.Count} EPUB {(plan.Count == 1 ? "file" : "files")} (about {FormatBytes(plan.EstimatedBytes)})?",
                "Makes one EPUB file per story from what's saved on this PC, without going online, in a folder you choose.",
                "Choose Folder…");
            if (!confirmed) return;
            var picker = new Windows.Storage.Pickers.FolderPicker
            {
                SuggestedStartLocation = Windows.Storage.Pickers.PickerLocationId.DocumentsLibrary,
            };
            picker.FileTypeFilter.Add("*");
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(MainWindow.Current));
            var folder = await picker.PickSingleFolderAsync();
            if (folder is null) return;
            await RunEpubExportAsync(plan, folder.Path);
        }
        finally
        {
            _exportingEpubs = false;
        }
    }

    private static async Task RunEpubExportAsync(BulkEpubExport.Plan plan, string folder)
    {
        var label = UI.UI.Text($"0 of {plan.Count}", Theme.Style.Body);
        var bar = new ProgressBar { Minimum = 0, Maximum = Math.Max(plan.Count, 1), MinHeight = 4, MinWidth = 300 };
        AutomationProperties.SetName(bar, "Export progress");
        var dialog = new ContentDialog
        {
            Title = "Exporting EPUBs…",
            Content = UI.UI.VStack(10, label, bar),
            CloseButtonText = "Cancel",
        };
        using var cts = new CancellationTokenSource();
        // Progress<T> posts to the UI thread, where this runs.
        var progress = new Progress<int>(done =>
        {
            label.Text = $"{done} of {plan.Count}";
            bar.Value = done;
        });
        MainWindow.Current.Announce($"Exporting {plan.Count} EPUB {(plan.Count == 1 ? "file" : "files")}.");
        var export = BulkEpubExport.ExportAsync(plan, AppHost.Library, folder, progress, cts.Token);
        // Close the dialog when the export ends, but only once it's open: Hide
        // does nothing to a dialog still waiting its turn, which would then
        // sit at "N of N" until Cancel.
        dialog.Opened += (_, _) =>
        {
            if (export.IsCompleted) dialog.Hide();
            else _ = export.ContinueWith(_ => dialog.DispatcherQueue.TryEnqueue(dialog.Hide), TaskScheduler.Default);
        };
        await Dialogs.ShowAsync(dialog);
        // Closed before the export finished: that was Cancel.
        if (!export.IsCompleted) cts.Cancel();
        try
        {
            var written = await export;
            var folderName = Path.GetFileName(folder.TrimEnd(Path.DirectorySeparatorChar));
            MainWindow.Current.ShowMessage("EPUBs Exported",
                $"{written.Count} EPUB {(written.Count == 1 ? "file" : "files")} saved in {(folderName.Length > 0 ? folderName : folder)}.");
        }
        catch (OperationCanceledException)
        {
            MainWindow.Current.ShowMessage("Export Cancelled", "The files already written stay in the folder.", InfoBarSeverity.Informational);
        }
        catch (Exception e)
        {
            AppHost.Log($"EPUB export failed: {e}");
            await Dialogs.AlertAsync("Export Failed", $"Couldn't write the EPUB files: {e.Message}");
        }
    }

    /// <summary>"12.3 MB", like the Mac's file sizes (decimal units).</summary>
    internal static string FormatBytes(long bytes)
    {
        string[] units = ["bytes", "KB", "MB", "GB"];
        double value = bytes;
        var unit = 0;
        while (value >= 1000 && unit < units.Length - 1) { value /= 1000; unit++; }
        return unit == 0 ? $"{bytes} {(bytes == 1 ? "byte" : "bytes")}" : $"{value:0.#} {units[unit]}";
    }

    public override void OnDisappearing()
    {
        if (!_appearing) return;
        _appearing = false;
        AppHost.Auth.PropertyChanged -= OnAuthChanged;
        GamepadInput.ControllersChanged -= RefreshController;
        if (MainWindow.Current is { } window) window.Activated -= OnWindowActivated;
    }

    private void OnAuthChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(AuthState.Username) or nameof(AuthState.IsSessionExpired) or nameof(AuthState.IsSessionSaved) or null)
            MainWindow.Current?.DispatcherQueue.TryEnqueue(RefreshAccount);
    }

    /// <summary>Coming back from Windows Settings: notification permission may have changed.</summary>
    private void OnWindowActivated(object sender, WindowActivatedEventArgs e)
    {
        if (e.WindowActivationState != WindowActivationState.Deactivated) RefreshNotifications();
    }

    // MARK: - Account

    private void RefreshAccount()
    {
        _accountHost.Children.Clear();
        var username = AppHost.Auth.Username;
        var expired = AppHost.Auth.IsSessionExpired;
        UIElement trailing;
        if (username is null)
        {
            trailing = UI.UI.Button("Sign In", Routes.OpenLogin, kind: UI.UI.ButtonKind.Accent)
                .Also(b => AutomationProperties.SetAutomationId(b, "settings.signIn"));
        }
        else
        {
            var signOut = UI.UI.Button(_signingOut ? "Signing Out…" : "Sign Out", () => _ = SignOutAsync(), kind: UI.UI.ButtonKind.Destructive)
                .Also(b => { b.IsEnabled = !_signingOut; AutomationProperties.SetAutomationId(b, "settings.signOut"); });
            // An expired session (#131) needs a way back in, not just out.
            trailing = expired
                ? UI.UI.HStack(8,
                    UI.UI.Button(SessionExpiry.ActionTitle, Routes.OpenLogin, kind: UI.UI.ButtonKind.Accent)
                        .Also(b => AutomationProperties.SetAutomationId(b, "settings.signInAgain")),
                    signOut)
                : signOut;
        }
        var row = UI.UI.SettingsRow("AO3 Login", trailing,
            username is null ? "Not signed in"
                : expired ? $"Session expired for {username}"
                : AppHost.Auth.IsSessionSaved ? $"Signed in as {username}"
                : $"Signed in as {username} for this session only", "person.crop.circle");
        var cloud = CloudSync.Shared is { IsSignedIn: true } c ? c.Email ?? "Signed in" : "Off";
        var cloudRow = SettingsKit.LinkRow("Fanficly Cloud", () => Navigator.Push(new CloudSettingsScreen()), "icloud",
            automationId: "settings.cloud", trailingText: cloud);
        _accountHost.Children.Add(UI.UI.Section("Account", [row, cloudRow],
            footer: username is null
                ? "Sign in to subscribe to works on AO3, see your AO3 bookmarks and subscriptions, and comment. Credentials go directly to AO3 — Fanficly never stores your password, only the resulting session cookie, encrypted for your Windows account."
                : expired
                ? "AO3 signed you out. Sign in again to use your AO3 bookmarks, subscriptions and comments, and to see restricted works in search."
                : !AppHost.Auth.IsSessionSaved
                ? AuthState.SessionOnlyMessage
                : "Signing out signs you out on AO3 and clears the session cookie from this PC. Your offline library stays on the device."));
    }

    private async Task SignOutAsync()
    {
        if (_signingOut) return;
        _signingOut = true;
        RefreshAccount();
        try
        {
            await AppHost.Auth.LogoutAsync(AppHost.Client);
            // The login-gated tabs follow AuthState themselves: each drops the old
            // account's list now and loads again only once it's on screen (#207).
            MainWindow.Current.Announce("Signed out of AO3");
        }
        catch (Exception e)
        {
            AppHost.Log($"Sign out failed: {e.Message}");
            await Dialogs.AlertAsync("Couldn't Sign Out", e.Message);
        }
        finally
        {
            _signingOut = false;
            RefreshAccount();
        }
    }

    // MARK: - Appearance

    private StackPanel AppearanceSection()
    {
        var combo = SettingsKit.Choice("App theme", AppearanceSettings.Options.Select(o => (o.Raw, o.Name)),
            AppearanceSettings.Current, raw => AppearanceSettings.Current = raw);
        AutomationProperties.SetAutomationId(combo, "settings.theme");
        _colorThemeRow = ColorThemeRow();
        return UI.UI.Section("Appearance",
        [
            UI.UI.SettingsRow("App theme", combo, "Light or dark, or follow your Windows setting", "circle.lefthalf.filled"),
            _colorThemeRow,
        ], footer: "Stories keep their own page theme, set in Theme & typography.");
    }

    /// <summary>Settings → Appearance → App color &amp; icon (#271), showing the current color.</summary>
    private Button ColorThemeRow()
    {
        var color = ColorThemeSettings.Color.Title();
        return SettingsKit.LinkRow("App color & icon", () => Navigator.Push(new ColorThemeScreen()), "paintpalette",
            automationId: "settings.colorTheme", trailingText: color).A11y($"App color & icon, {color}");
    }

    /// <summary>Shows the color picked meanwhile, in place, so Back can still
    /// return focus to the row.</summary>
    private void RefreshColorThemeRow()
    {
        if (_colorThemeRow is null) return;
        var color = ColorThemeSettings.Color.Title();
        if (Descendants(_colorThemeRow).OfType<TextBlock>().LastOrDefault() is not { } trailing || trailing.Text == color) return;
        trailing.Text = color;
        _colorThemeRow.A11y($"App color & icon, {color}");
    }

    /// <summary>The row's own elements, in order (panels and the button's content;
    /// not inside icons), so the last TextBlock is the trailing value.</summary>
    private static IEnumerable<UIElement> Descendants(UIElement root)
    {
        var children = root switch
        {
            Microsoft.UI.Xaml.Controls.ContentControl { Content: UIElement content } => [content],
            Panel panel => panel.Children,
            _ => (IEnumerable<UIElement>)[],
        };
        foreach (var child in children)
        {
            yield return child;
            foreach (var d in Descendants(child)) yield return d;
        }
    }

    // MARK: - Sync

    private StackPanel SyncSection()
    {
        _syncRow = SettingsKit.LinkRow("Sync across devices", () => Navigator.Push(new SyncSettingsScreen()),
            "arrow.triangle.2.circlepath", SyncSubtitle(), automationId: "settings.sync");
        return UI.UI.Section("Sync", [_syncRow]);
    }

    private static string SyncSubtitle()
    {
        if (!AppHost.Sync.IsSyncEnabled) return "Off — back up and share your library through OneDrive or iCloud Drive";
        var folder = AppHost.Sync.SyncFolder;
        return string.IsNullOrEmpty(folder) ? "On — choose a sync folder" : $"On · {folder}";
    }

    private void RefreshSyncRow()
    {
        if (_syncRow is null) return;
        var index = _syncRow.Parent is Panel p ? p.Children.IndexOf(_syncRow) : -1;
        if (index < 0) return;
        var parent = (Panel)_syncRow.Parent;
        _syncRow = SettingsKit.LinkRow("Sync across devices", () => Navigator.Push(new SyncSettingsScreen()),
            "arrow.triangle.2.circlepath", SyncSubtitle(), automationId: "settings.sync");
        parent.Children[index] = _syncRow;
    }

    // MARK: - Notifications

    private void RefreshNotifications()
    {
        _notificationsHost.Children.Clear();
        var enabled = Notifications.IsEnabled;
        var open = UI.UI.Button("Open Windows notification settings", () => _ = Notifications.OpenSystemSettingsAsync(),
            "arrow.up.right.square");
        AutomationProperties.SetAutomationId(open, "settings.notifications.open");
        var status = UI.UI.SettingsRow("Notifications", open,
            enabled ? "On — Fanficly can tell you about new chapters and new works."
                    : "Off — Windows won't show Fanficly's new-chapter and new-work alerts.",
            "bell");
        _notificationsHost.Children.Add(UI.UI.Section("Notifications", [status],
            footer: "Fanficly checks the works and authors you follow, and your AO3 subscriptions, in the background and posts a notification when something new appears. Click a notification to open what it's about."));
    }

    // MARK: - Input

    private StackPanel InputSection()
    {
        _controllerStatus = UI.UI.Secondary("", Theme.Style.Footnote);
        var header = UI.UI.Grid("Auto,*", columnSpacing: 12);
        header.Children.Add(UI.UI.Icon("gamecontroller", 16, Theme.Accent).Also(i => i.VerticalAlignment = VerticalAlignment.Center).Col(0));
        header.Children.Add(UI.UI.VStack(1, UI.UI.Text("Xbox controller"), _controllerStatus).Col(1));

        var map = UI.UI.Grid("Auto,*", columnSpacing: 16, rowSpacing: 6);
        var mapRows = ControllerMap;
        for (var i = 0; i < mapRows.Count; i++)
        {
            if (map.RowDefinitions.Count <= i) map.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            // At most 40 % of the row, so "D-pad / left stick" wraps at large
            // text sizes instead of leaving its action no room.
            map.Children.Add(UI.UI.Text(mapRows[i].Button, Theme.Style.Headline).MaxWidthOf(map, 0.4).Col(0).Row(i));
            map.Children.Add(UI.UI.Secondary(mapRows[i].Action, Theme.Style.Body).Col(1).Row(i));
        }

        _controllerExpander = new Expander
        {
            Header = header,
            Content = UI.UI.VStack(10,
                UI.UI.Secondary("Any Xbox or XInput controller works: plug it in or pair it over Bluetooth.", Theme.Style.Footnote),
                map),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetAutomationId(_controllerExpander, "settings.controller");
        RefreshController();

        return UI.UI.VStack(2,
            UI.UI.SectionHeader("Input"),
            UI.UI.VStack(6,
                _controllerExpander,
                UI.UI.Section(null,
                [
                    SettingsKit.LinkRow("Keyboard shortcuts", () => Navigator.Push(new ShortcutsScreen()), "keyboard",
                        "Tabs, zoom, full screen, back, and page turns in the reader", automationId: "settings.shortcuts"),
                ])));
    }

    /// <summary>What each controller button does (GamepadInput's mapping).</summary>
    internal static readonly IReadOnlyList<(string Button, string Action)> ControllerMap =
    [
        ("A", "Select the focused item"),
        ("B", "Go back, or close a dialog or menu"),
        ("D-pad / left stick", "Move between items; turn pages in the reader"),
        ("LB / RB", "Previous / next sidebar tab; in the reader, previous / next chapter"),
        ("LT / RT", "Previous / next page in the reader"),
        ("Right stick", "Scroll"),
        ("View", "Full screen"),
        ("Menu", "Show or hide the sidebar"),
    ];

    private void RefreshController()
    {
        if (_controllerStatus is null || _controllerExpander is null) return;
        var connected = GamepadInput.HasController;
        _controllerStatus.Text = connected ? "Connected" : "Not connected";
        AutomationProperties.SetName(_controllerExpander, connected ? "Xbox controller, connected" : "Xbox controller, not connected");
    }
}
