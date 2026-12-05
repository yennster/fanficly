using Fanficly.App.UI;
using Fanficly.App.Views.Shared;
using Fanficly.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace Fanficly.App.Views.Account;

/// <summary>Texts for the states of a <see cref="PagedWorksList"/>.</summary>
internal sealed record PagedWorksTexts(
    string Loading,
    string ErrorTitle,
    string EmptySymbol,
    string EmptyTitle,
    string EmptyMessage,
    string FilteredMessage);

/// <summary>
/// A live-fetched, paginated list of AO3 works with infinite scroll — the body
/// shared by AuthorWorksView and BookmarksView: a loading state, an error
/// state, "no works", "everything is filtered out" (hidden works and the
/// Mature/Explicit filter), and <see cref="WorkRow"/> rows that pull the next
/// page as the end comes into view.
/// </summary>
internal sealed class PagedWorksList
{
    private readonly Func<int, CancellationToken, Task<AO3SearchResults>> _fetch;
    private readonly Func<Blocklist>? _blocklist;
    private readonly PagedWorksTexts _texts;
    private readonly VirtualList<AO3WorkSummary> _list;
    private readonly Grid _host = new();
    private readonly List<AO3WorkSummary> _works = [];
    private CancellationTokenSource? _cts;
    private int _currentPage = 1;
    private int _totalPages = 1;
    private bool _isLoadingMore;
    private string? _errorMessage;
    private string? _loadMoreError;
    /// <summary>The last next-page run stopped on pages the content filter hid
    /// entirely, with more to load: the footer offers Load More (#155).</summary>
    private bool _stoppedOnHiddenPages;
    /// <summary>The last load failed because the AO3 session expired (#131).</summary>
    private bool _sessionExpired;
    private List<int> _shownIds = [];

