using Fanficly.App.Platform;
using Fanficly.App.Platform.Widgets;
using Fanficly.App.Services;
using Fanficly.App.Shell;
using Fanficly.Core;

namespace Fanficly.App;

/// <summary>The app's shared services (FanficlyApp's environment objects).</summary>
public static partial class AppHost
{
    /// <summary>The one seam to AO3 (the demo client offline in demo mode).</summary>
    public static IAO3Client Client { get; private set; } = null!;

    /// <summary>The library database (SwiftData's ModelContainer).</summary>
    public static LibraryStore Library { get; private set; } = null!;

    /// <summary>The AO3 sign-in state.</summary>
    public static AuthState Auth { get; private set; } = null!;

    public static LibrarySyncManager Sync { get; private set; } = null!;

    /// <summary>"settings.syncFolder": the folder backups and synced settings live in.</summary>
    public const string SyncFolderKey = "settings.syncFolder";

    public static string AppVersion { get; } =
        typeof(AppHost).Assembly.GetName().Version is { } v ? $"{v.Major}.{v.Minor}.{v.Build}" : "1.0.0";

    static partial void InitializeServices()
    {
        WorkPersistence.LibraryFolder = AppPaths.Downloads;
        NotificationsAuthorization.IsSuppressed = IsDemoMode;
        ReviewPrompter.Shared.IsSuppressed = IsDemoMode;
        ReaderProfile.CurrentDevice = ReaderDevice.Windows;

        if (IsDemoMode)
        {
            AppGroupStore.Shared = new InMemoryKeyValueStore();
            CredentialStore.Shared = new InMemoryCookieVault();
            DemoCatalog.LongChapters = IsDemoLongChapters;
            Client = new DemoAO3Client();
            Library = LibraryStore.OpenInMemory();
            DemoSeed.Seed(Library, DemoCatalog.Works);
            Auth = new AuthState(CredentialStore.Shared) { Username = "demo_reader" };
        }
        else
        {
            var shared = new JsonFileKeyValueStore(WidgetStorage.SharedStorePath);
            LogSettingsProblem(shared, WidgetStorage.SharedStorePath);
            WidgetStorage.MirrorStreak(KeyValueStores.Default, shared);
            AppGroupStore.Shared = shared;
            CredentialStore.Shared = new ProtectedCookieVault(Path.Combine(AppPaths.LocalData, "Credentials"));
            Client = new AO3Client(AppPaths.Downloads, CredentialStore.Shared, AppVersion) { Log = Log };
            Library = OpenLibrary();
            Auth = new AuthState(CredentialStore.Shared)
            {
                // The next account mustn't see this one's subscriptions (#159); the
                // backup refreshes the widgets' copy of them too.
                ForgetAccount = () =>
                {
                    AccountData.Forget(Library);
                    LibrarySyncManager.QueueBackupShared(Library);
                },
            };
            // Launch runs on the UI thread; the vault reports from request threads.
            if (CredentialStore.Shared is KeyedCookieVault vault && Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread() is { } uiQueue)
                vault.SessionSaveChanged += () => uiQueue.TryEnqueue(() => OnSessionSaveChanged(vault));
        }

        // This runs on the UI thread (OnLaunched): backups, restores and the
        // subscription poller read and change the library there, where the
        // screens use it (#139).
        RecordsThread.Main = SynchronizationContext.Current is { } ui ? new RecordsThread(ui) : null;
        Sync = new LibrarySyncManager(KeyValueStores.Default)
        {
            SyncFolder = KeyValueStores.Default.GetString(SyncFolderKey),
            MergeReaderProfiles = (local, incoming) => ReaderProfile.MergedProfiles(local, incoming),
            PublishReaderProfiles = ReaderProfileSyncStore.PublishLocalProfiles,
            RecordsContext = SynchronizationContext.Current,
            CurrentAccount = () => CredentialStore.Shared.StoredUsername(),
        };
        // Without the real library, a backup or restore would stamp the sync
        // folder as applied while this PC's library never saw it.
        LibrarySyncManager.Shared = IsDemoMode || LibraryOpenFailed is not null ? null : Sync;
        if (KeyValueStores.Synced is SyncFolderKeyValueStore synced && Sync.IsSyncEnabled)
            synced.Folder = Sync.SyncFolder;
        CloudSync.Shared = IsDemoMode || LibraryOpenFailed is not null ? null : MakeCloudSync();

        InstallLibraryHooks();
        SubscriptionPoller.RoutePayloads = new RoutePayloads();
        ReviewPrompter.Shared.Requester = new StoreReviewRequester();

        if (!IsDemoMode)
        {
            // Works hidden before the last-read entry honoured hiding (#209).
            WidgetProgressStore.MatchHidden(HiddenWorkStore.Ids(Library));
            WidgetProgressStore.InstallCloudSyncObserver();
            ReaderProfileSyncStore.InstallCloudSyncObserver();
            StreakStore.InstallCloudSyncObserver();
            Notifications.Register();
            // The subscription poll: in-app while the window is open, and a
            // Windows background task (registered once) while it's closed.
            InAppPolling.Start();
            _ = BackgroundTaskRegistrar.EnsureRegisteredAsync();
        }
    }

