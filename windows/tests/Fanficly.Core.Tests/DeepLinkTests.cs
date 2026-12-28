using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>Windows-only: the fanficly:// links RootView handles, parsed by the
/// shared pure parser the app's protocol activation and widget provider use.</summary>
public class DeepLinkTests
{
    private static DeepLink? Parse(string url) => DeepLink.Parse(url);

    [Fact]
    public void OnlyTheBareWorkLinksAskFirst()
    {
        Assert.True(DeepLink.AsksFirst(new Uri("fanficly://works/12")));
        Assert.True(DeepLink.AsksFirst(new Uri("FANFICLY://Work/12")));
        Assert.False(DeepLink.AsksFirst(new Uri("fanficly://import?url=https%3A%2F%2Farchiveofourown.org%2Fworks%2F12")));
        Assert.False(DeepLink.AsksFirst(new Uri("https://archiveofourown.org/works/12")));
        Assert.False(DeepLink.AsksFirst(new Uri("fanficly://resume/12")));
    }

    [Fact]
    public void Resume_ParsesWorkAndAnchor()
    {
        Assert.Equal(new DeepLink.Resume(new ResumeWorkRoute(123, new ReadingAnchor(4, 17))),
                     Parse("fanficly://resume/123?chapter=4&paragraph=17"));
        // A missing paragraph is 0; no chapter means no anchor.
        Assert.Equal(new DeepLink.Resume(new ResumeWorkRoute(123, new ReadingAnchor(4, 0))), Parse("fanficly://resume/123?chapter=4"));
        Assert.Equal(new DeepLink.Resume(new ResumeWorkRoute(123, null)), Parse("fanficly://resume/123"));
        Assert.Equal(new DeepLink.Resume(new ResumeWorkRoute(123, null)), Parse("fanficly://resume/123?paragraph=9"));
    }

    [Fact]
    public void Resume_ClampsTheAnchor()
    {
        var route = DeepLink.ParseResumeRoute(new Uri("fanficly://resume/5?chapter=0&paragraph=-3"));
        Assert.Equal(new ResumeWorkRoute(5, new ReadingAnchor(1, 0)), route);
    }

    [Fact]
    public void Resume_NeedsANumericId()
    {
        Assert.Null(DeepLink.ParseResumeRoute(new Uri("fanficly://resume/abc")));
        Assert.Null(DeepLink.ParseResumeRoute(new Uri("fanficly://resume")));
        Assert.Null(DeepLink.ParseResumeRoute(new Uri("https://resume/123")));
        // A non-numeric chapter is ignored rather than failing the route.
        Assert.Equal(new ResumeWorkRoute(9, null), DeepLink.ParseResumeRoute(new Uri("fanficly://resume/9?chapter=x")));
    }

    [Fact]
    public void Import_FromTheShareTargetsEmbeddedURL()
    {
        var encoded = "fanficly://import?url=" + Uri.EscapeDataString("https://archiveofourown.org/works/48213/chapters/99");
        Assert.Equal(new DeepLink.Import(48213), Parse(encoded));
        Assert.Equal(new DeepLink.Import(48213), Parse("fanficly://import?url=https://archiveofourown.org/works/48213"));
        Assert.Null(Parse("fanficly://import?url=https://example.com/nothing"));
    }

    [Fact]
    public void Import_FromWorkPathsAndAO3Links()
    {
        Assert.Equal(new DeepLink.Import(77), Parse("fanficly://works/77"));
        Assert.Equal(new DeepLink.Import(77), Parse("fanficly://work/77"));
        Assert.Equal(new DeepLink.Import(31), Parse("https://archiveofourown.org/Works/31?view_adult=true"));
        Assert.Equal(new DeepLink.Import(123), Parse("https://archiveofourown.org/works/123/chapters/456?view_adult=true#workskin"));
        Assert.Equal(new DeepLink.Import(9), Parse("https://www.archiveofourown.org/collections/fest/works/9"));
        Assert.Equal(new DeepLink.Import(7), Parse("http://ao3.org/works/7"));
    }

    [Fact]
    public void Import_OnlyAO3WorkLinks()
    {
        // #176: a series, author or tag page, another site, or a look-alike
        // host is not a work.
        Assert.Null(Parse("https://archiveofourown.org/series/1"));
        Assert.Null(Parse("https://archiveofourown.org/users/someone/works"));
        Assert.Null(Parse("https://archiveofourown.org/tags/Fluff/works"));
        Assert.Null(Parse("https://archiveofourown.org/works/search?work_search%5Bquery%5D=x"));
        Assert.Null(Parse("https://archiveofourown.org/chapters/456"));
        Assert.Null(Parse("https://example.com/works/123"));
        Assert.Null(Parse("https://archiveofourown.org.example.com/works/1"));
        Assert.Null(Parse("fanficly://anything/77"));
        // The app's own widget links never import, whatever their query says.
        Assert.Equal(new DeepLink.Search("works/5"), Parse("fanficly://search?query=works/5"));
        Assert.Equal(new DeepLink.LibraryFolder("works/5"), Parse("fanficly://library?folder=works/5"));
    }