    /// <param name="blocklist">The blocked tags and authors to leave out, read
    /// each time the list filters; null shows them (the user's own bookmarks).</param>
    /// <param name="buildRow">A row in place of <see cref="WorkRow"/> alone (Bookmarks
    /// adds the reader's note under it); the divider is added either way.</param>
    public PagedWorksList(Func<int, CancellationToken, Task<AO3SearchResults>> fetch, PagedWorksTexts texts, string automationId, string listName,
                          Func<Blocklist>? blocklist = null, Func<AO3WorkSummary, FrameworkElement>? buildRow = null)
    {
        _fetch = fetch;
        _blocklist = blocklist;
        _texts = texts;
        buildRow ??= work => WorkRow.Build(work);
        // A hairline between stories, as in Search and Browse results.
        _list = new VirtualList<AO3WorkSummary>((work, _) => UI.UI.VStack(0, buildRow(work), UI.UI.Divider(14)), maxWidth: 980)
        {
            LoadMore = LoadMoreAsync,
        };
        _list.Element.Id(automationId);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_list.Element, listName);
        // Back from signing in again: load what the expired session couldn't.
        _host.Loaded += (_, _) =>
        {
            if (_sessionExpired && AppHost.Auth.HasSession) _ = RefreshAsync();
        };
    }

    /// <summary>Fetches a page, failing when it came back rendered for a guest
    /// while signed in: that page leaves out restricted works.</summary>
    private async Task<AO3SearchResults> FetchAsync(int page, CancellationToken ct) =>
        SessionExpiry.Check(await _fetch(page, ct));

    private IReadOnlyList<AO3WorkSummary> Visible() => AccountKit.Visible(_works, _blocklist?.Invoke());

    private FrameworkElement? _header;
    private bool _headerInList;

    /// <summary>Content above the rows, scrolling with them (a series' header). It
    /// stays on screen above the "no works" and "filtered out" states too.</summary>
    public FrameworkElement? Header
    {
        set
        {
            Detach(_header);
            if (_headerInList) _list.Header = null;
            _headerInList = false;
            _header = value;
            Render(force: true);
        }
    }

    /// <summary>When page 1 has nothing to show (every work hidden, or entries with
    /// nothing to open), load the next pages until one does or none remain, so the
    /// list can't stop with more pages it never asks for (SeriesView's
    /// <c>loadPastHiddenPages</c>).</summary>
    public bool LoadsPastHiddenPages { get; init; }

    /// <summary>The element to put on screen.</summary>
    public FrameworkElement Element => _host;

    public bool IsLoading { get; private set; }

    /// <summary>Raised when <see cref="IsLoading"/> changes (the toolbar's refresh button).</summary>
    public event Action? LoadingChanged;

    /// <summary>The ids of every work fetched so far (seeds an author follow).</summary>
    public IReadOnlyList<int> WorkIds => _works.Select(w => w.Id).ToList();

    public bool HasWorks => _works.Count > 0;

    /// <summary>Loads page 1 unless works are already on screen (returning from a
    /// work must not refetch).</summary>
    public async Task LoadFirstAsync()
    {
        if (_works.Count > 0 || IsLoading) { Render(); return; }
        _cts?.Cancel();
        var cts = _cts = new CancellationTokenSource();
        SetLoading(true);
        _errorMessage = null;
        _loadMoreError = null;
        _stoppedOnHiddenPages = false;
        _sessionExpired = false;
        Render();
        try
        {
            var result = await FetchAsync(1, cts.Token);
            if (cts.IsCancellationRequested) return;
            _works.Clear();
            AppendUnique(result.Works);
            _currentPage = result.CurrentPage;
            _totalPages = result.TotalPages;
        }
        catch (OperationCanceledException) when (cts.IsCancellationRequested)
        {
            // A torn-down load is benign, not a failure: don't surface it.
            return;
        }
        catch (Exception e)
        {
            if (cts.IsCancellationRequested) return;
            _sessionExpired = SessionExpiry.Explains(e);
            _errorMessage = _sessionExpired ? SessionExpiry.MessageFor(e) : e.Message;
        }
        finally
        {
            if (_cts == cts) SetLoading(false);
        }
        Render(force: true);
        if (LoadsPastHiddenPages) await LoadPastHiddenPagesAsync(cts);
        // A first page the content filter hides entirely has no row to scroll
        // to, so fetch on by itself rather than look like the end (#155).
        else if (!cts.IsCancellationRequested && _errorMessage is null && _works.Count > 0
                 && _currentPage < _totalPages && Visible().Count == 0)
            await LoadMoreAsync();
    }

    private async Task LoadPastHiddenPagesAsync(CancellationTokenSource cts)
    {
        while (!cts.IsCancellationRequested && _errorMessage is null && _loadMoreError is null
               && _currentPage < _totalPages && Visible().Count == 0)
        {
            var page = _currentPage;
            await LoadMoreAsync();
            if (_currentPage <= page) break;
        }
    }

    /// <summary>Changes one fetched work in place (a bookmark's note saved), rebuilding
    /// only its row and keeping the scroll position. Returns true when its row was rebuilt.</summary>
    public bool UpdateWork(int workId, Func<AO3WorkSummary, AO3WorkSummary> change)
    {
        var index = _works.FindIndex(w => w.Id == workId);
        if (index < 0) return false;
        var updated = change(_works[index]);
        _works[index] = updated;
        var shown = _list.Items.FindIndex(w => w.Id == workId);
        if (shown < 0) return false;
        _list.Replace(shown, updated);
        return true;
    }

    /// <summary>The row showing a work, realizing it if it was scrolled away.</summary>
    public UIElement? RowFor(int workId) => _list.ElementAt(_list.Items.FindIndex(w => w.Id == workId));

    /// <summary>Drops everything and loads page 1 again (the toolbar's Refresh).</summary>
    public Task RefreshAsync()
    {
        Clear();
        return LoadFirstAsync();
    }

    /// <summary>Forgets the works (sign-out, a different account).</summary>
    public void Clear()
    {
        _cts?.Cancel();
        _cts = null;
        SetLoading(false);
        _works.Clear();
        _currentPage = 1;
        _totalPages = 1;
        _errorMessage = null;
        _loadMoreError = null;
        _stoppedOnHiddenPages = false;
        _sessionExpired = false;
        _shownIds = [];
        _list.Reset([]);
    }

    public void Cancel()
    {
        _cts?.Cancel();
    }

    private void SetLoading(bool value)
    {
        if (IsLoading == value) return;
        IsLoading = value;
        LoadingChanged?.Invoke();
    }

    private void AppendUnique(IEnumerable<AO3WorkSummary> works)
    {
        var existing = _works.Select(w => w.Id).ToHashSet();
        foreach (var w in works)
            if (existing.Add(w.Id)) _works.Add(w);
    }

    /// <summary>Re-applies the content filter (it can change in Settings while
    /// this screen is underneath) and picks the state to show.</summary>
    public void Render(bool force = false)
    {
        FrameworkElement content;
        if (IsLoading && _works.Count == 0)
        {
            content = UI.UI.Loading(_texts.Loading);
        }
        else if (_errorMessage is not null && _works.Count == 0 && _sessionExpired && !AppHost.Auth.HasSession)
        {
            content = SessionExpiry.EmptyState(_errorMessage);
        }
        else if (_errorMessage is not null && _works.Count == 0)
        {
            content = UI.UI.EmptyState("exclamationmark.triangle", _texts.ErrorTitle, _errorMessage,
                                       "Retry", () => _ = LoadFirstAsync());
        }
        else if (_isLoadingMore && Visible().Count == 0)
        {
            // Loading on past a page with nothing to show.
            content = WithHeader(UI.UI.Loading(_texts.Loading));
        }
        else if (_works.Count == 0 && _loadMoreError is not null && _currentPage < _totalPages)
        {
            content = WithHeader(UI.UI.EmptyState("exclamationmark.triangle", _texts.ErrorTitle, _loadMoreError,
                                                  "Retry", () => _ = RetryHiddenPagesAsync()));
        }
        else if (_works.Count == 0)
        {
            content = WithHeader(UI.UI.EmptyState(_texts.EmptySymbol, _texts.EmptyTitle, _texts.EmptyMessage));
        }
        else
        {
            var visible = Visible();
            if (visible.Count == 0)
            {
                // Rows are what ask for the next page, so offer it here.
                content = _loadMoreError is not null && _currentPage < _totalPages
                    ? WithHeader(UI.UI.EmptyState("exclamationmark.triangle", _texts.ErrorTitle, _loadMoreError,
                                                  "Retry", () => _ = RetryHiddenPagesAsync()))
                    : _currentPage < _totalPages && !_isLoadingMore
                        ? WithHeader(UI.UI.EmptyState("eye.slash", "Nothing to show", _texts.FilteredMessage,
                                                      "Load more results", () => _ = LoadMoreAsync()))
                        : WithHeader(UI.UI.EmptyState("eye.slash", "Nothing to show", _texts.FilteredMessage));
                _shownIds = [];
            }
            else
            {
                var ids = visible.Select(w => w.Id).ToList();
                if (force || !ids.SequenceEqual(_shownIds))
                {
                    // Appending keeps the scroll position; anything else resets.
                    if (_shownIds.Count > 0 && ids.Count >= _shownIds.Count && ids.Take(_shownIds.Count).SequenceEqual(_shownIds))
                        _list.Append(visible.Skip(_shownIds.Count));
                    else
                        _list.Reset(visible);
                    _shownIds = ids;
                }
                _list.HasMore = _currentPage < _totalPages;
                UpdateFooter();
                if (_header is not null && !_headerInList)
                {
                    Detach(_header);
                    _list.Header = _header;
                    _headerInList = true;
                }
                content = _list.Element;
            }
        }
        if (_host.Children.Count != 1 || _host.Children[0] != content)
        {
            _host.Children.Clear();
            _host.Children.Add(content);
        }
    }

    /// <summary>An empty or error state under the header, scrolling together
    /// (the header leaves the list while the list isn't shown).</summary>
    private FrameworkElement WithHeader(FrameworkElement state)
    {
        if (_header is null) return state;
        if (_headerInList) { _list.Header = null; _headerInList = false; }
        Detach(_header);
        var panel = new StackPanel { Padding = new Thickness(16, 4, 16, 24), MaxWidth = 980, Children = { _header, state } };
        return new ScrollViewer { Content = panel };
    }

    private static void Detach(FrameworkElement? element)
    {
        if (element?.Parent is Panel parent) parent.Children.Remove(element);
    }

    private async Task RetryHiddenPagesAsync()
    {
        var cts = _cts ??= new CancellationTokenSource();
        _loadMoreError = null;
        await LoadMoreAsync();
        if (LoadsPastHiddenPages) await LoadPastHiddenPagesAsync(cts);
    }

    private void UpdateFooter()
    {
        if (_isLoadingMore)
            _list.Footer = new ProgressRing { IsActive = true, Width = 24, Height = 24, Margin = new Thickness(0, 8, 0, 8) }
                .Also(r => Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(r, "Loading more"));
        else if (_loadMoreError is not null && _sessionExpired && !AppHost.Auth.HasSession)
            _list.Footer = UI.UI.VStack(6,
                    UI.UI.Secondary(_loadMoreError, Theme.Style.Footnote).Also(t => t.TextAlignment = TextAlignment.Center),
                    UI.UI.Button(SessionExpiry.ActionTitle, Routes.OpenLogin, kind: UI.UI.ButtonKind.Accent).Also(b => b.HorizontalAlignment = HorizontalAlignment.Center))
                .Also(s => { s.HorizontalAlignment = HorizontalAlignment.Center; s.Margin = new Thickness(0, 8, 0, 8); });
        else if (_loadMoreError is not null)
            _list.Footer = UI.UI.VStack(6,
                    UI.UI.Secondary(_loadMoreError, Theme.Style.Footnote).Also(t => t.TextAlignment = TextAlignment.Center),
                    UI.UI.Button("Retry", () => _ = LoadMoreAsync()).Also(b => b.HorizontalAlignment = HorizontalAlignment.Center))
                .Also(s => { s.HorizontalAlignment = HorizontalAlignment.Center; s.Margin = new Thickness(0, 8, 0, 8); });
        else if (_stoppedOnHiddenPages && _currentPage < _totalPages)
            // Nothing new scrolled into view, so the next run waits for a press (#155).
            _list.Footer = UI.UI.VStack(6,
                    UI.UI.Secondary("The last few pages are hidden by your content settings.", Theme.Style.Footnote).Also(t => t.TextAlignment = TextAlignment.Center),
                    UI.UI.Button("Load More", () => _ = LoadMoreAsync()).Also(b => b.HorizontalAlignment = HorizontalAlignment.Center))
                .Also(s => { s.HorizontalAlignment = HorizontalAlignment.Center; s.Margin = new Thickness(0, 8, 0, 8); });
        else
            _list.Footer = null;
    }

    /// <summary>Infinite scroll: the next page, appended without duplicates. A
    /// page whose works are all filtered out loads the one after (up to three),
    /// so the list can't stall with nothing new to scroll to.</summary>
    private async Task LoadMoreAsync()
    {
        if (_isLoadingMore || IsLoading || _currentPage >= _totalPages) return;
        var cts = _cts ??= new CancellationTokenSource();
        _isLoadingMore = true;
        _loadMoreError = null;
        _stoppedOnHiddenPages = false;
        _sessionExpired = false;
        UpdateFooter();
        Render();
        try
        {
            var ended = false;
            for (var attempt = 0; attempt < 3 && _currentPage < _totalPages; attempt++)
            {
                var before = Visible().Count;
                var result = await FetchAsync(_currentPage + 1, cts.Token);
                if (cts.IsCancellationRequested) return;
                AppendUnique(result.Works);
                _currentPage = result.CurrentPage;
                _totalPages = result.TotalPages;
                if (Visible().Count > before) { ended = true; break; }
            }
            _stoppedOnHiddenPages = !ended && _currentPage < _totalPages;
        }
        catch (Exception) when (cts.IsCancellationRequested)
        {
            return;
        }
        catch (Exception e)
        {
            _sessionExpired = SessionExpiry.Explains(e);
            _loadMoreError = _sessionExpired ? SessionExpiry.MessageFor(e) : $"Couldn't load more: {e.Message}";
        }
        finally
        {
            _isLoadingMore = false;
        }
        Render();
        UpdateFooter();
    }
}
