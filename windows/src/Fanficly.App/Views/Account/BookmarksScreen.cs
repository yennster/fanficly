using System.ComponentModel;
using Fanficly.App.Shell;
using Fanficly.App.UI;
using Fanficly.App.Views.Shared;
using Fanficly.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Account;

/// <summary>
/// The Bookmarks tab (BookmarksView): the signed-in account's AO3 bookmarks,
/// private ones included, fetched live with infinite scroll. Login-gated,
/// since private bookmarks need the session cookie. Rows are the search
/// result row, with its inline save-to-Library button, and under it the
/// reader's own note and a Private label (BookmarkNoteView). The row's context
/// menu has Add Note / Edit Note, which opens <see cref="BookmarkScreen"/>; a save
/// updates the row in place.
/// </summary>
public sealed class BookmarksScreen : Screen
{
    private readonly Grid _host = new();
    private PagedWorksList? _works;
    private string? _shownUser;
    private AppBarButton? _refresh;
    private bool _isVisible;
    private int? _returnFocusWorkId;

    public BookmarksScreen()
    {
        Title = "Bookmarks";
    }

    protected override FrameworkElement Build()
    {
        AppHost.Auth.PropertyChanged += OnAuthChanged;
        BookmarkScreen.Saved += OnBookmarkSaved;
        Render();
        return _host;
    }

    public override void OnAppearing()
    {
        _isVisible = true;
        if (IsBuilt) Render();
    }

    public override void OnDisappearing() => _isVisible = false;

    public override void OnRemoved()
    {
        AppHost.Auth.PropertyChanged -= OnAuthChanged;
        BookmarkScreen.Saved -= OnBookmarkSaved;
        _works?.Cancel();
    }

    /// <summary>A bookmark saved here or from a work's page: show its note now.</summary>
    private void OnBookmarkSaved(int workId, string notes, bool isPrivate) =>
        AccountKit.OnUIThread(() =>
        {
            if (_works?.UpdateWork(workId, w => w with { BookmarkNotes = notes, IsPrivateBookmark = isPrivate }) == true)
                _returnFocusWorkId = workId;
        });

    /// <summary>The row whose note was just saved is rebuilt, so the remembered focus
    /// is gone: put it back on the new row (as the Library does).</summary>
    protected override bool RestoreFocus()
    {
        var id = _returnFocusWorkId;
        _returnFocusWorkId = null;
        return id is { } workId && _works?.RowFor(workId) is { } row
               && FirstFocusable(row)?.Focus(FocusState.Programmatic) == true;
    }