    /// <summary>Fanficly Cloud (Settings → Fanficly Cloud): off until the reader
    /// signs in. Its Cloud+ pass unlocks Cloud+ here, checked offline.</summary>
    private static CloudSync MakeCloudSync()
    {
        var ui = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread();
        return new CloudSync(Library, new CloudHttp(AppVersion),
            new ProtectedCloudTokens(Path.Combine(AppPaths.LocalData, "Credentials")),
            Path.Combine(AppPaths.LocalData, "FanficlyCloud", "sync-state.json"), KeyValueStores.Default)
        {
            Records = RecordsThread.Main,
            Log = Log,
            PassReceived = token => ui?.TryEnqueue(() => ApplyCloudPass(token)),
        };
    }

    /// <summary>Cloud+ follows the latest pass: unlocked while it's signed,
    /// current and carries Cloud+.</summary>
    private static void ApplyCloudPass(string? token) =>
        CloudPlusStore.Update(CloudPass.Verify(token)?.Unlocks(DateTimeOffset.UtcNow) ?? false);

    private static LibraryStore OpenLibrary()
    {
        // Waits for a background refresh that has the library open to save and
        // let go, so this load includes what it wrote.
        LibraryLock.AcquireForApp();
        for (var attempt = 1; ; attempt++)
        {
            try
            {
                return LibraryStore.Open(AppPaths.Database);
            }
            catch (Microsoft.Data.Sqlite.SqliteException e) when (e.SqliteErrorCode is 11 or 26)
            {
                // SQLITE_CORRUPT or SQLITE_NOTADB: a damaged database must not stop
                // the app, so keep it aside and start fresh.
                Log($"Library is damaged, starting a new one: {e}");
                if (!MoveLibraryAside())
                {
                    // Never delete a library that couldn't be moved: run without it.
                    LibraryOpenFailed = e.Message;
                    return LibraryStore.OpenInMemory();
                }
                LibraryMovedAside = true;
                try
                {
                    return LibraryStore.Open(AppPaths.Database);
                }
                catch (Exception again)
                {
                    Log($"New library failed to open, running without it: {again}");
                    LibraryOpenFailed = again.Message;
                    return LibraryStore.OpenInMemory();
                }
            }
            catch (Exception e) when (attempt < 3)
            {
                // Busy or locked (another copy of the app, a backup tool): wait.
                Log($"Library open failed, retrying: {e.Message}");
                Thread.Sleep(1000);
            }
            catch (Exception e)
            {
                // Never set a library aside over a lock: read nothing and save
                // nothing this run, and say so once the window is up.
                Log($"Library open failed, running without it: {e}");
                LibraryOpenFailed = e.Message;
                return LibraryStore.OpenInMemory();
            }
        }
    }

