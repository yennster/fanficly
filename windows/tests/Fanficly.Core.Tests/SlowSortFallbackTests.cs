using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>A first page sorted by kudos that AO3 is too slow to answer loads
/// again by date updated (#247), as in Swift's <c>SlowSortFallbackTests</c>.</summary>
public class SlowSortFallbackTests
{
    private static AO3SearchFilters KudosFandom() => new()
    {
        FandomNames = ["Harry Potter - J. K. Rowling"],
        SortColumn = SortColumn.KudosCount,
        SortDirection = SortDirection.Desc,
    };

    public static TheoryData<Exception> SlowAnswers() =>
    [
        AO3Exception.Http(503),
        AO3Exception.Http(525),
        AO3Exception.Network("The request timed out."),
        new TimeoutException(),
    ];

    [Theory]
    [MemberData(nameof(SlowAnswers))]
    public void SlowKudosSearchFallsBackToDateUpdatedKeepingTheTag(Exception error)
    {
        var original = KudosFandom();
        var fallback = SlowSortFallback.Filters(original, error);
        Assert.NotNull(fallback);
        Assert.Equal(SortColumn.RevisedAt, fallback.SortColumn);
        Assert.Equal(SortDirection.Desc, fallback.SortDirection);
        Assert.Equal(["Harry Potter - J. K. Rowling"], fallback.FandomNames);
        Assert.Equal(SortColumn.KudosCount, original.SortColumn);
    }

    public static TheoryData<Exception> OtherFailures() =>
    [
        AO3Exception.RateLimited(),
        AO3Exception.Unauthorized(),
        AO3Exception.Forbidden(),
        AO3Exception.BlockedByProtection(),
        AO3Exception.Http(404),
        AO3Exception.ParseFailed("x"),
    ];

    [Theory]
    [MemberData(nameof(OtherFailures))]
    public void FailuresAnotherRequestCantFixKeepTheError(Exception error) =>
        Assert.Null(SlowSortFallback.Filters(KudosFandom(), error));

    [Fact]
    public void OtherSortsKeepTheError()
    {
        var filters = KudosFandom();
        filters.SortColumn = SortColumn.RevisedAt;
        Assert.Null(SlowSortFallback.Filters(filters, AO3Exception.Http(503)));
        filters.SortColumn = SortColumn.BestMatch;
        Assert.Null(SlowSortFallback.Filters(filters, AO3Exception.Http(503)));
    }
}
