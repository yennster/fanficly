using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>EPUB import (Swift: <c>EPUBImportTests</c>, same two books): an
/// AO3 download (calibre-style EPUB 2, deflated, an NCX whose chapters share a
/// file) and a plain EPUB 3 book (stored, a nav document, a cover page).</summary>
[Collection(GlobalStoreCollection.Name)] // WorkPersistence.LibraryFolder is app-wide
public sealed class EpubImportTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), $"fanficly_epub_{Guid.NewGuid()}");

    public void Dispose()
    {
        try { Directory.Delete(_dir, recursive: true); } catch (IOException) { }
    }

    [Fact]
    public void Ao3BookKeepsItsWorkIdTagsAndChapters()
    {
        var payload = EpubImport.Parse(Convert.FromBase64String(Ao3Epub));
        var s = payload.Summary;
        Assert.Equal(12345, s.Id);
        Assert.Equal("The Long Way Home", s.Title);
        Assert.Equal("Quill Writer", s.Author);
        Assert.Equal("quill", s.AuthorUsername);
        Assert.Equal("General Audiences", s.Rating);
        Assert.Equal(["No Archive Warnings Apply"], s.Warnings);
        Assert.Equal(["Original Work", "Some Fandom"], s.Fandoms);
        Assert.Equal(["A/B"], s.Relationships);
        Assert.Equal(["A", "B"], s.Characters);
        Assert.Equal(["Fluff", "Road Trips"], s.Freeforms);
        Assert.Equal("English", s.Language);
        Assert.Equal(1234, s.WordCount);
        Assert.Equal(3, s.TotalChapters);
        Assert.False(s.IsComplete);
        Assert.Equal(new DateTimeOffset(2024, 3, 4, 0, 0, 0, TimeSpan.Zero), s.UpdatedAt);
        Assert.Contains("Two friends drive home.", s.Summary);

        // The preface is the Library entry, not a chapter; the afterword's end
        // notes close the last chapter.
        Assert.Equal(2, payload.Chapters.Count);
        Assert.Equal(2, s.ChapterCount);
        var one = payload.Chapters[0];
        Assert.Equal((1, "Chapter 1: Hello", 678), (one.Index, one.Title, one.AoId));
        Assert.Contains("It was a dark and stormy night.", one.BodyHtml);
        // The work's beginning notes open the first chapter.
        Assert.StartsWith("<p><b>Notes:</b></p><blockquote><p>Thanks to my beta.</p></blockquote>", one.BodyHtml);
        Assert.Contains("They left at dawn.", one.BodyHtml);
        Assert.DoesNotContain("<img", one.BodyHtml);
        Assert.DoesNotContain("car broke down", one.BodyHtml);
        var two = payload.Chapters[1];
        Assert.Equal((2, "Chapter 2"), (two.Index, two.Title));
        // The self-closed anchor didn't swallow the rest of the sentence into a link.
        Assert.Contains("somewhere in Ohio.</p>", two.BodyHtml);
        Assert.DoesNotContain(">Chapter 2</h2>", two.BodyHtml);
        Assert.Contains("End notes: thanks for reading!", two.BodyHtml);
    }

    /// <summary>A small EPUB of <paramref name="files"/> chapter files, its spine
    /// listing each of them <paramref name="listed"/> times.</summary>
    private static byte[] ChaptersEpub(int chapterBytes, int files, int listed = 1)
    {
        using var ms = new MemoryStream();
        using (var zip = new System.IO.Compression.ZipArchive(ms, System.IO.Compression.ZipArchiveMode.Create, leaveOpen: true))
        {
            void Add(string name, string text)
            {
                using var w = new StreamWriter(zip.CreateEntry(name).Open());
                w.Write(text);
            }
            Add("META-INF/container.xml", "<?xml version=\"1.0\"?><container xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\" version=\"1.0\"><rootfiles><rootfile full-path=\"content.opf\" media-type=\"application/oebps-package+xml\"/></rootfiles></container>");
            var items = string.Concat(Enumerable.Range(0, files).Select(i => $"<item id=\"c{i}\" href=\"c{i}.xhtml\" media-type=\"application/xhtml+xml\"/>"));
            var spine = string.Concat(Enumerable.Repeat(string.Concat(Enumerable.Range(0, files).Select(i => $"<itemref idref=\"c{i}\"/>")), listed));
            Add("content.opf", $"<?xml version=\"1.0\"?><package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\"><metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\"><dc:title>Big</dc:title></metadata><manifest>{items}</manifest><spine>{spine}</spine></package>");
            for (var i = 0; i < files; i++) Add($"c{i}.xhtml", "<html><body><p>" + new string('a', chapterBytes) + "</p></body></html>");
        }
        return ms.ToArray();
    }

    [Fact]
    public void ABookThatUnpacksTooLargeIsRefused()
    {
        Assert.Throws<EpubImportException>(() => EpubImport.Parse(ChaptersEpub(1_000, 20), maxBookBytes: 10_000));
        Assert.Equal(3, EpubImport.Parse(ChaptersEpub(1_000, 3), maxBookBytes: 10_000).Chapters.Count);
        Assert.Throws<EpubImportException>(() => EpubImport.Parse(ChaptersEpub((int)EpubImport.MaxEntryBytes + 1, 1)));
    }

    [Fact]
    public void ASpineThatRepeatsAFileReadsItOnce()
    {
        Assert.Single(EpubImport.Parse(ChaptersEpub(1_000, 1, listed: 50), maxBookBytes: 10_000).Chapters);
    }

    [Fact]
    public void PlainBookGetsAStableLocalIdAndOneChapterPerTocEntry()
    {
        var payload = EpubImport.Parse(Convert.FromBase64String(PlainEpub));
        var s = payload.Summary;
        Assert.True(s.Id < 0);
        Assert.True(EpubImport.IsLocalWork(s.Id));
        // The same id the Apple app gives it, so a library shared through one
        // sync folder keeps one entry per book.
        Assert.Equal(-1596378688, s.Id);
        Assert.Equal("A Plain Book", s.Title);
        Assert.Equal("Jane Doe", s.Author);
        Assert.Equal("fr", s.Language);
        Assert.Equal(["Essays"], s.Freeforms);
        Assert.Equal("<p>A short book.</p><p>In two parts.</p>", s.Summary);
        Assert.True(s.IsComplete);

        // The cover page comes before the first contents entry, so it's left out.
        Assert.Equal(["Part One", "Part Two"], payload.Chapters.Select(c => c.Title));
        Assert.Contains("First words here.", payload.Chapters[0].BodyHtml);
        Assert.DoesNotContain("x()", payload.Chapters[0].BodyHtml);
        Assert.Contains("Second &amp; last.", payload.Chapters[1].BodyHtml);
        Assert.All(payload.Chapters, c => Assert.Null(c.AoId));
        Assert.Equal(10, s.WordCount);
    }

    [Fact]
    public void NotAnEpubIsRefused()
    {
        var e = Assert.Throws<EpubImportException>(() => EpubImport.Parse("not a zip"u8.ToArray()));
        Assert.Equal("This file isn't an EPUB e-book.", e.Message);
    }

    [Fact]
    public void SelfClosingTagsAreSpelledOutExceptVoidOnes()
    {
        Assert.Equal("<title></title><br/><p>a<a id=\"x\"></a>b</p><img src=\"y\" />",
            EpubImport.ExpandSelfClosingTags("<title/><br/><p>a<a id=\"x\"/>b</p><img src=\"y\" />"));
    }

    [Fact]
    public void SavingAddsANewWorkWithItsFileAndKeepsAnExistingWorksDetails()
    {
        var oldFolder = WorkPersistence.LibraryFolder;
        WorkPersistence.LibraryFolder = Path.Combine(_dir, "library");
        try
        {
            using var store = LibraryStore.Open(Path.Combine(_dir, "library.sqlite"));
            var bytes = Convert.FromBase64String(Ao3Epub);
            var payload = EpubImport.Parse(bytes);

            var work = EpubImport.Save(payload, bytes, store);
            Assert.Equal(12345, work.Ao3Id);
            Assert.Equal(2, work.Chapters.Count);
            Assert.NotNull(WorkPersistence.EpubPath(12345));
            Assert.Empty(RestoreDownloadCenter.RedownloadCandidates(store));

            // Already in the Library with AO3's details: those stay, the text is replaced.
            work.Kudos = 99;
            work.Title = "Renamed On AO3";
            var again = EpubImport.Save(payload, bytes, store);
            Assert.Same(work, again);
            Assert.Equal((99, "Renamed On AO3"), (again.Kudos, again.Title));
            Assert.Equal(2, again.Chapters.Count);

            // An older download with fewer chapters doesn't replace more text.
            File.WriteAllBytes(WorkPersistence.EpubTargetPath(12345), [1, 2, 3]);
            EpubImport.Save(payload with { Chapters = [payload.Chapters[0]] }, bytes, store);
            Assert.Equal(2, work.Chapters.Count);
            // ...and its file doesn't become the saved EPUB, so Export never
            // shares a shorter book than the reader shows (#173).
            Assert.Equal([1, 2, 3], File.ReadAllBytes(WorkPersistence.EpubTargetPath(12345)));

            // New text from AO3 makes the saved EPUB stale: saving the text
            // removes it until Save Offline downloads a current one (#173).
            WorkPersistence.Upsert(payload, store);
            Assert.Null(WorkPersistence.EpubPath(12345));
            EpubImport.Save(payload, bytes, store);

            // A book that isn't on AO3 is never offered for download.
            var plainBytes = Convert.FromBase64String(PlainEpub);
            var plain = EpubImport.Save(EpubImport.Parse(plainBytes), plainBytes, store);
            File.Delete(WorkPersistence.EpubTargetPath(plain.Ao3Id));
            Assert.Empty(RestoreDownloadCenter.RedownloadCandidates(store));
            Assert.Empty(RestoreDownloadCenter.FolderDownloadCandidates([plain]));
        }
        finally
        {
            WorkPersistence.LibraryFolder = oldFolder;
        }
    }

    // MARK: - Folder import (#418)

    /// A folder with nested subfolders, a text file, a broken EPUB, a book
    /// already in the Library and two copies of one AO3 work: one new work, one
    /// update, one skipped copy, one failure (Swift: the same test).
    [Fact]
    public async Task FolderImportCountsAndKeepsOneEntryPerWork()
    {
        var oldFolder = WorkPersistence.LibraryFolder;
        WorkPersistence.LibraryFolder = Path.Combine(_dir, "library");
        try
        {
            var root = Path.Combine(_dir, "pick");
            Directory.CreateDirectory(Path.Combine(root, "Fandom", "Older", "Even older"));
            Directory.CreateDirectory(Path.Combine(root, "Unpacked.epub", "OEBPS"));
            File.WriteAllText(Path.Combine(root, "notes.txt"), "notes");
            File.WriteAllText(Path.Combine(root, "._A Plain Book.epub"), "AppleDouble");
            File.WriteAllText(Path.Combine(root, "Unpacked.epub", "OEBPS", "one.xhtml"), "<html/>");
            var ao3 = Convert.FromBase64String(Ao3Epub);
            var plainBytes = Convert.FromBase64String(PlainEpub);
            File.WriteAllBytes(Path.Combine(root, "Fandom", "The Long Way Home.epub"), ao3);
            File.WriteAllBytes(Path.Combine(root, "Fandom", "Older", "Even older", "The Long Way Home (12345).EPUB"), ao3);
            File.WriteAllText(Path.Combine(root, "Fandom", "Older", "broken.epub"), "not a zip");
            File.WriteAllBytes(Path.Combine(root, "A Plain Book.epub"), plainBytes);

            using var store = LibraryStore.Open(Path.Combine(_dir, "library.sqlite"));
            var plain = EpubImport.Save(EpubImport.Parse(plainBytes), plainBytes, store);

            var files = EpubFolderImport.FindEpubs(root);
            // Subfolders included, the text file and the unpacked EPUB folder left out.
            Assert.Equal(["A Plain Book.epub", "broken.epub", "The Long Way Home (12345).EPUB", "The Long Way Home.epub"],
                         files.Select(Path.GetFileName));

            var reported = new List<int>();
            var result = await EpubFolderImport.ImportAsync(files, store, (done, _) => reported.Add(done));
            Assert.Equal((4, 4, 1, 1, 1, false), (result.Found, result.Processed, result.Imported, result.Updated, result.Skipped, result.Cancelled));
            Assert.StartsWith("broken.epub: ", Assert.Single(result.Failures));
            Assert.Equal([0, 1, 2, 3, 4], reported);
            Assert.Equal([12345, plain.Ao3Id], store.Works.Select(w => w.Ao3Id).Order().Reverse());
            Assert.NotNull(WorkPersistence.EpubPath(12345));

            var (title, message) = EpubFolderImport.Outcome(result);
            Assert.Equal("Imported", title);
            Assert.Equal("1 new story added to your Library.\n1 story already in your Library updated.\n" +
                         "1 extra copy of a story skipped.\n1 file couldn't be imported:\n" + result.Failures[0], message);
        }
        finally
        {
            WorkPersistence.LibraryFolder = oldFolder;
        }
    }

    [Fact]
    public async Task FolderImportStopsWhenCancelledAndKeepsWhatItSaved()
    {
        var oldFolder = WorkPersistence.LibraryFolder;
        WorkPersistence.LibraryFolder = Path.Combine(_dir, "library");
        try
        {
            var root = Path.Combine(_dir, "pick");
            Directory.CreateDirectory(root);
            File.WriteAllBytes(Path.Combine(root, "a.epub"), Convert.FromBase64String(Ao3Epub));
            File.WriteAllBytes(Path.Combine(root, "b.epub"), Convert.FromBase64String(PlainEpub));
            using var store = LibraryStore.Open(Path.Combine(_dir, "library.sqlite"));
            using var cts = new CancellationTokenSource();

            var result = await EpubFolderImport.ImportAsync(EpubFolderImport.FindEpubs(root), store,
                (done, _) => { if (done == 1) cts.Cancel(); }, cts.Token);
            Assert.True(result.Cancelled);
            Assert.Equal((1, 1), (result.Processed, result.Imported));
            Assert.Equal([12345], store.Works.Select(w => w.Ao3Id));
            var (title, message) = EpubFolderImport.Outcome(result);
            Assert.Equal("Import stopped", title);
            Assert.StartsWith("Stopped after 1 of 2 files.", message);
        }
        finally
        {
            WorkPersistence.LibraryFolder = oldFolder;
        }
    }

    /// <summary>Two copies of one work keep the one with more chapters, and the other counts as skipped.</summary>
    [Fact]
    public void FolderTallyKeepsTheCopyWithMoreChapters()
    {
        var tally = new EpubFolderTally();
        Assert.True(tally.ShouldSave(7, 2));
        tally.Saved(7, 2, wasInLibrary: false);
        Assert.False(tally.ShouldSave(7, 2));
        Assert.False(tally.ShouldSave(7, 1));
        Assert.True(tally.ShouldSave(7, 3));
        tally.Saved(7, 3, wasInLibrary: true);
        Assert.False(tally.ShouldSave(7, 3));
        tally.SkippedCopy();
        Assert.True(tally.ShouldSave(8, 1));
        tally.Saved(8, 1, wasInLibrary: true);
        var r = tally.Result;
        Assert.Equal((1, 1, 2), (r.Imported, r.Updated, r.Skipped));
        // A work this import added takes a better copy's details too; one the
        // Library already had keeps its own.
        Assert.True(tally.ReplacesDetails(7));
        Assert.False(tally.ReplacesDetails(8));
        Assert.False(tally.ReplacesDetails(9));
    }

    /// <summary>The copy with more chapters wins the details as well as the text
    /// when the import added the work from a smaller copy.</summary>
    [Fact]
    public void ABetterCopyReplacesTheDetailsOfAWorkThisImportAdded()
    {
        var oldFolder = WorkPersistence.LibraryFolder;
        WorkPersistence.LibraryFolder = Path.Combine(_dir, "library");
        try
        {
            using var store = LibraryStore.Open(Path.Combine(_dir, "library.sqlite"));
            var bytes = Convert.FromBase64String(Ao3Epub);
            var full = EpubImport.Parse(bytes);
            var first = EpubImport.Save(full with { Chapters = [full.Chapters[0]] }, bytes, store);
            first.Title = "From the older copy";
            var work = EpubImport.Save(full, bytes, store, replacingDetails: true);
            Assert.Equal(("The Long Way Home", 2), (work.Title, work.Chapters.Count));
            Assert.Single(store.Works);
        }
        finally
        {
            WorkPersistence.LibraryFolder = oldFolder;
        }
    }

    [Fact]
    public void FolderOutcomeListsTheFirstFailuresAndSumsUpTheRest()
    {
        var result = new EpubFolderImportResult
        {
            Found = 9, Processed = 9, Imported = 2,
            Failures = Enumerable.Range(1, 7).Select(i => $"f{i}.epub: bad").ToList(),
        };
        var (title, message) = EpubFolderImport.Outcome(result);
        Assert.Equal("Imported", title);
        Assert.Equal("2 new stories added to your Library.\n7 files couldn't be imported:\n" +
                     "f1.epub: bad\nf2.epub: bad\nf3.epub: bad\nf4.epub: bad\nf5.epub: bad\n…and 2 more.", message);
        Assert.Equal("No EPUBs found", EpubFolderImport.Outcome(new EpubFolderImportResult()).Title);
        Assert.Equal("Couldn't import",
            EpubFolderImport.Outcome(new EpubFolderImportResult { Found = 1, Processed = 1, Failures = ["x: bad"] }).Title);
    }

    private const string Ao3Epub =
        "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" +
        "SwUGAAAAAAcABwDMAQAACgkAAAAA";

    private const string PlainEpub =
        "UEsDBBQAAAAAAAAAIQBvYassFAAAABQAAAAIAAAAbWltZXR5cGVhcHBsaWNhdGlvbi9lcHViK3ppcFBLAwQUAAAAAAChtF5dHgvX" +
        "yd0AAADdAAAAFgAAAE1FVEEtSU5GL2NvbnRhaW5lci54bWw8P3htbCB2ZXJzaW9uPSIxLjAiPz48Y29udGFpbmVyIHZlcnNpb249" +
        "IjEuMCIgeG1sbnM9InVybjpvYXNpczpuYW1lczp0YzpvcGVuZG9jdW1lbnQ6eG1sbnM6Y29udGFpbmVyIj48cm9vdGZpbGVzPjxy" +
        "b290ZmlsZSBmdWxsLXBhdGg9Ik9FQlBTL2NvbnRlbnQub3BmIiBtZWRpYS10eXBlPSJhcHBsaWNhdGlvbi9vZWJwcy1wYWNrYWdl" +
        "K3htbCIvPjwvcm9vdGZpbGVzPjwvY29udGFpbmVyPlBLAwQUAAAAAAChtF5d24NrymgDAABoAwAAEQAAAE9FQlBTL2NvbnRlbnQu" +
        "b3BmPD94bWwgdmVyc2lvbj0iMS4wIiBlbmNvZGluZz0iVVRGLTgiPz4KPHBhY2thZ2UgeG1sbnM9Imh0dHA6Ly93d3cuaWRwZi5v" +
        "cmcvMjAwNy9vcGYiIHZlcnNpb249IjMuMCIgdW5pcXVlLWlkZW50aWZpZXI9ImJvb2tpZCI+CjxtZXRhZGF0YSB4bWxuczpkYz0i" +
        "aHR0cDovL3B1cmwub3JnL2RjL2VsZW1lbnRzLzEuMS8iPjxkYzppZGVudGlmaWVyIGlkPSJib29raWQiPnVybjppc2JuOjk3ODAw" +
        "MDAwMDAwMDE8L2RjOmlkZW50aWZpZXI+CjxkYzp0aXRsZT5BIFBsYWluIEJvb2s8L2RjOnRpdGxlPjxkYzpjcmVhdG9yPkphbmUg" +
        "RG9lPC9kYzpjcmVhdG9yPjxkYzpsYW5ndWFnZT5mcjwvZGM6bGFuZ3VhZ2U+CjxkYzpkZXNjcmlwdGlvbj5BIHNob3J0IGJvb2su" +
        "CkluIHR3byBwYXJ0cy48L2RjOmRlc2NyaXB0aW9uPjxkYzpzdWJqZWN0PkVzc2F5czwvZGM6c3ViamVjdD48L21ldGFkYXRhPgo8" +
        "bWFuaWZlc3Q+PGl0ZW0gaWQ9Im5hdiIgaHJlZj0ibmF2LnhodG1sIiBtZWRpYS10eXBlPSJhcHBsaWNhdGlvbi94aHRtbCt4bWwi" +
        "IHByb3BlcnRpZXM9Im5hdiIvPgo8aXRlbSBpZD0iY292ZXIiIGhyZWY9InRleHQvY292ZXIueGh0bWwiIG1lZGlhLXR5cGU9ImFw" +
        "cGxpY2F0aW9uL3hodG1sK3htbCIvPgo8aXRlbSBpZD0iYzEiIGhyZWY9InRleHQvb25lJTIwYS54aHRtbCIgbWVkaWEtdHlwZT0i" +
        "YXBwbGljYXRpb24veGh0bWwreG1sIi8+CjxpdGVtIGlkPSJjMiIgaHJlZj0idGV4dC90d28ueGh0bWwiIG1lZGlhLXR5cGU9ImFw" +
        "cGxpY2F0aW9uL3hodG1sK3htbCIvPjwvbWFuaWZlc3Q+CjxzcGluZT48aXRlbXJlZiBpZHJlZj0iY292ZXIiLz48aXRlbXJlZiBp" +
        "ZHJlZj0iYzEiLz48aXRlbXJlZiBpZHJlZj0iYzIiLz48L3NwaW5lPjwvcGFja2FnZT5QSwMEFAAAAAAAobReXTyFfgyQAQAAkAEA" +
        "AA8AAABPRUJQUy9uYXYueGh0bWw8P3htbCB2ZXJzaW9uPSIxLjAiIGVuY29kaW5nPSJVVEYtOCI/PjxodG1sIHhtbG5zPSJodHRw" +
        "Oi8vd3d3LnczLm9yZy8xOTk5L3hodG1sIiB4bWxuczplcHViPSJodHRwOi8vd3d3LmlkcGYub3JnLzIwMDcvb3BzIj48aGVhZD48" +
        "dGl0bGU+Q29udGVudHM8L3RpdGxlPjwvaGVhZD48Ym9keT4KPG5hdiBlcHViOnR5cGU9ImxhbmRtYXJrcyI+PG9sPjxsaT48YSBo" +
        "cmVmPSJ0ZXh0L2NvdmVyLnhodG1sIj5Db3ZlcjwvYT48L2xpPjwvb2w+PC9uYXY+CjxuYXYgZXB1Yjp0eXBlPSJ0b2MiPjxvbD48" +
        "bGk+PGEgaHJlZj0idGV4dC9vbmUlMjBhLnhodG1sIj5QYXJ0IE9uZTwvYT48L2xpPjxsaT48YSBocmVmPSJ0ZXh0L3R3by54aHRt" +
        "bCI+UGFydCBUd288L2E+PC9saT48L29sPjwvbmF2PjwvYm9keT48L2h0bWw+UEsDBBQAAAAAAKG0Xl3tvMorgAAAAIAAAAAWAAAA" +
        "T0VCUFMvdGV4dC9jb3Zlci54aHRtbDxodG1sIHhtbG5zPSJodHRwOi8vd3d3LnczLm9yZy8xOTk5L3hodG1sIj48aGVhZD48dGl0" +
        "bGU+Q292ZXI8L3RpdGxlPjwvaGVhZD48Ym9keT48aW1nIHNyYz0iLi4vaW1hZ2VzL2NvdmVyLnBuZyIvPjwvYm9keT48L2h0bWw+" +
        "UEsDBBQAAAAAAKG0Xl0QV33lrQAAAK0AAAAWAAAAT0VCUFMvdGV4dC9vbmUgYS54aHRtbDxodG1sIHhtbG5zPSJodHRwOi8vd3d3" +
        "LnczLm9yZy8xOTk5L3hodG1sIj48aGVhZD48dGl0bGU+T25lPC90aXRsZT48c3R5bGU+cHt9PC9zdHlsZT48L2hlYWQ+PGJvZHk+" +
        "PGgxPlBhcnQgT25lPC9oMT48cD5GaXJzdCB3b3JkcyBoZXJlLjwvcD48c2NyaXB0PngoKTwvc2NyaXB0PjwvYm9keT48L2h0bWw+" +
        "UEsDBBQAAAAAAKG0Xl3D0t95mwAAAJsAAAAUAAAAT0VCUFMvdGV4dC90d28ueGh0bWw8aHRtbCB4bWxucz0iaHR0cDovL3d3dy53" +
        "My5vcmcvMTk5OS94aHRtbCI+PGhlYWQ+PHRpdGxlPlR3bzwvdGl0bGU+PC9oZWFkPjxib2R5PjxzZWN0aW9uPjxoMT5QYXJ0IFR3" +
        "bzwvaDE+PHA+U2Vjb25kICZhbXA7IGxhc3QuPC9wPjwvc2VjdGlvbj48L2JvZHk+PC9odG1sPlBLAQIUAxQAAAAAAAAAIQBvYass" +
        "FAAAABQAAAAIAAAAAAAAAAAAAACAAQAAAABtaW1ldHlwZVBLAQIUAxQAAAAAAKG0Xl0eC9fJ3QAAAN0AAAAWAAAAAAAAAAAAAACA" +
        "AToAAABNRVRBLUlORi9jb250YWluZXIueG1sUEsBAhQDFAAAAAAAobReXduDa8poAwAAaAMAABEAAAAAAAAAAAAAAIABSwEAAE9F" +
        "QlBTL2NvbnRlbnQub3BmUEsBAhQDFAAAAAAAobReXTyFfgyQAQAAkAEAAA8AAAAAAAAAAAAAAIAB4gQAAE9FQlBTL25hdi54aHRt" +
        "bFBLAQIUAxQAAAAAAKG0Xl3tvMorgAAAAIAAAAAWAAAAAAAAAAAAAACAAZ8GAABPRUJQUy90ZXh0L2NvdmVyLnhodG1sUEsBAhQD" +
        "FAAAAAAAobReXRBXfeWtAAAArQAAABYAAAAAAAAAAAAAAIABUwcAAE9FQlBTL3RleHQvb25lIGEueGh0bWxQSwECFAMUAAAAAACh" +
        "tF5dw9LfeZsAAACbAAAAFAAAAAAAAAAAAAAAgAE0CAAAT0VCUFMvdGV4dC90d28ueGh0bWxQSwUGAAAAAAcABwDAAQAAAQkAAAAA";
}