    /// <summary>Why the library couldn't be opened this run, if it couldn't.</summary>
    private static string? LibraryOpenFailed;

    /// <summary>The library was damaged and set aside this run; a new one took its place.</summary>
    private static bool LibraryMovedAside;

    /// <summary>Renames the database and its -wal and -shm files to
    /// "&lt;name&gt;.damaged-&lt;time&gt;". False, with nothing changed, when the
    /// database itself couldn't be moved. Then forgets what Fanficly Cloud last
    /// agreed with (kept, the next sync would send every work of the old library
    /// as deleted) and when the backup was last restored, so both fill the new
    /// library again.</summary>
    private static bool MoveLibraryAside()
    {
        var stamp = DateTime.Now.ToString("yyyyMMddHHmmss");
        var aside = AppPaths.Database + $".damaged-{stamp}";
        try { File.Move(AppPaths.Database, aside); }
        catch (Exception e)
        {
            Log($"Couldn't set the library aside: {e.Message}");
            return false;
        }
        foreach (var suffix in new[] { "-wal", "-shm" })
        {
            if (!File.Exists(AppPaths.Database + suffix)) continue;
            try { File.Move(AppPaths.Database + suffix, aside + suffix); }
            catch (Exception e) { Log($"Couldn't set {suffix} aside: {e.Message}"); }
        }
        try { File.Delete(Path.Combine(AppPaths.LocalData, "FanficlyCloud", "sync-state.json")); } catch { }
        KeyValueStores.Default.Remove(LibrarySyncManager.LastRestoredStampKey);
        return true;
    }

    private static void InstallLibraryHooks()
    {
        LibraryHooks.Log = Log;
        LibraryHooks.SaveFailed = ReportSaveFailure;
        LibraryHooks.RecordReadingEvent = () => StreakStore.RecordReadingEvent();
        LibraryHooks.SaveWidgetProgress = u =>
        {
            WidgetProgressStore.Save(u.Id, u.Title, u.Author, u.Progress, u.Chapter, u.Paragraph, u.UpdatedAt, u.SyncImmediately);
            MainWindow.Current?.DispatcherQueue.TryEnqueue(() => JumpListService.RefreshSoon(now: u.SyncImmediately));
        };
        LibraryHooks.ClearWidgetProgress = workId =>
        {
            if (WidgetProgressStore.Clear(workId))
                MainWindow.Current?.DispatcherQueue.TryEnqueue(() => JumpListService.RefreshSoon(now: true));
        };
        LibraryHooks.SetWidgetProgressHidden = (workId, hidden) =>
        {
            if (WidgetProgressStore.SetHidden(workId, hidden))
                MainWindow.Current?.DispatcherQueue.TryEnqueue(() => JumpListService.RefreshSoon(now: true));
        };
        LibraryHooks.UpdateWidgetData = store => WidgetDataStore.UpdateAll(WidgetSources(store));
        if (!IsDemoMode)
            Library.Changed += _ =>
            {
                LibrarySyncManager.QueueBackupShared(Library);
                CloudSync.Shared?.Queue();
            };
    }

    /// <summary>The sign-in couldn't be written, or a retry finally wrote it
    /// (#210): AuthState follows on the UI thread, and the first failure says so.</summary>
    private static void OnSessionSaveChanged(KeyedCookieVault vault)
    {
        var saved = !vault.IsSessionUnsaved;
        if (Auth.IsSessionSaved == saved) return;
        Auth.IsSessionSaved = saved;
        // Not gated on IsLoggedIn: at a fresh sign-in the first cookie save
        // fails before AuthState has stored the name.
        if (!saved)
            MainWindow.Current?.ShowMessage("Couldn't save your AO3 sign-in", AuthState.SessionOnlyMessage,
                Microsoft.UI.Xaml.Controls.InfoBarSeverity.Warning);
    }

    private static long _lastSaveFailureShown;