    [Fact]
    public void OnlySharedLinksWarnWhenTheyArentAWork()
    {
        Assert.True(DeepLink.IsLinkToImport(new Uri("https://example.com/")));
        Assert.True(DeepLink.IsLinkToImport(new Uri("fanficly://import?url=https%3A%2F%2Fexample.com")));
        Assert.False(DeepLink.IsLinkToImport(new Uri("fanficly://search?query=x")));
        Assert.False(DeepLink.IsLinkToImport(new Uri("fanficly://settings")));
    }

    [Fact]
    public void LibraryFolderAndSearch()
    {
        Assert.Equal(new DeepLink.LibraryFolder("Comfort Reads"), Parse("fanficly://library?folder=Comfort%20Reads"));
        Assert.Equal(new DeepLink.Search("tag:\"Slow Burn\" complete"), Parse(DeepLink.SearchUri("tag:\"Slow Burn\" complete").AbsoluteUri));
        Assert.Equal(new DeepLink.Search("a+b & c"), Parse(DeepLink.SearchUri("a+b & c").AbsoluteUri));
        Assert.Null(Parse("fanficly://search"));
        Assert.Null(Parse("fanficly://library?other=1"));
        Assert.Null(Parse("fanficly://settings"));
        Assert.Null(Parse("not a url"));
    }

    [Fact]
    public void BuiltLinksRoundTrip()
    {
        Assert.Equal("fanficly://resume/42?chapter=3&paragraph=8", DeepLink.ResumeUri(42, 3, 8).OriginalString);
        Assert.Equal("fanficly://resume/42", DeepLink.ResumeUri(42).OriginalString);
        Assert.Equal(new DeepLink.Resume(new ResumeWorkRoute(42, new ReadingAnchor(3, 8))), DeepLink.Parse(DeepLink.ResumeUri(42, 3, 8)));
        Assert.Equal(new DeepLink.LibraryFolder("Fluff & Stuff"), DeepLink.Parse(DeepLink.LibraryFolderUri("Fluff & Stuff")));
        Assert.Equal(new DeepLink.Import(5), DeepLink.Parse(DeepLink.ImportUri("https://archiveofourown.org/works/5")));
    }

    [Fact]
    public void WorkIdFromDroppedOrPastedText()
    {
        Assert.Equal(12, DeepLink.WorkIdFromText("  https://archiveofourown.org/works/12/chapters/3 \n"));
        Assert.Equal(12, DeepLink.WorkIdFromText("archiveofourown.org/works/12"));
        Assert.Equal(12, DeepLink.WorkIdFromText("fanficly://works/12"));
        Assert.Null(DeepLink.WorkIdFromText("example.com/works/12"));
        // A link among other words, and "://" later in a scheme-less link's query.
        Assert.Equal(123, DeepLink.WorkIdFromText("My fic: https://archiveofourown.org/works/123 enjoy!"));
        Assert.Equal(77, DeepLink.WorkIdFromText("(archiveofourown.org/works/77)."));
        Assert.Equal(5, DeepLink.WorkIdFromText("archiveofourown.org/works/5?return_to=https://x"));
        Assert.Null(DeepLink.WorkIdFromText("see https://example.com/works/1"));
        Assert.Null(DeepLink.WorkIdFromText("works/12"));
        Assert.Null(DeepLink.WorkIdFromText("hello"));
        Assert.Null(DeepLink.WorkIdFromText("   "));
    }

    [Fact]
    public void SavedFilterRoundTripsThroughTheWidgetRoute()
    {
        var filters = new AO3SearchFilters
        {
            Query = "complete idiots",   // a filter phrase stays a keyword
            FandomNames = ["Harry Potter - J. K. Rowling"],   // saved filters drop the fandom
            RelationshipNames = ["Hermione Granger & Harry Potter"],
            FreeformNames = ["Slow Burn"],
            Ratings = [Rating.Explicit],
            Complete = TriState.Yes,
            WordCount = "1000-5000",
            SortColumn = SortColumn.KudosCount,
            SortDirection = SortDirection.Asc,
        };
        var link = Assert.IsType<DeepLink.Search>(Parse(DeepLink.SearchUri(filters.SavedJson()).AbsoluteUri));
        var expected = filters.Clone();
        expected.FandomNames = [];
        Assert.Equal(expected, DeepLink.SavedFilter(link.Query));
    }

    [Fact]
    public void PromptsAndMalformedJsonAreNotSavedFilters()
    {
        Assert.Null(DeepLink.SavedFilter("tag:\"Slow Burn\" complete"));
        Assert.Null(DeepLink.SavedFilter("{not json"));
        Assert.Null(DeepLink.SavedFilter("{\"relationshipNames\":[\"Draco"));
    }
}