    private void OnAuthChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName != nameof(AuthState.Username)) return;
        AccountKit.OnUIThread(() =>
        {
            // Signing out (or into another account) must not leave the old
            // account's private bookmarks on screen, even underneath.
            if (_shownUser == AppHost.Auth.Username) return;
            // Off screen, only drop the old list: the new account's loads when
            // the tab shows, so a sign-in doesn't fetch every account tab's
            // first page behind the throttle (#207).
            if (_isVisible) Render();
            else ForgetList();
        });
    }

    /// <summary>Drops the shown account's list without loading another;
    /// <see cref="Render"/> starts the current account's when the tab shows.</summary>
    private void ForgetList()
    {
        _works?.Clear();
        _works = null;
        _shownUser = null;
        _host.Children.Clear();
        InvalidateChrome();
    }

    public override IEnumerable<ICommandBarElement> PrimaryCommands()
    {
        _refresh = null;
        if (AppHost.Auth.Username is null || _works is null) yield break;
        _refresh = UI.UI.ToolbarButton("arrow.clockwise", "Refresh bookmarks", () => _ = _works.RefreshAsync()).Id("bookmarks.refresh")
            .Shortcut(Windows.System.VirtualKey.F5, Windows.System.VirtualKeyModifiers.None);
        _refresh.IsEnabled = !_works.IsLoading;
        yield return _refresh;
    }

    private void Render()
    {
        var username = AppHost.Auth.Username;
        if (username != _shownUser)
        {
            _works?.Clear();
            _works = username is null ? null : CreateList(username);
            _shownUser = username;
            InvalidateChrome();
        }

        if (_works is null)
        {
            Show(UI.UI.EmptyState("bookmark.circle", "Log in to AO3",
                    "Your AO3 bookmarks show here once you log in, including private ones.",
                    "Log In to AO3", Routes.OpenLogin)
                .Id("bookmarks.login"));
            return;
        }
        Show(_works.Element);
        if (!_works.HasWorks) _ = _works.LoadFirstAsync();
        else _works.Render(); // content settings may have changed meanwhile
    }

    private PagedWorksList CreateList(string username)
    {
        var list = new PagedWorksList(
            (page, ct) => AppHost.Client.FetchBookmarksAsync(username, page, ct),
            new PagedWorksTexts(
                Loading: "Loading bookmarks…",
                ErrorTitle: "Couldn't load bookmarks",
                EmptySymbol: "bookmark",
                EmptyTitle: "No bookmarks yet",
                EmptyMessage: "Works you bookmark on AO3 will appear here.",
                FilteredMessage: "Every bookmark is hidden or filtered out by your content settings."),
            automationId: "bookmarks.list",
            listName: "Bookmarks",
            buildRow: BuildRow);
        list.LoadingChanged += () =>
        {
            if (_refresh is not null && _works == list) _refresh.IsEnabled = !list.IsLoading;
        };
        return list;
    }

    /// <summary>Add Note when the bookmark has none, else Edit Note.</summary>
    internal static string NoteActionTitle(AO3WorkSummary work) =>
        work.BookmarkNotes.Length == 0 ? "Add Note" : "Edit Note";

    /// <summary>The result row, the reader's note under it, and Add/Edit Note in
    /// the context menu of both (Shift+F10 or the menu key from the keyboard).</summary>
    private static FrameworkElement BuildRow(AO3WorkSummary work)
    {
        var row = WorkRow.Build(work);
        var action = NoteActionTitle(work);
        // Narrator reads the note after the row's name (WorkRow keeps setting the
        // name itself), then where to change it.
        var help = $"{action} from the context menu.";
        AutomationProperties.SetHelpText(row, NoteSpoken(work) is { } spoken ? $"{spoken}. {help}" : help);
        // On the whole row, so the note box offers it too (the menu bubbles up).
        var stack = UI.UI.VStack(0, row, NoteView(work)?.OnTapped(() => Routes.OpenWork(work.Id, work)));
        stack.ContextFlyout = UI.UI.Menu(UI.UI.MenuItem(action, () => Routes.OpenBookmark(work.Id, work.Title), "note.text"));
        return stack;
    }

    /// <summary>The reader's note and a Private label (BookmarkNoteView), or null for
    /// a public bookmark without notes.</summary>
    private static FrameworkElement? NoteView(AO3WorkSummary work)
    {
        if (work.BookmarkNotes.Length == 0 && !work.IsPrivateBookmark) return null;
        var stack = UI.UI.VStack(4);
        if (work.IsPrivateBookmark)
            stack.Children.Add(UI.UI.HStack(4,
                UI.UI.Icon("lock", 11, Theme.TextSecondary).Also(i => i.VerticalAlignment = VerticalAlignment.Center),
                UI.UI.Caption("Private bookmark")));
        if (work.BookmarkNotes.Length > 0)
        {
            // A grid, not an HStack, so the note wraps to the row's width.
            var noteRow = UI.UI.Grid("Auto,*", columnSpacing: 6);
            noteRow.Children.Add(UI.UI.Icon("note.text", 12, Theme.TextSecondary)
                .Also(i => i.VerticalAlignment = VerticalAlignment.Top).Col(0));
            noteRow.Children.Add(UI.UI.Text(work.BookmarkNotes, Theme.Style.Callout, maxLines: UI.UI.LineLimit(6)).Col(1));
            stack.Children.Add(noteRow);
        }
        return new Border
        {
            Child = stack,
            Background = Theme.SubtleFill,
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(10, 8, 10, 8),
            Margin = new Thickness(14, 0, 8, 10),
        }.A11yHidden();
    }

    private static string? NoteSpoken(AO3WorkSummary work)
    {
        var parts = new List<string>();
        if (work.IsPrivateBookmark) parts.Add("Private bookmark");
        if (work.BookmarkNotes.Length > 0) parts.Add($"Your note: {work.BookmarkNotes}");
        return parts.Count == 0 ? null : string.Join(". ", parts);
    }

    private void Show(FrameworkElement content)
    {
        if (_host.Children.Count == 1 && _host.Children[0] == content) return;
        _host.Children.Clear();
        _host.Children.Add(content);
    }
}