    /// <summary>Says so when a library change didn't reach the disk, at most
    /// once a minute (every later save retries the same change).</summary>
    private static void ReportSaveFailure(string error)
    {
        var now = Environment.TickCount64;
        var last = Interlocked.Read(ref _lastSaveFailureShown);
        if (last != 0 && now - last < 60_000) return;
        if (Interlocked.CompareExchange(ref _lastSaveFailureShown, now, last) != last) return;
        MainWindow.Current?.DispatcherQueue.TryEnqueue(() => MainWindow.Current?.ShowMessage(
            "Couldn't save your library",
            $"Your latest change may be lost when Fanficly closes. {error}",
            Microsoft.UI.Xaml.Controls.InfoBarSeverity.Error));
    }

    /// <summary>The rows the widgets show, read from the library.</summary>
    public static WidgetDataSources WidgetSources(LibraryStore store) => new(
        store.All<SavedSearch>().Select(s => new WidgetSavedSearchSource(s.Name, s.Prompt, s.SavedAt)).ToList(),
        store.All<SavedFilter>().Select(f => new WidgetSavedFilterSource(f.Name, f.FiltersJson, f.SavedAt)).ToList(),
        store.Folders().Select(f => new WidgetFolderSource(f.Name, f.Works.Count, f.CreatedAt)).ToList(),
        store.Works.Select(w => new WidgetWorkSource
        {
            Ao3Id = w.Ao3Id, Title = w.Title, AuthorName = w.AuthorName, Summary = w.Summary,
            Fandoms = w.Fandoms, Relationships = w.Relationships, Characters = w.Characters,
            ChapterCount = w.ChapterCount, IsFollowed = w.IsFollowed, IsStarred = w.IsStarred, IsPinned = w.IsPinned,
            SavedAt = w.SavedAt, UpdatedAt = w.UpdatedAt,
        }).ToList(),
        store.Subscriptions().Select(s => new WidgetSubscriptionSource(s.Key, s.Kind, s.DisplayName, s.AuthorName, s.LastSeenChapterCount, s.LastCheckedAt, s.UpdatedAt)).ToList());

    /// <summary>Says so when settings.json was damaged or couldn't be read at
    /// launch, so a run on fallback settings is never silent.</summary>
    private static void ReportSettingsProblem()
    {
        if (KeyValueStores.Default is not JsonFileKeyValueStore s) return;
        var fallback = s.LoadedFromBackup ? "its last good copy of your settings" : "default settings";
        var (title, message) = s.Problem switch
        {
            SettingsFileProblem.Damaged when s.DamagedCopyPath is { } aside => ("Your settings file was damaged",
                $"Fanficly is using {fallback} and kept the damaged file as {Path.GetFileName(aside)}."),
            SettingsFileProblem.Damaged => ("Your settings file was damaged",
                $"Fanficly couldn't move settings.json aside, so it's using {fallback} this time and left the file alone."),
            // Already read and saved by now: nothing to warn about.
            SettingsFileProblem.Unreadable when !s.IsWaitingForFile => (null, null),
            SettingsFileProblem.Unreadable => ("Couldn't read your settings",
                $"Another program was using settings.json, so Fanficly is using {fallback} for now. Your file was left alone, and your changes are added to it once it can be read."),
            _ => (null, null),
        };
        if (title is null) return;
        MainWindow.Current?.ShowMessage(title, message, Microsoft.UI.Xaml.Controls.InfoBarSeverity.Warning);
    }

