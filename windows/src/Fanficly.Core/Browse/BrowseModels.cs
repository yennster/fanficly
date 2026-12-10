using System.Globalization;

namespace Fanficly.Core;

/// <summary>The view logic of the Browse screens (BrowseView.swift), kept pure
/// so it's testable without the UI: what a filtered-works screen starts from,
/// its active-filter chips, and the category fandom list's source, search
/// and header.</summary>
public static class BrowseModels
{
    // MARK: - FandomWorksView inits

    /// <summary>A fandom picked from a category list: newest updates first
    /// (<c>FandomWorksView(fandom:)</c>).</summary>
    public static AO3SearchFilters FiltersForFandom(BrowseFandom fandom) => new()
    {
        FandomNames = [fandom.CanonicalName],
        SortColumn = SortColumn.RevisedAt,
        SortDirection = SortDirection.Desc,
    };

    /// <summary>A fandom-agnostic saved filter from the Browse landing page
    /// (<c>FandomWorksView(savedFilter:)</c>); unreadable JSON runs as no filters.</summary>
    public static AO3SearchFilters FiltersForSavedFilter(SavedFilter saved) =>
        new AO3SearchFilters().ApplyingSaved(AO3SearchFilters.FromSavedJson(saved.FiltersJson) ?? new AO3SearchFilters());

    // MARK: - Active filters

    /// <summary>The sort, as the first chip over the results (it opens the filter panel).</summary>
    public static string SortLabel(AO3SearchFilters filters) =>
        $"{filters.SortColumn.DisplayName()} {(filters.SortDirection == SortDirection.Asc ? "↑" : "↓")}";

    /// <summary>The removable chips after the sort: every active filter, built and
    /// worded like Search's so a saved filter's fields all show (#157). The
    /// screen's <paramref name="subject"/> (the fandom, ship or character it is
    /// about) is its title, so it has no chip.</summary>
    public static IReadOnlyList<ActiveChip> FilterChips(AO3SearchFilters filters, string? subject = null) =>
        Core.FilterChips.For(filters, subject);

    /// <summary>How many filters are set (the toolbar button's badge).</summary>
    public static int ActiveFilterCount(AO3SearchFilters f, string? subject = null) => FilterChips(f, subject).Count;

    // MARK: - Filter sheet text fields

    /// <summary>Comma-separated tags → trimmed, non-empty tags.</summary>
    public static List<string> SplitTags(string text) =>
        text.Split(',').Select(t => t.Trim()).Where(t => t.Length > 0).ToList();

    /// <summary>"from-to" / "&gt;from" / "&lt;to" / "" from the sheet's two fields.</summary>
    public static string BuildWordCount(string from, string to)
    {
        from = from.Trim();
        to = to.Trim();
        return (from.Length > 0, to.Length > 0) switch
        {
            (true, true) => $"{from}-{to}",
            (true, false) => $">{from}",
            (false, true) => $"<{to}",
            _ => "",
        };
    }

    /// <summary>An existing word count back into the sheet's From / To fields.</summary>
    public static (string From, string To) ParseWordCount(string wordCount)
    {
        if (wordCount.Contains('-'))
        {
            var parts = wordCount.Split('-', StringSplitOptions.RemoveEmptyEntries);
            return (parts.Length > 0 ? parts[0] : "", parts.Length > 1 ? parts[1] : "");
        }
        if (wordCount.StartsWith('>')) return (wordCount[1..], "");
        if (wordCount.StartsWith('<')) return ("", wordCount[1..]);
        return ("", "");
    }

    /// <summary>The sheet's Language picker: AO3 language id → name ("" = Any).</summary>
    public static IReadOnlyList<(string Id, string Name)> Languages { get; } =
    [
        ("", "Any"), ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
        ("zh", "Chinese"), ("ru", "Russian"), ("pt", "Portuguese"), ("it", "Italian"),
        ("ja", "Japanese"), ("ko", "Korean"),
    ];

    // MARK: - CategoryFandomsView

    /// <summary>The source list: live data once loaded, otherwise the curated seed
    /// — but only as a fallback after the live fetch fails, never during loading
    /// (which would flash the short list then swap).</summary>
    public static IReadOnlyList<BrowseFandom> FandomSource(IReadOnlyList<BrowseFandom> live, bool failed, FandomCategory category)
    {
        if (live.Count > 0) return live;
        if (failed) return category.Fandoms;
        return [];
    }

    /// <summary>The fandoms whose display name contains the query (case-insensitive,
    /// culture-aware, like <c>localizedCaseInsensitiveContains</c>).</summary>
    public static IReadOnlyList<BrowseFandom> FilterFandoms(IReadOnlyList<BrowseFandom> source, string query)
    {
        var trimmed = query.Trim();
        if (trimmed.Length == 0) return source;
        var compare = CultureInfo.CurrentCulture.CompareInfo;
        return source.Where(f => compare.IndexOf(f.DisplayName, trimmed, CompareOptions.IgnoreCase) >= 0).ToList();
    }

    /// <summary>"12 of 3,402 fandoms" over a live list, "12 popular fandoms" over the seed.</summary>
    public static string FandomHeader(int displayed, int liveCount) =>
        liveCount > 0 ? $"{displayed} of {liveCount} fandoms" : $"{displayed} popular fandoms";

    /// <summary>The note shown over the curated seed when the live list failed.</summary>
    public static string FandomLoadError(Exception error) =>
        error is AO3Exception { Kind: AO3ErrorKind.Http, Status: 404 }
            ? "AO3 didn't recognise that category. Showing popular fandoms only."
            : $"Couldn't load full list ({error.Message}). Showing popular fandoms only.";
}

/// <summary>
/// AO3 can't always sort a very large tag by kudos in time: it answers with its
/// 503 "Page Responding Too Slowly" page (or the request times out), while the
/// same works sorted by date updated, as Browse lists them, load. So a first page
/// sorted by kudos that fails like that loads again by date updated, and the
/// screen says so (Swift's <c>SlowSortFallback</c>, #247).
/// </summary>
public static class SlowSortFallback
{
    public const string Notice = "AO3 was too slow to sort these by kudos, so they're sorted by date updated.";

    /// <summary>The filters to try instead, or null when the failure or the sort
    /// isn't one a date sort would get past.</summary>
    public static AO3SearchFilters? Filters(AO3SearchFilters filters, Exception error)
    {
        if (filters.SortColumn != SortColumn.KudosCount || !IsSlowAnswer(error)) return null;
        var fallback = filters.Clone();
        fallback.SortColumn = SortColumn.RevisedAt;
        fallback.SortDirection = SortDirection.Desc;
        return fallback;
    }

    /// <summary>AO3 or Cloudflare gave up on the request (a 5xx), or it timed out.
    /// Not a rate limit, a sign-in or a block: another request can't help.</summary>
    public static bool IsSlowAnswer(Exception error) => error switch
    {
        AO3Exception { Kind: AO3ErrorKind.Http, Status: >= 500 and <= 599 } => true,
        AO3Exception { Kind: AO3ErrorKind.Network } => true,
        TimeoutException => true,
        _ => false,
    };
}
