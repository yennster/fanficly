using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>A story imported from an EPUB after its author deleted it on AO3
/// keeps its AO3 id, and AO3 answers 404 for it. Downloading it on another
/// device takes the text from the synced backup instead (the Apple app's
/// <c>test_saveOffline_workGoneFromAO3_*</c>).</summary>
[Collection(GlobalStoreCollection.Name)]
public sealed class GoneFromAO3Tests : IDisposable
{
    private readonly string _backupPath = Path.Combine(Path.GetTempPath(), $"test_backup_{Guid.NewGuid()}.json");
    private readonly LibrarySyncManager? _previousShared = LibrarySyncManager.Shared;

    public void Dispose()
    {
        LibrarySyncManager.Shared = _previousShared;
        try { File.Delete(_backupPath); } catch (IOException) { }
        try { File.Delete(LibrarySyncManager.PreviousBackupPath(_backupPath)); } catch (IOException) { }
    }

    private static AO3WorkPayload Payload(int id, int chapters) => new(
        new AO3WorkSummary { Id = id, Title = $"Imported {id}", Author = "A", ChapterCount = chapters },
        Enumerable.Range(1, chapters).Select(i => new AO3ChapterPayload(i, $"Ch {i}", $"<p>Body {i}</p>")).ToList());

    private LibrarySyncManager MakeSync() => new(new InMemoryKeyValueStore()) { BackupPathOverride = _backupPath };

    [Fact]
    public async Task DownloadOfAWorkGoneFromAO3TakesTheTextFromTheBackup()
    {
        using var phone = LibraryStore.OpenInMemory();
        WorkPersistence.Upsert(Payload(731_400, 3), phone);
        Assert.True(MakeSync().Backup(phone) is BackupOutcome.Written or BackupOutcome.Unchanged);

        using var pc = LibraryStore.OpenInMemory();
        pc.Insert(new Work(731_400, "Imported 731400", "A"));
        pc.Save();
        var settings = new InMemoryKeyValueStore();
        settings.SetBool(LibrarySyncManager.SyncEnabledKey, true);
        LibrarySyncManager.Shared = new LibrarySyncManager(settings) { BackupPathOverride = _backupPath };
        var client = new PollerFakeClient(); // no scripted work: AO3 answers 404

        await RestoreDownloadCenter.SaveOfflineAsync(client, pc, 731_400);

        var work = pc.GetWork(731_400)!;
        Assert.Equal(["<p>Body 1</p>", "<p>Body 2</p>", "<p>Body 3</p>"],
            pc.ChaptersOf(work).OrderBy(c => c.Index).Select(c => c.BodyHtml));
        Assert.True(WorkPersistence.IsDownloaded(work));
        // AO3 has no EPUB for it either, so none is asked for.
        Assert.Equal(["fetch:731400"], client.Requests);

        // With sync off, the file isn't this library's any more.
        settings.SetBool(LibrarySyncManager.SyncEnabledKey, false);
        Assert.Null(await LibrarySyncManager.Shared.BackedUpChaptersAsync(731_400));
    }

    [Fact]
    public async Task DownloadOfAWorkGoneFromAO3WithNoCopySaysSo()
    {
        using var pc = LibraryStore.OpenInMemory();
        pc.Insert(new Work(731_401, "Imported 731401", "A"));
        pc.Save();
        LibrarySyncManager.Shared = MakeSync(); // no backup file

        await Assert.ThrowsAsync<WorkPersistence.GoneFromAO3Exception>(
            () => RestoreDownloadCenter.SaveOfflineAsync(new PollerFakeClient(), pc, 731_401));
        Assert.Empty(pc.ChaptersOf(pc.GetWork(731_401)!));
    }

    [Fact]
    public async Task AnEpubGoneFromAO3IsNotAFailureButOtherErrorsAre()
    {
        var client = new PollerFakeClient();
        client.FailingDownloads.Add(731_402); // 404
        await WorkPersistence.DownloadEpubIfOnAO3Async(client, 731_402);

        client.DownloadErrors[731_403] = AO3Exception.Http(503);
        var e = await Assert.ThrowsAsync<AO3Exception>(() => WorkPersistence.DownloadEpubIfOnAO3Async(client, 731_403));
        Assert.Equal(503, e.Status);
    }

    [Fact]
    public void OnlyA404MeansGone()
    {
        Assert.True(WorkPersistence.IsGoneFromAO3(AO3Exception.Http(404)));
        Assert.False(WorkPersistence.IsGoneFromAO3(AO3Exception.Http(500)));
        Assert.False(WorkPersistence.IsGoneFromAO3(AO3Exception.Unauthorized()));
        Assert.False(WorkPersistence.IsGoneFromAO3(new IOException()));
    }
}
