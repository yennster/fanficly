using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.App.Views;
using Fanficly.Core;
using Microsoft.Windows.AppLifecycle;
using Microsoft.Windows.AppNotifications;
using Windows.ApplicationModel.Activation;
using Windows.ApplicationModel.DataTransfer;
using Windows.ApplicationModel.DataTransfer.ShareTarget;

namespace Fanficly.App;

/// <summary>Where links, notification taps, widget taps and shares land.</summary>
public static partial class AppHost
{
    static partial void OpenUriCore(Uri uri)
    {
        var window = MainWindow.Current;
        if (window is null) return;
        switch (DeepLink.Parse(uri))
        {
            case DeepLink.Resume r:
                // A tab is always on screen on Windows, so the route opens on top
                // of it (RootView's "tab already on screen" case).
                window.Navigator.ReplacePath(Routes.Resume?.Invoke(r.Route) ?? new PlaceholderScreen("Work"));
                break;
            case DeepLink.Import i:
                // Any web page or app can open these links, so the reader says
                // yes first. Shares, drops and pastes import at once (ImportOrWarn).
                _ = ImportAfterYesAsync(i.WorkId);
                break;
            case DeepLink.LibraryFolder f:
                window.Select(SidebarItem.Library);
                Routes.LibraryFolder?.Invoke(f.FolderName);
                break;
            case DeepLink.Search s:
                KeyValueStores.Default.SetString(DeepLink.PendingSearchQueryKey, s.Query);
                window.Select(SidebarItem.Search);
                Routes.RequestSearch(s.Query);
                break;
            default:
                // A shared web link or fanficly://import that isn't an AO3 work
                // (a series, an author, a tag, another site) says so (#176).
                if (DeepLink.IsLinkToImport(uri))
                    ImportOrWarn(null, "Share or drop the page of a story on archiveofourown.org/works/…");
                else
                    Log($"Unhandled link: {uri}");
                break;
        }
    }

    private static void Import(int workId)
    {
        if (Routes.Import is { } import) import(workId);
        else Routes.OpenWork(workId);
    }

    private static async Task ImportAfterYesAsync(int workId)
    {
        if (await Dialogs.ConfirmAsync("Add this work to your Library?", $"archiveofourown.org/works/{workId}", "Add")) Import(workId);
    }

    static partial void HandleShare(ShareOperation operation) => _ = HandleShareAsync(operation);

    /// <summary>The AO3 work a shared, dropped or pasted link points at, if any.</summary>
    public static async Task<int?> WorkIdFromDataAsync(DataPackageView data)
    {
        string? text = null;
        if (data.Contains(StandardDataFormats.WebLink)) text = (await data.GetWebLinkAsync()).ToString();
        else if (data.Contains(StandardDataFormats.Uri)) text = (await data.GetUriAsync()).ToString();
        else if (data.Contains(StandardDataFormats.Text)) text = await data.GetTextAsync();
        return text is null ? null : DeepLink.WorkIdFromText(text.Trim());
    }

    /// <summary>Imports the work (the overlay, as for a shared link), or says why not.</summary>
    public static void ImportOrWarn(int? workId, string hint)
    {
        if (workId is { } id) Views.Account.ContentSafetyViews.RunAfterAgeGate(() => Import(id));
        else MainWindow.Current?.ShowMessage("That isn't an AO3 work link", hint, Microsoft.UI.Xaml.Controls.InfoBarSeverity.Warning);
    }

    /// <summary>An AO3 link dropped on the window or pasted with Ctrl+V outside
    /// a text box imports that work, as on the Mac (RootView's onDrop and
    /// paste command). Dropped EPUB files, or folders of them (#418), are
    /// imported into the Library.</summary>
    public static void InstallDropAndPaste(MainWindow window)
    {
        var root = window.RootElement;
        root.AllowDrop = true;
        root.DragOver += (_, e) =>
        {
            // Nothing is imported past the 17+ gate (#203).
            if (Views.Account.ContentSafetyViews.AgeGateActive) return;
            // A browser's link drag also carries a .url file, so links come first.
            if (!IsLinkDrag(e.DataView) && e.DataView.Contains(StandardDataFormats.StorageItems))
            {
                e.AcceptedOperation = DataPackageOperation.Copy;
                e.DragUIOverride.Caption = "Import EPUBs into the Library";
                return;
            }
            if (e.DataView.Contains(StandardDataFormats.WebLink) || e.DataView.Contains(StandardDataFormats.Uri)
                || e.DataView.Contains(StandardDataFormats.Text))
            {
                e.AcceptedOperation = DataPackageOperation.Link;
                e.DragUIOverride.Caption = "Import into Fanficly";
            }
        };
        root.Drop += async (_, e) =>
        {
            if (Views.Account.ContentSafetyViews.AgeGateActive) return;
            var deferral = e.GetDeferral();
            if (!IsLinkDrag(e.DataView) && e.DataView.Contains(StandardDataFormats.StorageItems))
            {
                IReadOnlyList<Windows.Storage.IStorageItem> items;
                try { items = await e.DataView.GetStorageItemsAsync(); }
                catch (Exception ex)
                {
                    Log($"Drop failed: {ex.Message}");
                    deferral.Complete();
                    return;
                }
                deferral.Complete();
                MainWindow.Current?.Select(SidebarItem.Library);
                _ = Views.Library.EpubImporter.ImportAsync(items);
                return;
            }
            try { ImportOrWarn(await WorkIdFromDataAsync(e.DataView), "Drop a link to archiveofourown.org/works/…"); }
            catch (Exception ex) { Log($"Drop failed: {ex.Message}"); }
            finally { deferral.Complete(); }
        };
    }