    /// <summary>The launch task (FanficlyApp's .task): restore from the sync
    /// folder when it changed elsewhere, then backfill stats.</summary>
    public static async Task RunLaunchTasksAsync()
    {
        if (IsDemoMode) return;
        ReportSettingsProblem();
        if (LibraryOpenFailed is { } why)
        {
            MainWindow.Current?.ShowMessage("Couldn't open your library",
                $"Fanficly can't save anything this time. Close other copies of Fanficly and restart it. {why}",
                Microsoft.UI.Xaml.Controls.InfoBarSeverity.Error);
            return;
        }
        if (LibraryMovedAside)
            MainWindow.Current?.ShowMessage("Your library couldn't be opened",
                "Fanficly started a new, empty library and kept the old file aside.",
                Microsoft.UI.Xaml.Controls.InfoBarSeverity.Warning);
        // Older builds stored the email address a reader signed in with; swap
        // it for the AO3 login name (#144) as soon as possible, alongside the
        // restore rather than ahead of it. Costs a request only when an email
        // is stored.
        var repair = RepairStoredLoginAsync();
        if (CloudSync.Shared is { } cloud)
        {
            // An expired pass locks Cloud+ again until a sync brings a new one.
            if (cloud.IsSignedIn) ApplyCloudPass(cloud.PassToken);
            if (MainWindow.Current is { } window)
                window.Activated += (_, e) =>
                {
                    if (e.WindowActivationState != Microsoft.UI.Xaml.WindowActivationState.Deactivated) cloud.BecameActive();
                };
        }
        try
        {
            if (Sync.IsSyncEnabled && Sync.IsBackupAvailable && Sync.CloudBackupHasUnappliedChanges)
            {
                if (await Sync.RestoreAsync(Library))
                    RestoreDownloadCenter.Shared.ProposeRedownload(Library);
            }
            ReadingStatsBackfill.RunIfNeeded(Library);
            LibraryHooks.UpdateWidgetData?.Invoke(Library);
            // After the sync-folder restore, so Cloud sees what it brought in.
            CloudSync.Shared?.BecameActive();
        }
        catch (Exception e)
        {
            Log($"Launch tasks failed: {e}");
        }
        await repair;
    }

    private static async Task RepairStoredLoginAsync()
    {
        try
        {
            await Auth.RepairStoredLoginAsync(Client);
        }
        catch (Exception e)
        {
            Log($"Couldn't repair the stored AO3 login: {e.Message}");
        }
    }

    /// <summary>Saves everything on the way out (scene phase → background).</summary>
    public static void OnClosing()
    {
        try
        {
            Library.TrySave();
            if (!IsDemoMode && LibraryOpenFailed is null && Sync.IsSyncEnabled) Sync.Backup(Library);
            WidgetProgressStore.FlushPendingCloudWrite();
            StreakStore.FlushPendingCloudWrite();
            if (AppGroupStore.Shared is JsonFileKeyValueStore g) g.Flush();
        }
        catch (Exception e)
        {
            Log($"Saving on exit failed: {e}");
        }
    }

    /// <summary>Notification payloads in <see cref="NotificationRoute"/>'s format.</summary>
    internal sealed class RoutePayloads : INotificationRoutePayloads
    {
        public IReadOnlyDictionary<string, string> NewChapters(int workId) => new NotificationRoute.NewChapters(workId).ToArguments();
        public IReadOnlyDictionary<string, string> NewWork(int workId) => new NotificationRoute.NewWork(workId).ToArguments();
        public IReadOnlyDictionary<string, string> NewWorks(string authorUsername, string authorName) =>
            new NotificationRoute.NewWorks(new AuthorRef(authorUsername, authorName)).ToArguments();
        public IReadOnlyDictionary<string, string> SearchMatch(int workId) => new NotificationRoute.SearchMatch(workId).ToArguments();
        public IReadOnlyDictionary<string, string> SavedSearch(string name, string prompt) =>
            new NotificationRoute.SavedSearchMatches(name, prompt).ToArguments();
    }

    /// <summary>The poller's notifications as Windows toasts.</summary>
    public sealed class ToastNotifier : ILocalNotifier
    {
        public Task PostAsync(LocalNotification n)
        {
            Notifications.Show(n.Title, n.Body, NotificationRoute.FromArguments(n.Payload), tag: n.Identifier.Length <= 64 ? n.Identifier : null);
            return Task.CompletedTask;
        }
    }
}