    /// <summary>A dragged link (a browser adds a .url shortcut file to it, which
    /// isn't an EPUB to import).</summary>
    private static bool IsLinkDrag(DataPackageView data) =>
        data.Contains(StandardDataFormats.WebLink) || data.Contains(StandardDataFormats.Uri);

    /// <summary>Ctrl+V with no text box focused: imports a copied AO3 work link.
    /// Anything else on the clipboard is left alone, so a stray paste says nothing.</summary>
    public static bool PasteImport()
    {
        if (Views.Account.ContentSafetyViews.AgeGateActive) return false;
        try
        {
            var data = Clipboard.GetContent();
            if (!data.Contains(StandardDataFormats.Text) && !data.Contains(StandardDataFormats.WebLink)
                && !data.Contains(StandardDataFormats.Uri)) return false;
            _ = PasteImportAsync(data);
            return true;
        }
        catch { return false; }
    }

    private static async Task PasteImportAsync(DataPackageView data)
    {
        try
        {
            if (await WorkIdFromDataAsync(data) is { } id)
                MainWindow.Current?.DispatcherQueue.TryEnqueue(() => ImportOrWarn(id, ""));
        }
        catch (Exception e) { Log($"Paste failed: {e.Message}"); }
    }

    /// <summary>Share → Fanficly from a browser: import the AO3 work it points at.</summary>
    private static async Task HandleShareAsync(ShareOperation operation)
    {
        try
        {
            operation.ReportStarted();
            var id = await WorkIdFromDataAsync(operation.Data);
            operation.ReportCompleted();
            MainWindow.Current?.DispatcherQueue.TryEnqueue(() => ImportOrWarn(id, "Share a page from archiveofourown.org/works/…"));
        }
        catch (Exception e)
        {
            Log($"Share failed: {e.Message}");
            try { operation.ReportError(e.Message); } catch { }
        }
    }

    static partial void HandleOtherActivation(AppActivationArguments args, bool isLaunch)
    {
        if (args.Kind == ExtendedActivationKind.AppNotification && args.Data is AppNotificationActivatedEventArgs n)
            Platform.Notifications.Handle(n.Argument);
    }

    /// <summary>Opens a tapped notification's route on top of the current tab.</summary>
    internal static void OpenNotificationRoute(NotificationRoute route) =>
        Views.Account.ContentSafetyViews.RunAfterAgeGate(() => OpenNotificationRouteNow(route));

    private static void OpenNotificationRouteNow(NotificationRoute route)
    {
        var window = MainWindow.Current;
        if (window is null) return;
        Screen? screen = route switch
        {
            NotificationRoute.NewChapters c => Routes.WorkDetail?.Invoke(c.WorkId, null),
            NotificationRoute.NewWork w => Routes.WorkDetail?.Invoke(w.WorkId, null),
            NotificationRoute.NewWorks a => Routes.AuthorWorks?.Invoke(a.Author),
            NotificationRoute.SearchMatch m => Routes.WorkDetail?.Invoke(m.WorkId, null),
            NotificationRoute.SavedSearchMatches s => Routes.FilteredWorks?.Invoke(SavedSearchAlerts.Filters(s.Prompt), s.Name),
            _ => null,
        };
        // Work routes always open the live page: a downloaded copy doesn't
        // have the new chapter (reading position is keyed by work id, so it
        // still resumes).
        if (screen is not null) window.Navigator.ReplacePath(screen);
        // The alert has been seen: take it off the saved search's "New" count.
        if (route is NotificationRoute.SearchMatch match) SavedSearchAlerts.MarkWorkSeen(match.WorkId, AppHost.Library);
        if (route is NotificationRoute.SavedSearchMatches matches) SavedSearchAlerts.MarkSeen(matches.Name, AppHost.Library);
    }

    static partial void OnWindowCreatedServices(MainWindow window)
    {
        NotificationRouter.Shared.RouteArrived += _ =>
            window.DispatcherQueue.TryEnqueue(() =>
            {
                if (NotificationRouter.Shared.TakePendingRoute() is { } r) OpenNotificationRoute(r);
            });
        // A tap that cold-launched the app arrived before the window existed.
        window.DispatcherQueue.TryEnqueue(() =>
        {
            if (NotificationRouter.Shared.TakePendingRoute() is { } r) OpenNotificationRoute(r);
        });
        Platform.GamepadInput.Install(window);
        WidgetCenter.ReloadRequested += Platform.Widgets.FanficlyWidgetProvider.UpdateAll;
        _ = Platform.JumpListService.RefreshAsync();
    }
}
