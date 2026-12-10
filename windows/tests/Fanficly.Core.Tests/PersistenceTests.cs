using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>Port of PersistenceTests.swift (the ReaderProfile merge/device-key
/// cases live with the ReaderProfile port).</summary>
public sealed class PersistenceTests : IDisposable
{
    private readonly List<string> _tempFiles = [];

    private static LibraryStore MakeContext() => LibraryStore.OpenInMemory();

    private static AO3WorkPayload Payload(int id, int chapters)
    {
        var summary = new AO3WorkSummary
        {
            Id = id, Title = $"Test Work {id}", Author = "tester",
            Summary = "A summary", Rating = "Mature", Warnings = ["No Archive Warnings Apply"],
            Categories = ["M/M"], Fandoms = ["Harry Potter - J. K. Rowling"],
            Characters = ["Harry Potter"], Relationships = ["Harry/Draco"],
            Freeforms = ["Fluff"], WordCount = 5000, ChapterCount = chapters,
            TotalChapters = chapters, Language = "English", Kudos = 100, Hits = 2000,
            IsComplete = true, UpdatedAt = null,
        };
        var chs = Enumerable.Range(1, chapters).Select(i => new AO3ChapterPayload(i, $"Ch {i}", $"<p>Body {i}</p>")).ToList();
        return new AO3WorkPayload(summary, chs);
    }

    /// <summary>A fresh "device": its own settings and a sync manager on a shared backup file.</summary>
    private LibrarySyncManager MakeSync(string backupPath, IKeyValueStore? settings = null) =>
        new(settings ?? new InMemoryKeyValueStore()) { BackupPathOverride = backupPath };

    private string MakeTempBackupPath()
    {
        var path = Path.Combine(Path.GetTempPath(), $"test_backup_{Guid.NewGuid()}.json");
        _tempFiles.Add(path);
        return path;
    }

    public void Dispose()
    {
        foreach (var f in _tempFiles)
        {
            try { File.Delete(f); } catch (IOException) { }
        }
    }

    [Fact]
    public void BackupSaysWhetherItWroteTheFile()
    {
        using var store = LibraryStore.OpenInMemory();
        Assert.Equal(BackupOutcome.NoFolder, new LibrarySyncManager(new InMemoryKeyValueStore()).Backup(store));

        var path = MakeTempBackupPath();
        var placeholder = Path.Combine(Path.GetDirectoryName(path)!, $".{Path.GetFileName(path)}.icloud");
        _tempFiles.Add(placeholder);
        File.WriteAllText(placeholder, "");
        Assert.Equal(BackupOutcome.NotDownloaded, MakeSync(path).Backup(store));
        Assert.False(File.Exists(path));

        File.Delete(placeholder);
        Assert.Equal(BackupOutcome.Written, MakeSync(path).Backup(store));
        Assert.True(File.Exists(path));
    }

    /// <summary>Backing up a library that hasn't changed since the last backup
    /// leaves the file as it is: no new date, no .prev copy, nothing for the
    /// sync app to upload again. A change still writes (#137).</summary>
    [Fact]
    public void BackupLeavesTheFileAloneWhenNothingChanged()
    {
        var path = MakeTempBackupPath();
        var previous = LibrarySyncManager.PreviousBackupPath(path);
        _tempFiles.Add(previous);
        using var store = MakeContext();
        WorkPersistence.Upsert(Payload(1, 2), store);
        ReadingProgressStore.Save(1, chapter: 2, paragraph: 3, title: "T", author: "A", store, progress: 0.5);
        var sync = MakeSync(path);
        Assert.Equal(BackupOutcome.Written, sync.Backup(store));
        var first = File.ReadAllBytes(path);
        var longAgo = new DateTime(2001, 9, 9, 1, 46, 40, DateTimeKind.Utc);
        File.SetLastWriteTimeUtc(path, longAgo);

        Assert.Equal(BackupOutcome.Unchanged, sync.Backup(store));
        Assert.Equal(first, File.ReadAllBytes(path));
        Assert.Equal(longAgo, File.GetLastWriteTimeUtc(path));
        Assert.False(File.Exists(previous));

        ReadingProgressStore.Save(1, chapter: 2, paragraph: 9, title: "T", author: "A", store, progress: 0.8);
        Assert.Equal(BackupOutcome.Written, sync.Backup(store));
        Assert.Equal(9, DecodeBackup(path).Progress.Single().ParagraphIndex);
        Assert.Equal(first, File.ReadAllBytes(previous));
    }

    [Fact]
    public void SameBackupContentIgnoresOnlyTheTimestamp()
    {
        static byte[] Utf8(string s) => System.Text.Encoding.UTF8.GetBytes(s);
        var a = Utf8("""{"works":[{"ao3Id":1,"title":"A"}],"timestamp":"2026-01-01T00:00:00Z"}""");
        var b = Utf8("""{"timestamp":"2026-02-02T00:00:00Z","works":[{"title":"A","ao3Id":1}]}""");
        var c = Utf8("""{"works":[{"ao3Id":1,"title":"B"}],"timestamp":"2026-01-01T00:00:00Z"}""");
        Assert.True(LibrarySyncManager.SameBackupContent(a, b));
        Assert.False(LibrarySyncManager.SameBackupContent(a, c));
        Assert.False(LibrarySyncManager.SameBackupContent(a, Utf8("not json")));
    }

    /// <summary>A reading-position save queues the slow backup, not the
    /// 2-second one, and more reading doesn't keep pushing it back; a library
    /// change still backs up after the short wait (#137).</summary>
    [Fact]
    public async Task ReadingPositionSavesDontQueueTheQuickBackup()
    {
        var path = MakeTempBackupPath();
        var settings = new InMemoryKeyValueStore();
        settings.SetBool(LibrarySyncManager.SyncEnabledKey, true);
        var sync = MakeSync(path, settings);
        sync.BackupDebounce = TimeSpan.FromMilliseconds(50);
        sync.ActivityBackupDebounce = TimeSpan.FromHours(1);
        using var store = MakeContext();
        WorkPersistence.Upsert(Payload(1, 2), store);
        store.Changed += _ => sync.QueueBackup(store, LibrarySyncManager.InReadingActivity);

        for (var paragraph = 0; paragraph < 3; paragraph++)
            ReadingProgressStore.Save(1, chapter: 1, paragraph: paragraph, title: "T", author: "A", store, progress: 0.1);
        ReadingStatsStore.Record(1, "T", "A", [], [], [], "", 1000, 30, store, progress: 0.1);
        await Task.Delay(500);
        Assert.False(File.Exists(path), "reading activity alone waits for the slow backup");

        store.GetWork(1)!.IsStarred = true;
        store.Save();
        for (var i = 0; i < 50 && !File.Exists(path); i++) await Task.Delay(100);
        Assert.True(File.Exists(path), "a library change backs up after the short wait");
        Assert.Equal(2, DecodeBackup(path).Progress.Single().ParagraphIndex);
    }

    [Fact]
    public void UpsertInsertsThenUpdates()
    {
        using var ctx = MakeContext();
        var w1 = WorkPersistence.Upsert(Payload(1, 3), ctx);
        Assert.Equal(3, w1.Chapters.Count);
        Assert.Equal(["Harry Potter - J. K. Rowling"], w1.Fandoms);

        // Re-upsert with fewer chapters replaces them, no duplicate Work.
        var w2 = WorkPersistence.Upsert(Payload(1, 2), ctx);
        Assert.Equal(2, w2.Chapters.Count);
        Assert.Single(ctx.All<Work>());
    }

    // MARK: Result-row badges (RM-002)

    [Fact]
    public void SaveImported_KeepsEveryChapterAndFollows()
    {
        using var ctx = MakeContext();
        var work = WorkPersistence.SaveImported(Payload(30, 3), ctx);
        Assert.Equal(3, work.Chapters.Count);
        Assert.True(work.IsFollowed);
        Assert.NotNull(work.FollowedAt);
        Assert.Equal(3, work.LastSeenChapterCount);
    }

    [Fact]
    public void SaveImported_KeepsWhenASavedWorkWasSavedAndFollowed()
    {
        // #176: re-sharing a saved story doesn't move it to the top as if new.
        using var ctx = MakeContext();
        var first = WorkPersistence.SaveImported(Payload(31, 2), ctx);
        var savedAt = new DateTimeOffset(2020, 1, 2, 3, 4, 5, TimeSpan.Zero);
        var followedAt = new DateTimeOffset(2021, 1, 2, 3, 4, 5, TimeSpan.Zero);
        first.SavedAt = savedAt;
        first.FollowedAt = followedAt;
        ctx.TrySave();

        var again = WorkPersistence.SaveImported(Payload(31, 4), ctx);
        Assert.Equal(savedAt, again.SavedAt);
        Assert.Equal(followedAt, again.FollowedAt);
        Assert.Equal(4, again.Chapters.Count);
    }

    [Fact]
    public void SaveImported_KeepsALongerSavedCopy()
    {
        // An author deleting chapters doesn't cost the saved copy its text.
        using var ctx = MakeContext();
        WorkPersistence.SaveImported(Payload(32, 5), ctx);
        var again = WorkPersistence.SaveImported(Payload(32, 3), ctx);
        Assert.Equal(5, again.Chapters.Count);
        Assert.True(again.IsFollowed);
    }

    [Fact]
    public void SaveImported_MovesTheBaselinesWithTheSavedText()
    {
        // Chapters the import just saved don't alert again on the next poll.
        using var ctx = MakeContext();
        var first = WorkPersistence.SaveImported(Payload(33, 2), ctx);
        Assert.Equal(2, first.LastSeenChapterCount);
        var sub = new SubscriptionRecord("work:33", "work", "Fic") { LastSeenChapterCount = 2 };
        ctx.Insert(sub);
        ctx.TrySave();

        var again = WorkPersistence.SaveImported(Payload(33, 4), ctx);
        Assert.Equal(4, again.LastSeenChapterCount);
        Assert.Equal(4, sub.LastSeenChapterCount);
    }

    [Fact]
    public void ResultBadge_UnknownWorkHasNone()
    {
        Assert.Null(WorkPersistence.ResultBadgeFor(inLibrary: false, started: false, progress: null, isComplete: false));
        Assert.Null(WorkPersistence.ResultBadgeFor(inLibrary: false, started: false, progress: 0, isComplete: true));
    }

    [Fact]
    public void ResultBadge_SavedWorkReadsInLibrary() =>
        Assert.Equal<ResultBadge?>(ResultBadge.InLibrary, WorkPersistence.ResultBadgeFor(inLibrary: true, started: false, progress: null, isComplete: false));

    [Fact]
    public void ResultBadge_StartedWorkShowsPercent()
    {
        Assert.Equal<ResultBadge?>(ResultBadge.Read(42), WorkPersistence.ResultBadgeFor(inLibrary: true, started: true, progress: 0.42, isComplete: false));
        Assert.Equal<ResultBadge?>(ResultBadge.Read(42), WorkPersistence.ResultBadgeFor(inLibrary: false, started: true, progress: 0.42, isComplete: true));
        // A sliver of progress still reads as begun, never 0%.
        Assert.Equal<ResultBadge?>(ResultBadge.Read(1), WorkPersistence.ResultBadgeFor(inLibrary: false, started: true, progress: 0.001, isComplete: false));
        // Opened but no fraction yet.
        Assert.Equal<ResultBadge?>(ResultBadge.Started, WorkPersistence.ResultBadgeFor(inLibrary: true, started: true, progress: null, isComplete: false));
    }

    [Fact]
    public void ResultBadge_FinishedFollowsTheLibraryRule()
    {
        Assert.Equal<ResultBadge?>(ResultBadge.Finished, WorkPersistence.ResultBadgeFor(inLibrary: true, started: true, progress: 0.99, isComplete: true));
        Assert.Equal<ResultBadge?>(ResultBadge.Finished, WorkPersistence.ResultBadgeFor(inLibrary: false, started: true, progress: 1.4, isComplete: true));
        // 95% finishes a complete work but not a work in progress.
        Assert.Equal<ResultBadge?>(ResultBadge.Finished, WorkPersistence.ResultBadgeFor(inLibrary: false, started: true, progress: 0.96, isComplete: true));
        Assert.Equal<ResultBadge?>(ResultBadge.Read(96), WorkPersistence.ResultBadgeFor(inLibrary: false, started: true, progress: 0.96, isComplete: false));
    }

    // #171: the end of a work in progress is caught up, never finished.
    [Fact]
    public void ResultBadge_CaughtUpWorkInProgressIsNotFinished()
    {
        Assert.Equal<ResultBadge?>(ResultBadge.CaughtUp, WorkPersistence.ResultBadgeFor(inLibrary: true, started: true, progress: 1.0, isComplete: false));
        Assert.Equal<ResultBadge?>(ResultBadge.CaughtUp, WorkPersistence.ResultBadgeFor(inLibrary: false, started: true, progress: 0.99, isComplete: false));
        Assert.Equal<ResultBadge?>(ResultBadge.CaughtUp, WorkPersistence.ResultBadgeFor(inLibrary: true, started: true, progress: 1.0, isComplete: false,
                                                                                         chapterReached: 10, chaptersPosted: 10));
        // Two chapters posted since the reader caught up at chapter 10.
        Assert.Equal<ResultBadge?>(ResultBadge.Read(83), WorkPersistence.ResultBadgeFor(inLibrary: true, started: true, progress: 1.0, isComplete: false,
                                                                                         chapterReached: 10, chaptersPosted: 12));
        Assert.Equal("Caught up", ResultBadge.CaughtUp.Text);
    }

    [Fact]
    public void ReadingCompletion_FinishedOnlyForCompleteWorks()
    {
        Assert.Equal(ReadingCompletionKind.Finished, ReadingCompletion.Of(1.0, isComplete: true));
        Assert.Equal(ReadingCompletionKind.Finished, ReadingCompletion.Of(0.95, isComplete: true));
        Assert.Null(ReadingCompletion.Of(0.94, isComplete: true));
        Assert.Equal(ReadingCompletionKind.CaughtUp, ReadingCompletion.Of(1.0, isComplete: false));
        Assert.Equal(ReadingCompletionKind.CaughtUp, ReadingCompletion.Of(0.99, isComplete: false));
        Assert.Null(ReadingCompletion.Of(0.96, isComplete: false));
        Assert.Null(ReadingCompletion.Of(double.NaN, isComplete: true));
    }

    [Fact]
    public void ReadingCompletion_NewChaptersBringProgressDown()
    {
        // Within chapter n of N progress never passes n / N, so the cap only
        // lowers a position saved before new chapters were posted.
        Assert.Equal(0.25, ReadingCompletion.Progress(1.0, chapterReached: 10, chaptersPosted: 40), 4);
        Assert.Equal(0.42, ReadingCompletion.Progress(0.42, chapterReached: 5, chaptersPosted: 10), 4);
        Assert.Equal(1.0, ReadingCompletion.Progress(1.0, chapterReached: 10, chaptersPosted: 10), 4);
        Assert.Equal(1.0, ReadingCompletion.Progress(1.0, chapterReached: null, chaptersPosted: 40), 4);
        Assert.Equal(1.0, ReadingCompletion.Progress(1.4, chapterReached: null, chaptersPosted: 0), 4);
    }

    // A device that saw the work completed (and restarted its furthest point)
    // wins the sync merge over one that only saw it in progress.
    [Fact]
    public void ReadingCompletion_MergedProgressPrefersTheCompleteSide()
    {
        Assert.Equal(0.3, ReadingCompletion.MergedProgress(1.0, false, 0.3, true), 4);
        Assert.Equal(0.3, ReadingCompletion.MergedProgress(0.3, true, 1.0, false), 4);
        Assert.Equal(0.9, ReadingCompletion.MergedProgress(0.4, true, 0.9, true), 4);
        Assert.Equal(0.9, ReadingCompletion.MergedProgress(0.4, false, 0.9, false), 4);
        // An older backup without the flag: the furthest point.
        Assert.Equal(1.0, ReadingCompletion.MergedProgress(0.3, true, 1.0, null), 4);
    }

    // An unsaved work caught up while in progress and completed since: its
    // stats row's furthest point isn't a finish.
    [Fact]
    public void ResultBadge_StaleStatOfACompletedWorkIsNotFinished()
    {
        using var ctx = MakeContext();
        ctx.Insert(new ReadingStat(5, maxProgress: 1, workIsComplete: false));
        var completed = Payload(5, 1).Summary;
        Assert.True(completed.IsComplete);
        Assert.Equal<ResultBadge?>(ResultBadge.CaughtUp, WorkPersistence.ResultBadgeFor(completed, ctx));
    }

    [Fact]
    public void ReadingCompletion_CaughtUpText()
    {
        Assert.Equal("Caught up (10/40)", ReadingCompletion.CaughtUpText(10, 40));
        Assert.Equal("Caught up (10/?)", ReadingCompletion.CaughtUpText(10, null));
        Assert.Equal("Caught up, 10 chapters of 40", ReadingCompletion.CaughtUpAccessibilityLabel(10, 40));
        Assert.Equal("Caught up, 1 chapter so far", ReadingCompletion.CaughtUpAccessibilityLabel(1, null));
    }

    [Fact]
    public void ResultBadges_LookUpAPage()
    {
        using var ctx = MakeContext();
        // 1: saved, never read. 2: saved and half read. 3: read without saving.
        // 4: opened without saving, no fraction. 5: unknown.
        WorkPersistence.UpsertMetadata(Payload(1, 1).Summary, ctx);
        var half = WorkPersistence.UpsertMetadata(Payload(2, 4).Summary, ctx);
        half.LastReadProgress = 0.5;
        half.LastReadAt = DateTimeOffset.Now;
        ctx.Insert(new ReadingProgress(3, chapterIndex: 2));
        ctx.Insert(new ReadingStat(3, maxProgress: 1, workIsComplete: true));
        ctx.Insert(new ReadingProgress(4));

        var page = Enumerable.Range(1, 5).Select(id => Payload(id, 1).Summary).ToList();
        var badges = WorkPersistence.ResultBadges(page, ctx);
        Assert.Equal<ResultBadge?>(ResultBadge.InLibrary, badges[1]);
        Assert.Equal<ResultBadge?>(ResultBadge.Read(50), badges[2]);
        Assert.Equal<ResultBadge?>(ResultBadge.Finished, badges[3]);
        Assert.Equal<ResultBadge?>(ResultBadge.Started, badges[4]);
        Assert.False(badges.ContainsKey(5));
        Assert.Empty(WorkPersistence.ResultBadges([], ctx));
    }

    [Fact]
    public void ToggleFollowAuthor()
    {
        using var ctx = MakeContext();
        Assert.False(WorkPersistence.IsAuthorFollowed("tester", ctx));

        // Following seeds the already-published work ids so the poller won't
        // alert for the back catalogue on its first check.
        var nowFollowed = WorkPersistence.ToggleFollowAuthor("tester", "Tester", ctx, seedWorkIds: [1, 2, 3]);
        Assert.True(nowFollowed);
        Assert.True(WorkPersistence.IsAuthorFollowed("tester", ctx));

        var followed = ctx.All<FollowedAuthor>();
        Assert.Single(followed);
        Assert.Equal("Tester", followed[0].DisplayName);
        Assert.Equal([1, 2, 3], followed[0].KnownWorkIds.Order());

        var nowUnfollowed = WorkPersistence.ToggleFollowAuthor("tester", "Tester", ctx);
        Assert.False(nowUnfollowed);
        Assert.False(WorkPersistence.IsAuthorFollowed("tester", ctx));
        Assert.Empty(ctx.All<FollowedAuthor>());
    }

    /// <summary>An empty username (anonymous byline) can't be followed.</summary>
    [Fact]
    public void FollowAuthorIgnoresEmptyUsername()
    {
        using var ctx = MakeContext();
        var followed = WorkPersistence.ToggleFollowAuthor("", "Anonymous", ctx);
        Assert.False(followed);
        Assert.Empty(ctx.All<FollowedAuthor>());
    }

    [Fact]
    public void UpsertMetadataDoesNotTouchChapters()
    {
        using var ctx = MakeContext();
        WorkPersistence.Upsert(Payload(7, 4), ctx);
        var summary = Payload(7, 4).Summary;
        var w = WorkPersistence.UpsertMetadata(summary, ctx);
        Assert.Equal(4, w.Chapters.Count); // metadata upsert must keep existing chapters
    }

    [Fact]
    public void ToggleFollow()
    {
        using var ctx = MakeContext();
        var summary = Payload(9, 1).Summary;
        Assert.False(WorkPersistence.IsFollowed(9, ctx));

        Assert.True(WorkPersistence.ToggleFollow(summary, ctx));
        Assert.True(WorkPersistence.IsFollowed(9, ctx));

        Assert.False(WorkPersistence.ToggleFollow(summary, ctx));
        Assert.False(WorkPersistence.IsFollowed(9, ctx));
    }

    [Fact]
    public void RecordViewInsertsBumpsAndTrims()
    {
        using var ctx = MakeContext();
        // First view inserts.
        WorkPersistence.RecordView(Payload(1, 1).Summary, ctx);
        WorkPersistence.RecordView(Payload(2, 1).Summary, ctx);
        Assert.Equal(2, ctx.Count<RecentlyViewed>());

        // Re-viewing id 1 bumps it to the front without duplicating.
        WorkPersistence.RecordView(Payload(1, 1).Summary, ctx);
        var ordered = ctx.RecentlyViewedNewestFirst();
        Assert.Equal(2, ordered.Count);
        Assert.Equal(1, ordered[0].Ao3Id);

        // Trims to the newest `limit`.
        for (var id = 100; id < 110; id++) WorkPersistence.RecordView(Payload(id, 1).Summary, ctx, limit: 3);
        Assert.Equal(3, ctx.Count<RecentlyViewed>());
    }

    [Fact]
    public void RecordViewKeepsStoryDetailsForTheRow()
    {
        using var ctx = MakeContext();
        var summary = Payload(7, 3).Summary;
        WorkPersistence.RecordView(summary, ctx);
        var entry = Assert.Single(ctx.All<RecentlyViewed>());
        Assert.True(entry.HasDetails);
        Assert.Equal(summary, entry.ToSummary());

        // An entry recorded before details were kept shows what it has.
        var legacy = new RecentlyViewed(8, "Old", "A", "F");
        Assert.False(legacy.HasDetails);
        Assert.Equal(["F"], legacy.ToSummary().Fandoms);
        Assert.Equal(0, legacy.ToSummary().WordCount);
    }

    [Fact]
    public void ReadingProgressRoundTrips()
    {
        using var ctx = MakeContext();
        Assert.Null(ReadingProgressStore.Load(42, ctx));

        ReadingProgressStore.Save(42, chapter: 5, paragraph: 12, title: "T", author: "A", ctx);
        var a = ReadingProgressStore.Load(42, ctx);
        Assert.Equal(5, a?.Chapter);
        Assert.Equal(12, a?.Paragraph);

        // Saving again updates in place (no duplicate row).
        ReadingProgressStore.Save(42, chapter: 6, paragraph: 0, title: "T", author: "A", ctx);
        Assert.Equal(6, ReadingProgressStore.Load(42, ctx)?.Chapter);
        Assert.Equal(1, ctx.Count<ReadingProgress>());
    }

    // #160, #337: chapter 20 read on another device, this one last saw chapter 12.
    // The reader opens at 20, and closing it without moving keeps 20 as this PC's
    // own place, stamped with the synced entry's date (never now), so the Library
    // row shows it and a later open finds it once the synced entry is for another
    // story.
    [Fact]
    public void OpeningWithFresherSyncedProgress_KeepsItLocallyWithTheSyncedDate()
    {
        using var ctx = MakeContext();
        var work = WorkPersistence.Upsert(Payload(42, 24), ctx);
        ReadingProgressStore.Save(42, chapter: 12, paragraph: 4, title: "T", author: "A", ctx);
        var savedAt = ctx.GetReadingProgress(42)!.UpdatedAt;
        var syncedAt = savedAt.AddMinutes(1);
        var synced = new WidgetStoryProgress(42, "T", "A", 0.8, 20, 7, syncedAt);

        var opened = ReadingProgressStore.LoadForOpening(42, ctx, synced);
        Assert.Equal(new ReadingAnchor(20, 7), opened);

        // What the reader's close does: save its place unless it never moved.
        var gate = new OpenedAnchorGate(opened);
        if (gate.AllowsSave(opened!.Value))
            ReadingProgressStore.Save(42, opened.Value.Chapter, opened.Value.Paragraph, "T", "A", ctx);

        Assert.Equal(1, ctx.Count<ReadingProgress>());
        var after = ctx.GetReadingProgress(42)!;
        Assert.Equal((20, 7), (after.ChapterIndex, after.ParagraphIndex));
        Assert.Equal(syncedAt, after.UpdatedAt);
        Assert.Equal(20, work.LastReadChapter);
        Assert.Equal(0.8, work.LastReadProgress);
        Assert.Equal(syncedAt, work.LastReadAt);

        // The other device moves on to another story: this one still opens at 20.
        var otherStory = new WidgetStoryProgress(7, "U", "B", 0.1, 2, 0, syncedAt.AddMinutes(1));
        Assert.Equal(new ReadingAnchor(20, 7), ReadingProgressStore.LoadForOpening(42, ctx, otherStory));
        Assert.Equal(new ReadingAnchor(20, 7), ReadingProgressStore.LoadForOpening(42, ctx, null));
        Assert.Equal(syncedAt, ctx.GetReadingProgress(42)!.UpdatedAt);
    }

    // Never read here: the synced place becomes this PC's record, with its date.
    [Fact]
    public void OpeningAtSyncedPlaceWithNoLocalProgress_RecordsIt()
    {
        using var ctx = MakeContext();
        var syncedAt = DateTimeOffset.FromUnixTimeSeconds(1_700_000_000);
        var synced = new WidgetStoryProgress(42, "T", "A", 0.3, 3, 2, syncedAt);
        Assert.Equal(new ReadingAnchor(3, 2), ReadingProgressStore.LoadForOpening(42, ctx, synced));
        var rec = ctx.GetReadingProgress(42)!;
        Assert.Equal((3, 2), (rec.ChapterIndex, rec.ParagraphIndex));
        Assert.Equal(syncedAt, rec.UpdatedAt);
        Assert.Equal(new ReadingAnchor(3, 2), ReadingProgressStore.LoadForOpening(42, ctx, null));

        // An undated entry still opens, but has no date of its own to keep.
        using var undated = MakeContext();
        Assert.Equal(new ReadingAnchor(3, 2), ReadingProgressStore.LoadForOpening(42, undated, synced with { UpdatedAt = null }));
        Assert.Null(undated.GetReadingProgress(42));
    }

    [Fact]
    public void OpeningWithOwnSyncedEntry_UsesLocalProgress()
    {
        using var ctx = MakeContext();
        ReadingProgressStore.Save(42, chapter: 12, paragraph: 4, title: "T", author: "A", ctx);
        var savedAt = ctx.GetReadingProgress(42)!.UpdatedAt;
        // A save on this device stamps the synced entry with the same date.
        var own = new WidgetStoryProgress(42, "T", "A", 0.5, 12, 4, savedAt);
        Assert.Equal(new ReadingAnchor(12, 4), ReadingProgressStore.LoadForOpening(42, ctx, own));
        var older = own with { Chapter = 3, UpdatedAt = savedAt.AddMinutes(-1) };
        Assert.Equal(new ReadingAnchor(12, 4), ReadingProgressStore.LoadForOpening(42, ctx, older));
        var otherWork = own with { Id = 7, Chapter = 30, UpdatedAt = savedAt.AddMinutes(1) };
        Assert.Equal(new ReadingAnchor(12, 4), ReadingProgressStore.LoadForOpening(42, ctx, otherWork));
        Assert.Equal(savedAt, ctx.GetReadingProgress(42)!.UpdatedAt);
    }

    // MARK: - Reading stats

    private static DateTimeOffset Day(int year, int month, int dayOfMonth) =>
        ReadingStatsAggregator.StartOfDay(new DateTime(year, month, dayOfMonth), TimeZoneInfo.Local);

    [Fact]
    public void ReadingStatsStore_AccumulatesAndBucketsByDay()
    {
        using var ctx = MakeContext();
        var d1 = Day(2026, 6, 15);
        var d2 = Day(2026, 6, 16);

        ReadingStatsStore.Record(7, "T", "A", ["Fandom X"], ["M/M"], ["A/B"], "Teen", 5000, 600, ctx, progress: 0.3, date: d1);
        // Second read, same work, same day → accrues onto the one bucket.
        ReadingStatsStore.Record(7, "T", "A", ["Fandom X"], ["M/M"], ["A/B"], "Teen", 5000, 300, ctx, progress: 0.8, date: d1);
        // Same work read on a new day → new day bucket, same row. Progress went
        // backward this read (re-skim); the stored max must not regress.
        ReadingStatsStore.Record(7, "T", "A", [], [], [], "", 0, 120, ctx, progress: 0.5, date: d2);

        var rows = ctx.All<ReadingStat>();
        Assert.Single(rows);
        var row = rows[0];
        Assert.Equal(1020, row.TotalSeconds, 3);
        Assert.Equal(900, row.DaySeconds.GetValueOrDefault(ReadingStatsAggregator.DayKey(d1)), 3);
        Assert.Equal(120, row.DaySeconds.GetValueOrDefault(ReadingStatsAggregator.DayKey(d2)), 3);
        // Empty metadata on the later read must not wipe the snapshot.
        Assert.Equal(["Fandom X"], row.Fandoms);
        Assert.Equal(5000, row.WordCount);
        // Progress is the furthest reached (0.8), never a later lower value.
        Assert.Equal(0.8, row.MaxProgress, 3);
    }

    [Fact]
    public void ReadingStatsAggregator_WordsFollowProgressAndStoriesCountFinished()
    {
        var d = Day(2026, 6, 10);
        var key = ReadingStatsAggregator.DayKey(d);
        ReadingStatSnapshot Snap(int id, int words, double progress, bool complete = false) =>
            new(id, "", "A", [], [], [], "", words, d, d, 60, new Dictionary<string, double> { [key] = 60 }, progress, complete);
        ReadingStatSnapshot[] snaps =
        [
            Snap(1, 10_000, 1.0, complete: true), // finished → 10k words
            Snap(2, 10_000, 0.25),              // a quarter read → 2.5k words, not finished
            Snap(3, 4_000, 0.96, complete: true), // complete work at 96% → finished
            Snap(4, 2_000, 1.0),                // caught up on a work in progress (#171)
        ];
        var all = ReadingStatsAggregator.Summarize(snaps, null);
        // Words read tracks progress, not full length: 10000 + 2500 + 3840 + 2000.
        Assert.Equal(18_340, all.TotalWords);
        // Only the two finished works count as stories read; the caught-up
        // work in progress doesn't.
        Assert.Equal(2, all.StoriesRead);
        Assert.True(snaps[0].IsFinished);
        Assert.False(snaps[3].IsFinished);
        Assert.Equal(ReadingCompletionKind.CaughtUp, snaps[3].Completion);
    }

    // MARK: Yearly reading goal (RM-011)

    private static DateTimeOffset Utc(int year, int month, int dayOfMonth, int hour = 0) =>
        new(year, month, dayOfMonth, hour, 0, 0, TimeSpan.Zero);

    [Fact]
    public void GoalProgress_AtYearStartIsOnPace()
    {
        var p = ReadingStatsAggregator.GoalProgress(0, 52, Utc(2026, 1, 1, hour: 1), TimeZoneInfo.Utc);
        Assert.NotNull(p);
        Assert.Equal(0, p.Expected);
        Assert.Equal(0, p.Ahead);
        Assert.Equal(0, p.Fraction, 4);
        Assert.False(p.IsComplete);
        Assert.Equal("On pace", p.PaceLabel);
    }

    [Fact]
    public void GoalProgress_MidYearReportsAheadAndBehind()
    {
        // July 2 2026 00:00 UTC is 182 of 365 days in: an even pace of 24 a
        // year expects 11 (11.97 rounded down).
        var mid = Utc(2026, 7, 2);
        var onPace = ReadingStatsAggregator.GoalProgress(11, 24, mid, TimeZoneInfo.Utc);
        Assert.NotNull(onPace);
        Assert.Equal(11, onPace.Expected);
        Assert.Equal("On pace", onPace.PaceLabel);
        Assert.Equal(11.0 / 24.0, onPace.Fraction, 4);

        var ahead = ReadingStatsAggregator.GoalProgress(14, 24, mid, TimeZoneInfo.Utc);
        Assert.NotNull(ahead);
        Assert.Equal(3, ahead.Ahead);
        Assert.Equal("3 ahead", ahead.PaceLabel);

        var behind = ReadingStatsAggregator.GoalProgress(9, 24, mid, TimeZoneInfo.Utc);
        Assert.NotNull(behind);
        Assert.Equal(-2, behind.Ahead);
        Assert.Equal("2 behind", behind.PaceLabel);
    }

    [Fact]
    public void GoalProgress_PastTheGoalIsCompleteWithAFullRing()
    {
        var p = ReadingStatsAggregator.GoalProgress(30, 20, Utc(2026, 9, 1), TimeZoneInfo.Utc);
        Assert.NotNull(p);
        Assert.True(p.IsComplete);
        Assert.Equal(1, p.Fraction, 4);
        Assert.Equal("Goal reached", p.PaceLabel);
    }

    [Fact]
    public void GoalProgress_ZeroGoalIsHidden()
    {
        Assert.Null(ReadingStatsAggregator.GoalProgress(5, 0, Utc(2026, 6, 1), TimeZoneInfo.Utc));
        Assert.Null(ReadingStatsAggregator.GoalProgress(5, -3, Utc(2026, 6, 1), TimeZoneInfo.Utc));
    }

    [Fact]
    public void Backfill_SeedsZeroTimeStatsFromHistory()
    {
        using var ctx = MakeContext();
        var read = Day(2026, 5, 10);

        // A saved work the user finished (metadata + saved progress available)…
        var work = new Work(11, "Saved Read", "Alice", categories: ["M/M"], fandoms: ["Fandom X"],
                            relationships: ["A/B"], wordCount: 4000)
        {
            IsComplete = true,
            LastReadAt = read,
            LastReadProgress = 1.0,
        };
        ctx.Insert(work);
        ctx.Insert(new ReadingProgress(11, chapterIndex: 3, title: "Saved Read", author: "Alice", updatedAt: read));
        // …and a work read but never saved (progress only, no metadata/progress).
        ctx.Insert(new ReadingProgress(22, chapterIndex: 1, title: "Unsaved Read", author: "Bob", updatedAt: read));

        Assert.Equal(2, ReadingStatsBackfill.Backfill(ctx));

        var stats = ctx.All<ReadingStat>().OrderBy(s => s.Ao3Id).ToList();
        Assert.Equal([11, 22], stats.Select(s => s.Ao3Id));

        var saved = stats[0];
        Assert.Equal("Saved Read", saved.Title);
        Assert.Equal(["Fandom X"], saved.Fandoms);
        Assert.Equal(4000, saved.WordCount);
        // Progress carried over from the saved reading position.
        Assert.Equal(1.0, saved.MaxProgress, 3);
        // Time stays honest at zero, but a zero day bucket dates the read.
        Assert.Equal(0, saved.TotalSeconds, 3);
        Assert.Equal(0, saved.DaySeconds[ReadingStatsAggregator.DayKey(read)]);

        var snaps = stats.Select(s => s.Snapshot).ToList();
        var all = ReadingStatsAggregator.Summarize(snaps, null);
        // Only the finished work counts as a story read; words follow progress.
        Assert.Equal(1, all.StoriesRead);
        Assert.Equal(4000, all.TotalWords);
        Assert.Equal(0, all.TotalSeconds, 3);

        // Backfilled works still appear in the period containing their read day
        // (the yearly-wrap path), even with zero recorded time.
        var may = DateSpan.Of(StatsCalendarUnit.Month, read);
        var month = ReadingStatsAggregator.Summarize(snaps, may);
        Assert.Equal(1, month.StoriesRead);
        Assert.Equal("Fandom X", month.TopFandoms.FirstOrDefault().Name);
    }

    [Fact]
    public void Backfill_SkipsWorksThatAlreadyHaveStats()
    {
        using var ctx = MakeContext();
        var d = Day(2026, 4, 1);
        // A real, timed stat already exists for this work…
        ReadingStatsStore.Record(11, "T", "Alice", ["Fandom X"], [], [], "Teen", 4000, 600, ctx, date: d);
        // …and there's also reading history for it.
        ctx.Insert(new ReadingProgress(11, chapterIndex: 2, title: "T", author: "Alice"));

        Assert.Equal(0, ReadingStatsBackfill.Backfill(ctx));
        var rows = ctx.All<ReadingStat>();
        Assert.Single(rows);
        // The real recorded time must be left untouched.
        Assert.Equal(600, rows[0].TotalSeconds, 3);
    }

    [Fact]
    public void Backfill_EnrichesExistingRowMissingProgress()
    {
        using var ctx = MakeContext();
        var read = Day(2026, 3, 20);
        // A stat row created before progress was tracked: real time, but
        // MaxProgress defaulted to 0 — so it'd wrongly show 0 words / 0 stories.
        ReadingStatsStore.Record(11, "T", "Alice", ["Fandom X"], [], [], "Teen", 8000, 1800, ctx, date: read);
        Assert.Equal(0, ctx.All<ReadingStat>()[0].MaxProgress);

        // The reading progress the user already has: finished this work.
        ctx.Insert(new Work(11, "T", "Alice", wordCount: 8000) { IsComplete = true, LastReadAt = read, LastReadProgress = 1.0 });
        ctx.Insert(new ReadingProgress(11, chapterIndex: 1, title: "T", author: "Alice", updatedAt: read));

        // Enrichment inserts no new row but fills in the missing progress…
        Assert.Equal(0, ReadingStatsBackfill.Backfill(ctx));
        var row = Assert.Single(ctx.All<ReadingStat>());
        Assert.Equal(1.0, row.MaxProgress, 3);
        Assert.Equal(1800, row.TotalSeconds, 3); // time untouched
        // …so it now counts as a finished story with its full words read.
        var all = ReadingStatsAggregator.Summarize([row.Snapshot], null);
        Assert.Equal(1, all.StoriesRead);
        Assert.Equal(8000, all.TotalWords);
    }

    [Fact]
    public void Backfill_RunIfNeededIsOneTime()
    {
        using var ctx = MakeContext();
        var defaults = new InMemoryKeyValueStore();
        ctx.Insert(new ReadingProgress(11, chapterIndex: 1, title: "One", author: "A"));

        ReadingStatsBackfill.RunIfNeeded(ctx, defaults);
        Assert.Equal(1, ctx.Count<ReadingStat>());

        // New history arrives after the one-shot pass; RunIfNeeded is now a no-op.
        ctx.Insert(new ReadingProgress(22, chapterIndex: 1, title: "Two", author: "B"));
        ReadingStatsBackfill.RunIfNeeded(ctx, defaults);
        Assert.Equal(1, ctx.Count<ReadingStat>());
    }

    [Fact]
    public void Backfill_WaitsWhileReadingStatsAreOff()
    {
        using var ctx = MakeContext();
        var defaults = new InMemoryKeyValueStore();
        defaults.SetBool(ReadingStatsSetting.Key, false);
        ctx.Insert(new ReadingProgress(11, chapterIndex: 1, title: "One", author: "A"));

        ReadingStatsBackfill.RunIfNeeded(ctx, defaults);
        Assert.Equal(0, ctx.Count<ReadingStat>());
        Assert.False(defaults.GetBool(ReadingStatsBackfill.BackfilledKey));

        defaults.SetBool(ReadingStatsSetting.Key, true);
        ReadingStatsBackfill.RunIfNeeded(ctx, defaults);
        Assert.Equal(1, ctx.Count<ReadingStat>());
    }

    [Fact]
    public void ReadingStatsAggregator_SummarizeByPeriod()
    {
        string Key(DateTimeOffset d) => ReadingStatsAggregator.DayKey(d);
        ReadingStatSnapshot[] snaps =
        [
            new(1, "", "Alice", ["HP", "Naruto"], ["M/M"], ["A/B"], "Teen", 1000,
                Day(2026, 6, 15), Day(2026, 6, 15), 600,
                new Dictionary<string, double> { [Key(Day(2026, 6, 15))] = 600 }, MaxProgress: 1.0, WorkIsComplete: true),
            new(2, "", "Alice", ["HP"], ["F/M"], ["C/D"], "Mature", 2000,
                Day(2025, 3, 2), Day(2025, 3, 2), 1200,
                new Dictionary<string, double> { [Key(Day(2025, 3, 2))] = 1200 }, MaxProgress: 1.0, WorkIsComplete: true),
        ];

        // All-time.
        var all = ReadingStatsAggregator.Summarize(snaps, null);
        Assert.Equal(2, all.StoriesRead);
        Assert.Equal(1800, all.TotalSeconds, 3);
        Assert.Equal(3000, all.TotalWords);
        Assert.Equal("HP", all.TopFandoms[0].Name);
        Assert.Equal(2, all.TopFandoms[0].Count);
        Assert.Equal("Alice", all.TopAuthors[0].Name);

        // June 2026 (month) → only the first work.
        var june = DateSpan.Of(StatsCalendarUnit.Month, Day(2026, 6, 15));
        var month = ReadingStatsAggregator.Summarize(snaps, june);
        Assert.Equal(1, month.StoriesRead);
        Assert.Equal(600, month.TotalSeconds, 3);
        Assert.Equal(1000, month.TotalWords);

        // 2025 (year) → only the second work.
        var year2025 = DateSpan.Of(StatsCalendarUnit.Year, Day(2025, 3, 2));
        var year = ReadingStatsAggregator.Summarize(snaps, year2025);
        Assert.Equal(1, year.StoriesRead);
        Assert.Equal(1200, year.TotalSeconds, 3);

        // A period with no reads is empty.
        var june2024 = DateSpan.Of(StatsCalendarUnit.Month, Day(2024, 6, 15));
        Assert.Equal(ReadingStatsSummary.Empty, ReadingStatsAggregator.Summarize(snaps, june2024));

        // Data range spans the earliest to latest reading day.
        var range = ReadingStatsAggregator.DataDateRange(snaps);
        Assert.Equal(Day(2025, 3, 2), range?.Lower);
        Assert.Equal(Day(2026, 6, 15), range?.Upper);

        Assert.Equal(ReadingStatsSummary.Empty, ReadingStatsAggregator.Summarize([], null));
    }

    [Fact]
    public void ReadingStatsAggregator_RankOrdersByCountThenName()
    {
        var ranked = ReadingStatsAggregator.Rank(["B", "A", "A", "B", "C", "B", " "], topCount: 2);
        Assert.Equal(["B", "A"], ranked.Select(r => r.Name));
        Assert.Equal(3, ranked[0].Count);
        // Whitespace-only names are ignored.
        Assert.DoesNotContain(ranked, r => r.Name.Trim().Length == 0);
    }

    [Fact]
    public void StatsFormatting()
    {
        Assert.Equal("0m", StatsFormat.FormatDuration(0));
        Assert.Equal("<1m", StatsFormat.FormatDuration(30));
        Assert.Equal("45m", StatsFormat.FormatDuration(45 * 60));
        Assert.Equal("1h", StatsFormat.FormatDuration(3600));
        Assert.Equal("1h 34m", StatsFormat.FormatDuration(3600 + 34 * 60));
        // Compact branches are culture-independent (the <10K branch uses a
        // grouping separator that varies by culture, so it isn't asserted here).
        Assert.Equal("12K", StatsFormat.FormatWords(12_000));
        Assert.Equal("2.5M", StatsFormat.FormatWords(2_500_000));
    }

    /// <summary>Settings ride in the backup and are restored where this device
    /// has none, with reader profiles going through the merge hook (the real
    /// merge is ReaderProfile's, tested with that port) rather than a plain
    /// overwrite. A setting this device has is its own and stays (#133).</summary>
    [Fact]
    public async Task SyncRestoresSettings()
    {
        using var ctx = MakeContext();
        var path = MakeTempBackupPath();
        var defaults = new InMemoryKeyValueStore();
        var published = new List<string>();
        var sync = MakeSync(path, defaults);
        sync.MergeReaderProfiles = (local, incoming) => $"{local}+{incoming}";
        sync.PublishReaderProfiles = published.Add;

        // 1. Settings on this device.
        defaults.SetString("reader.theme", "sepia");
        defaults.SetString("reader.fontFamily", "rounded");
        defaults.SetString("reader.width", "wide");
        defaults.SetDouble("reader.fontSizePt", 22.0);
        defaults.SetBool("content.filterMatureExplicit", true);
        // Device-specific settings.
        defaults.SetString("reader.theme.windows", "dracula");
        defaults.SetString("reader.activeProfile.windows", "compact");
        defaults.SetDouble("reader.fontSizePt.windows", 18.0);
        defaults.SetString("reader.profiles", "[Mac]");

        // 2. Back up.
        sync.Backup(ctx);

        // 3. Reset settings, all but the text size.
        foreach (var key in new[] { "reader.theme", "reader.fontFamily", "reader.width", "reader.fontSizePt",
                                    "content.filterMatureExplicit", "reader.theme.windows", "reader.activeProfile.windows" })
            defaults.Remove(key);
        defaults.SetDouble("reader.fontSizePt.windows", 15.0);
        defaults.SetString("reader.profiles", "[iPhone]");
        Assert.Null(defaults.GetString("reader.theme"));
        Assert.Null(defaults.GetString("reader.theme.windows"));

        // 4. Restore.
        Assert.True(await sync.RestoreAsync(ctx));

        // 5. Verify.
        Assert.Equal("sepia", defaults.GetString("reader.theme"));
        Assert.Equal("rounded", defaults.GetString("reader.fontFamily"));
        Assert.Equal("wide", defaults.GetString("reader.width"));
        Assert.Equal(22.0, defaults.GetDouble("reader.fontSizePt"));
        Assert.True(defaults.GetBool("content.filterMatureExplicit"));
        Assert.Equal("dracula", defaults.GetString("reader.theme.windows"));
        Assert.Equal("compact", defaults.GetString("reader.activeProfile.windows"));
        Assert.Equal(15.0, defaults.GetDouble("reader.fontSizePt.windows"));
        // Profiles merged (local + incoming), stored and published.
        Assert.Equal("[iPhone]+[Mac]", defaults.GetString("reader.profiles"));
        Assert.Equal(["[iPhone]+[Mac]"], published);
    }

    // MARK: - Per-device settings across devices (#133)

    private static SettingsBackup SettingsFrom(string json) =>
        LibraryBackupJson.Decode($$"""{"works":[],"bookmarks":[],"subscriptions":[],"searches":[],"progress":[],"filters":[],"hidden":[],"settings":{{json}},"timestamp":"2026-01-01T00:00:00Z"}""").Settings!;

    [Fact]
    public void SettingsKeysKnowTheirDevice()
    {
        Assert.Equal(ReaderDevice.Pad, SettingsBackup.DeviceOf("fontSizePtPad"));
        Assert.Equal(ReaderDevice.Phone, SettingsBackup.DeviceOf("activeProfilePhone"));
        Assert.Equal(ReaderDevice.Mac, SettingsBackup.DeviceOf("boldTextMac"));
        Assert.Equal(ReaderDevice.Windows, SettingsBackup.DeviceOf("themeWindows"));
        foreach (var shared in new[] { "theme", "ttsVoiceId", "filterMatureExplicit", "ageConfirmed", "activeProfile", "profiles" })
            Assert.Null(SettingsBackup.DeviceOf(shared));
        // A per-device field's settings key carries the same device; a shared one none.
        var suffixes = Enum.GetValues<ReaderDevice>().Select(d => d.KeySuffix()).ToList();
        foreach (var field in SettingsBackup.Fields)
        {
            if (SettingsBackup.DeviceOf(field.JsonKey) is { } device)
                Assert.EndsWith(device.KeySuffix(), field.DefaultsKey);
            else
                Assert.DoesNotContain(suffixes, s => field.DefaultsKey.EndsWith(s, StringComparison.Ordinal));
        }
    }

    [Fact]
    public void SettingsMergeKeepsTheFilesValuesForOtherDevices()
    {
        var cloud = SettingsFrom("""{"fontSizePtPad":16,"themePad":"night","themeMac":"sepia","ttsRate":0.4}""");
        // This PC holds stale copies of the iPad's keys from an earlier restore.
        var local = SettingsFrom("""{"fontSizePtPad":14,"themePad":"day","boldTextPad":true,"fontSizePtWindows":20,"ttsRate":0.6}""");

        var merged = SettingsBackup.Merged(local, cloud, ReaderDevice.Windows)!;
        Assert.Equal(16, merged.GetDouble("fontSizePtPad"));
        Assert.Equal("night", merged.GetString("themePad"));
        Assert.Equal("sepia", merged.GetString("themeMac"));
        Assert.Null(merged.GetBool("boldTextPad")); // another device's keys only ever come from the file
        Assert.Equal(20, merged.GetDouble("fontSizePtWindows")); // this device's own key wins
        Assert.Equal(0.6, merged.GetDouble("ttsRate")); // a shared key takes this device's value
        Assert.Null(SettingsBackup.Merged(null, null, ReaderDevice.Windows));
        Assert.Equal("night", SettingsBackup.Merged(null, cloud, ReaderDevice.Windows)!.GetString("themePad"));
        // With no file yet, only this device's own and shared keys are written.
        var first = SettingsBackup.Merged(local, null, ReaderDevice.Windows)!;
        Assert.Null(first.GetDouble("fontSizePtPad"));
        Assert.Equal(20, first.GetDouble("fontSizePtWindows"));
    }

    [Fact]
    public async Task RestoreNeverTakesAnotherDevicesSettings()
    {
        using var ctx = MakeContext();
        var path = MakeTempBackupPath();
        File.WriteAllText(path, """{"works":[],"bookmarks":[],"subscriptions":[],"searches":[],"progress":[],"filters":[],"hidden":[],"settings":{"fontSizePtPad":16,"activeProfilePad":"Couch","fontSizePtWindows":19,"filterMatureExplicit":true},"timestamp":"2026-01-01T00:00:00Z"}""");
        var defaults = new InMemoryKeyValueStore();
        Assert.True(await MakeSync(path, defaults).RestoreAsync(ctx));

        Assert.Equal(19, defaults.GetDouble("reader.fontSizePt.windows"));
        Assert.True(defaults.GetBool("content.filterMatureExplicit"));
        Assert.False(defaults.Contains("reader.fontSizePt.pad"));
        Assert.False(defaults.Contains("reader.activeProfile.pad"));
    }

    /// <summary>The issue's example, with this PC as device A: it sets 19 pt and
    /// turns the filter on, then backs up. A Mac holding stale copies (17 pt and
    /// the filter off, from an earlier restore) backs up over the same file.
    /// The PC's next restore keeps 19 and the filter, and the file still says 19.</summary>
    [Fact]
    public async Task ANewerSettingOnOneDeviceSurvivesAnotherDevicesBackupAndRestore()
    {
        using var ctx = MakeContext();
        var path = MakeTempBackupPath();
        var pc = new InMemoryKeyValueStore();
        var sync = MakeSync(path, pc);
        pc.SetDouble("reader.fontSizePt.windows", 19);
        pc.SetBool("content.filterMatureExplicit", true);
        pc.SetString("reader.activeProfile.windows", "Desk");
        Assert.Equal(BackupOutcome.Written, sync.Backup(ctx));

        var mac = DecodeBackup(path) with
        {
            Settings = SettingsFrom("""{"fontSizePtWindows":17,"activeProfileWindows":"Default","filterMatureExplicit":false,"fontSizePtMac":21}"""),
        };
        var file = LibrarySyncManager.MergedBackup(mac, DecodeBackup(path), ReaderDevice.Mac);
        var settings = file.Settings!;
        Assert.Equal(19, settings.GetDouble("fontSizePtWindows"));
        Assert.Equal("Desk", settings.GetString("activeProfileWindows"));
        Assert.Equal(21, settings.GetDouble("fontSizePtMac"));
        File.WriteAllBytes(path, LibraryBackupJson.Encode(file));

        Assert.True(await sync.RestoreAsync(ctx));
        Assert.Equal(19, pc.GetDouble("reader.fontSizePt.windows"));
        Assert.True(pc.GetBool("content.filterMatureExplicit"));
        Assert.Equal("Desk", pc.GetString("reader.activeProfile.windows"));
        Assert.False(pc.Contains("reader.fontSizePt.mac"));
    }

    // MARK: - Backup/restore merge rules

    private static LibraryBackup DecodeBackup(string path) => LibraryBackupJson.Decode(File.ReadAllBytes(path));

    /// <summary>A device holding only part of the library must union with the
    /// backup, not overwrite it (the "laptop with 5 works clobbers the phone's
    /// 50" data-loss scenario).</summary>
    [Fact]
    public void BackupUnionsWithExistingCloudBackup()
    {
        var path = MakeTempBackupPath();

        // The "phone": three works, backed up first.
        using var phone = MakeContext();
        for (var id = 1; id <= 3; id++) WorkPersistence.Upsert(Payload(id, 2), phone);
        MakeSync(path).Backup(phone);
        Assert.Equal(3, DecodeBackup(path).Works.Count);

        // The "PC": holds only work 4. Its backup must keep the other three.
        using var pc = MakeContext();
        WorkPersistence.Upsert(Payload(4, 1), pc);
        MakeSync(path).Backup(pc);

        Assert.Equal([1, 2, 3, 4], DecodeBackup(path).Works.Select(w => w.Ao3Id));
    }

    /// <summary>A backup file that's there but won't decode (truncated, or a
    /// newer app's format) is left alone: writing this library over it would
    /// drop every other device's records (#125).</summary>
    [Fact]
    public void BackupSkipsAnUnreadableBackupAndLeavesItUntouched()
    {
        var path = MakeTempBackupPath();
        _tempFiles.Add(LibrarySyncManager.PreviousBackupPath(path));
        using var store = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), store);

        foreach (var garbage in new[] { "", "not json", """{"works":[{"ao3Id":1}]""" })
        {
            File.WriteAllText(path, garbage);
            var sync = MakeSync(path);
            Assert.Equal(BackupOutcome.Unreadable, sync.Backup(store));
            Assert.Equal(garbage, File.ReadAllText(path));
            Assert.NotNull(sync.LastBackupError);
        }
        Assert.False(File.Exists(LibrarySyncManager.PreviousBackupPath(path)));
    }

    /// <summary>Each write keeps the file it replaces as library_backup.prev.json,
    /// and Clear removes both.</summary>
    [Fact]
    public void BackupKeepsThePreviousFileAndClearRemovesIt()
    {
        var path = MakeTempBackupPath();
        var prev = LibrarySyncManager.PreviousBackupPath(path);
        _tempFiles.Add(prev);
        using var store = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), store);
        var sync = MakeSync(path);

        sync.Backup(store);
        Assert.False(File.Exists(prev));
        var first = File.ReadAllBytes(path);

        WorkPersistence.Upsert(Payload(2, 1), store);
        sync.Backup(store);
        Assert.Equal(first, File.ReadAllBytes(prev));
        Assert.Equal([1, 2], DecodeBackup(path).Works.Select(w => w.Ao3Id));

        Assert.Equal(ClearOutcome.Cleared, sync.Clear());
        Assert.False(File.Exists(path));
        Assert.False(File.Exists(prev));
    }

    /// <summary>Every backup, automatic ones included, keeps its outcome so
    /// Sync settings can say quietly when they keep failing (#136).</summary>
    [Fact]
    public void BackupKeepsItsOutcomeForSyncSettings()
    {
        var path = MakeTempBackupPath();
        _tempFiles.Add(LibrarySyncManager.PreviousBackupPath(path));
        using var store = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), store);
        var sync = MakeSync(path);
        Assert.Null(sync.LastBackupOutcome);
        Assert.Null(sync.BackupProblem);

        File.WriteAllText(path, "not json");
        sync.Backup(store);
        Assert.Equal(BackupOutcome.Unreadable, sync.LastBackupOutcome);
        Assert.Contains(sync.LastBackupError!, sync.BackupProblem);

        File.Delete(path);
        sync.Backup(store);
        Assert.Equal(BackupOutcome.Written, sync.LastBackupOutcome);
        Assert.Null(sync.BackupProblem);

        Assert.Null(BackupOutcomeText.Problem(BackupOutcome.Written, null));
        Assert.Null(BackupOutcomeText.Problem(BackupOutcome.Unchanged, null));
        foreach (var outcome in Enum.GetValues<BackupOutcome>().Where(o => o is not (BackupOutcome.Written or BackupOutcome.Unchanged)))
            Assert.False(string.IsNullOrEmpty(BackupOutcomeText.Problem(outcome, null)));
    }

    /// <summary>A queued (automatic) backup that fails records that too.</summary>
    [Fact]
    public async Task QueuedBackupKeepsItsOutcome()
    {
        var path = MakeTempBackupPath();
        File.WriteAllText(path, "not json");
        using var store = MakeContext();
        var settings = new InMemoryKeyValueStore();
        settings.SetBool(LibrarySyncManager.SyncEnabledKey, true);
        var sync = MakeSync(path, settings);
        sync.BackupDebounce = TimeSpan.Zero;
        sync.QueueBackup(store);
        for (var i = 0; i < 100 && sync.LastBackupOutcome is null; i++) await Task.Delay(20);
        Assert.Equal(BackupOutcome.Unreadable, sync.LastBackupOutcome);
        Assert.NotNull(sync.BackupProblem);
    }

    /// <summary>Clear says what really happened, and a clear forgets the
    /// failure the deleted file caused (#136).</summary>
    [Fact]
    public void ClearSaysWhatHappened()
    {
        Assert.Equal(ClearOutcome.NoFolder, new LibrarySyncManager(new InMemoryKeyValueStore()).Clear());

        var path = MakeTempBackupPath();
        var sync = MakeSync(path);
        Assert.Equal(ClearOutcome.NothingToClear, sync.Clear());

        var placeholder = Path.Combine(Path.GetDirectoryName(path)!, $".{Path.GetFileName(path)}.icloud");
        _tempFiles.Add(placeholder);
        File.WriteAllText(placeholder, "");
        Assert.Equal(ClearOutcome.NotDownloaded, sync.Clear());
        Assert.True(File.Exists(placeholder));
        File.Delete(placeholder);

        using var store = MakeContext();
        File.WriteAllText(path, "not json");
        sync.Backup(store);
        Assert.NotNull(sync.BackupProblem);
        Assert.Equal(ClearOutcome.Cleared, sync.Clear());
        Assert.False(File.Exists(path));
        Assert.Null(sync.LastBackupOutcome);
        Assert.Null(sync.BackupProblem);
    }

    /// <summary>The Apple app writes fields this one doesn't know (notes and
    /// personal tags, newer settings, whatever comes later). A PC backup that
    /// merges with its file keeps them, while the PC's own values still win
    /// where it has them (#126).</summary>
    [Fact]
    public void BackupKeepsKeysOnlyTheOtherAppKnows()
    {
        var path = MakeTempBackupPath();
        File.WriteAllText(path, """
            {"works":[{"ao3Id":1,"title":"Mac Title","authorName":"A","authorUsername":"","summary":"","rating":"Not Rated","warnings":[],"categories":[],"fandoms":[],"characters":[],"relationships":[],"freeforms":[],"language":"en","wordCount":0,"chapterCount":1,"kudos":0,"hits":0,"bookmarksCount":0,"commentsCount":0,"isComplete":false,"savedAt":"2026-01-01T00:00:00Z","isFollowed":false,"note":"Reread before the sequel","personalTags":["comfort","reread"],"notesUpdatedAt":"2026-06-01T00:00:00Z","chapters":[{"index":1,"title":"Ch","bodyHTML":"<p>x<\/p>","futureChapterField":7}]},
              {"ao3Id":2,"title":"Mac Only","authorName":"B","authorUsername":"","summary":"","rating":"Not Rated","warnings":[],"categories":[],"fandoms":[],"characters":[],"relationships":[],"freeforms":[],"language":"en","wordCount":0,"chapterCount":1,"kudos":0,"hits":0,"bookmarksCount":0,"commentsCount":0,"isComplete":false,"savedAt":"2026-01-01T00:00:00Z","isFollowed":false,"note":"Mac-only note","chapters":[]}],
             "bookmarks":[],"subscriptions":[],"searches":[],"progress":[],"filters":[],"hidden":[{"ao3Id":9,"title":"Nope","hiddenAt":"2026-01-01T00:00:00Z","futureReason":"spoilers"}],
             "settings":{"themePhone":"sepia","fontSizePtMac":18,"futureSetting":true,"theme":"night"},
             "futureList":[{"id":1}],"timestamp":"2026-01-01T00:00:00Z"}
            """);

        using var pc = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), pc); // "Test Work 1": the PC's title wins
        pc.Insert(new HiddenWork(9, "Nope", DateTimeOffset.UnixEpoch));
        pc.Save();
        var settings = new InMemoryKeyValueStore();
        settings.SetString("reader.theme", "dracula");
        Assert.Equal(BackupOutcome.Written, MakeSync(path, settings).Backup(pc));

        using var doc = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(path));
        var root = doc.RootElement;
        var works = root.GetProperty("works").EnumerateArray().ToList();
        var shared = works.Single(w => w.GetProperty("ao3Id").GetInt32() == 1);
        Assert.Equal("Test Work 1", shared.GetProperty("title").GetString());
        Assert.Equal("Reread before the sequel", shared.GetProperty("note").GetString());
        Assert.Equal(["comfort", "reread"], shared.GetProperty("personalTags").EnumerateArray().Select(t => t.GetString()));
        Assert.Equal("2026-06-01T00:00:00Z", shared.GetProperty("notesUpdatedAt").GetString());
        Assert.Equal(7, shared.GetProperty("chapters")[0].GetProperty("futureChapterField").GetInt32());
        Assert.Equal("Mac-only note", works.Single(w => w.GetProperty("ao3Id").GetInt32() == 2).GetProperty("note").GetString());
        Assert.Equal("spoilers", root.GetProperty("hidden")[0].GetProperty("futureReason").GetString());
        var merged = root.GetProperty("settings");
        Assert.Equal("dracula", merged.GetProperty("theme").GetString());
        Assert.Equal("sepia", merged.GetProperty("themePhone").GetString());
        Assert.Equal(18, merged.GetProperty("fontSizePtMac").GetInt32());
        Assert.True(merged.GetProperty("futureSetting").GetBoolean());
        Assert.Equal(1, root.GetProperty("futureList")[0].GetProperty("id").GetInt32());
        // And the file still reads back.
        Assert.Equal(2, DecodeBackup(path).Works.Count);
    }

    /// <summary>A backup that merges in another device's records puts them in
    /// the file, not in this library, so it must not stamp the file as applied
    /// here: the next launch sync still has to restore them (#124). The iPad's
    /// file can arrive dated after the PC's last write or, when it was written
    /// offline or by a device whose clock runs behind, before it.</summary>
    [Theory]
    [InlineData(5)]
    [InlineData(-60)]
    public async Task BackupAfterAnotherDeviceStillRestoresItsRecordsAtLaunch(int padFileOffsetSeconds)
    {
        var path = MakeTempBackupPath();

        // The PC backs up first and stamps the file it wrote.
        using var pc = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), pc);
        var pcSync = MakeSync(path);
        pcSync.Backup(pc);
        Assert.False(pcSync.CloudBackupHasUnappliedChanges);
        var pcStamp = pcSync.LastBackupDate!.Value;

        // The iPad saves five works and backs up later.
        using var pad = MakeContext();
        for (var id = 10; id <= 14; id++) WorkPersistence.Upsert(Payload(id, 1), pad);
        MakeSync(path).Backup(pad);
        File.SetLastWriteTimeUtc(path, pcStamp.UtcDateTime.AddSeconds(padFileOffsetSeconds));

        // Back on the PC (still open): starring something backs up again,
        // merging the iPad's works into the file but not into the PC's library.
        var starred = pc.GetWork(1)!;
        starred.IsStarred = true;
        pc.Save();
        Assert.Equal(BackupOutcome.Written, pcSync.Backup(pc));
        Assert.Equal(6, DecodeBackup(path).Works.Count);
        Assert.Single(pc.All<Work>());

        // So the PC's next launch still restores, and gets the iPad's works.
        Assert.True(pcSync.CloudBackupHasUnappliedChanges);
        Assert.True(await pcSync.RestoreAsync(pc));
        Assert.Equal([1, 10, 11, 12, 13, 14], pc.All<Work>().Select(w => w.Ao3Id).Order());
        Assert.False(pcSync.CloudBackupHasUnappliedChanges);

        // Once applied, the PC's own backups stamp the file again.
        pcSync.Backup(pc);
        Assert.False(pcSync.CloudBackupHasUnappliedChanges);
    }

    [Fact]
    public async Task SyncNowBringsInAnotherDevicesChangesThenBacksUp()
    {
        var path = MakeTempBackupPath();
        using var pc = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), pc);
        var pcSync = MakeSync(path);

        // Nothing in the folder yet: Sync Now just backs up.
        Assert.Equal(new SyncNowResult(false, BackupOutcome.Written), await pcSync.SyncNowAsync(pc));

        // The iPad backs up two works; the PC's Sync Now pulls them in before
        // it backs up. The file already holds the PC's work, so the backup
        // leaves it alone, and the file is stamped applied.
        using var pad = MakeContext();
        WorkPersistence.Upsert(Payload(10, 1), pad);
        WorkPersistence.Upsert(Payload(11, 1), pad);
        MakeSync(path).Backup(pad);
        File.SetLastWriteTimeUtc(path, File.GetLastWriteTimeUtc(path).AddSeconds(5));
        Assert.Equal(new SyncNowResult(true, BackupOutcome.Unchanged), await pcSync.SyncNowAsync(pc));
        Assert.Equal([1, 10, 11], pc.All<Work>().Select(w => w.Ao3Id).Order());
        Assert.Equal(3, DecodeBackup(path).Works.Count);
        Assert.False(pcSync.CloudBackupHasUnappliedChanges);

        // With nothing new, it doesn't restore again, and leaves the file as it is.
        Assert.Equal(new SyncNowResult(false, BackupOutcome.Unchanged), await pcSync.SyncNowAsync(pc));
    }

    [Fact]
    public async Task SyncNowLeavesAnUnreadableBackupAlone()
    {
        var path = MakeTempBackupPath();
        File.WriteAllText(path, "not json");
        using var pc = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), pc);
        var pcSync = MakeSync(path);
        Assert.Equal(new SyncNowResult(false, BackupOutcome.Unreadable, RestoreFailed: true), await pcSync.SyncNowAsync(pc));
        Assert.Equal("not json", File.ReadAllText(path));
        Assert.True(pcSync.CloudBackupHasUnappliedChanges);
    }

    [Fact]
    public async Task FollowedAuthorsSyncBetweenDevices()
    {
        var path = MakeTempBackupPath();
        var followed = new DateTimeOffset(2026, 3, 1, 0, 0, 0, TimeSpan.Zero);

        using var phone = MakeContext();
        phone.Insert(new FollowedAuthor("writer", "The Writer", followed, knownWorkIds: [1, 2]));
        phone.Save();
        MakeSync(path).Backup(phone);

        // The PC follows the same author (spelt with a capital) with a newer
        // work seen, plus another.
        using var pc = MakeContext();
        pc.Insert(new FollowedAuthor("Writer", "The Writer", followed.AddDays(5), knownWorkIds: [2, 3]));
        pc.Insert(new FollowedAuthor("other", "Other", followed, knownWorkIds: [9]));
        pc.Save();
        MakeSync(path).Backup(pc);

        var backup = DecodeBackup(path);
        Assert.Equal(2, backup.FollowedAuthors!.Count);
        var writer = backup.FollowedAuthors!.Single(a => a.Username.Equals("writer", StringComparison.OrdinalIgnoreCase));
        Assert.Equal([1, 2, 3], writer.KnownWorkIds.Order());
        Assert.Equal(followed, writer.FollowedAt);

        // A fresh device gets both, with every work already seen.
        using var laptop = MakeContext();
        laptop.Insert(new FollowedAuthor("writer", "The Writer", followed, knownWorkIds: [1]));
        laptop.Save();
        Assert.True(await MakeSync(path).RestoreAsync(laptop));
        Assert.Equal(["other", "writer"], laptop.All<FollowedAuthor>().Select(a => a.Username).Order());
        Assert.Equal([1, 2, 3], laptop.GetFollowedAuthor("writer")!.KnownWorkIds.Order());
        Assert.Equal([9], laptop.GetFollowedAuthor("other")!.KnownWorkIds);
    }

    /// <summary>Blocked tags and authors from two devices union in the backup
    /// (the same term in different case counts once), and restoring the merged
    /// file gives either device the whole list (RM-006).</summary>
    [Fact]
    public async Task BackupUnionsBlockedTermsAcrossDevices()
    {
        var path = MakeTempBackupPath();

        using var phone = MakeContext();
        BlocklistStore.Block(BlockedTermKind.Tag, "Major Character Death", phone);
        BlocklistStore.Block(BlockedTermKind.Author, "writer", phone);
        MakeSync(path).Backup(phone);

        using var pc = MakeContext();
        BlocklistStore.Block(BlockedTermKind.Tag, "major character death", pc);
        BlocklistStore.Block(BlockedTermKind.Tag, "Angst", pc);
        MakeSync(path).Backup(pc);

        Assert.Equal(["author:writer", "tag:angst", "tag:major character death"],
                     DecodeBackup(path).Blocked!.Select(b => b.Key));

        Assert.True(await MakeSync(path).RestoreAsync(pc));
        Assert.Equal(["author:writer", "tag:angst", "tag:major character death"],
                     pc.All<BlockedTerm>().Select(t => t.Key).Order(StringComparer.Ordinal));
    }

    [Fact]
    public void BackupsWithoutBlockedTermsStillDecode()
    {
        var json = """{"works":[],"bookmarks":[],"subscriptions":[],"searches":[],"progress":[],"filters":[],"hidden":[],"timestamp":"2026-01-01T00:00:00Z"}""";
        Assert.Null(LibraryBackupJson.Decode(System.Text.Encoding.UTF8.GetBytes(json)).Blocked);
    }

    /// <summary>The Swift app writes the blocklist under "blocked" as
    /// {kind, value, createdAt}; Windows reads and writes the same keys.</summary>
    [Fact]
    public void BlockedTermsRoundTripInTheSwiftFormat()
    {
        var json = """{"works":[],"bookmarks":[],"subscriptions":[],"searches":[],"progress":[],"filters":[],"hidden":[],"blocked":[{"kind":"tag","value":"Angst","createdAt":"2026-01-02T03:04:05Z"}],"timestamp":"2026-01-01T00:00:00Z"}""";
        var backup = LibraryBackupJson.Decode(System.Text.Encoding.UTF8.GetBytes(json));
        var term = Assert.Single(backup.Blocked!);
        Assert.Equal(("tag", "Angst", "tag:angst"), (term.Kind, term.Value, term.Key));
        Assert.Contains("\"blocked\":[{\"kind\":\"tag\",\"value\":\"Angst\",\"createdAt\":\"2026-01-02T03:04:05Z\"}]",
                        System.Text.Encoding.UTF8.GetString(LibraryBackupJson.Encode(backup)));
    }

    [Fact]
    public void BackupsWithoutFollowedAuthorsStillDecode()
    {
        var json = """{"works":[],"bookmarks":[],"subscriptions":[],"searches":[],"progress":[],"filters":[],"hidden":[],"timestamp":"2026-01-01T00:00:00Z"}""";
        Assert.Null(LibraryBackupJson.Decode(System.Text.Encoding.UTF8.GetBytes(json)).FollowedAuthors);
    }

    /// <summary>On a per-work conflict the fresher metadata wins, and the cloud
    /// copy's chapters survive when the local copy is metadata-only.</summary>
    [Fact]
    public void BackupMergeFresherMetadataWinsAndKeepsCloudChapters()
    {
        var path = MakeTempBackupPath();

        // Device A saved the full download (3 chapters, with AO3 chapter ids)…
        using var a = MakeContext();
        var downloaded = new Work(1, "Old Title", "A");
        a.Insert(downloaded);
        for (var i = 0; i < 3; i++) a.Insert(new Chapter(downloaded, i + 1, $"Ch {i + 1}", "<p>body</p>", 900 + i));
        a.Save();
        MakeSync(path).Backup(a);

        // …device B holds a metadata-only copy with fresher metadata.
        using var b = MakeContext();
        b.Insert(new Work(1, "New Title", "A") { UpdatedAt = DateTimeOffset.FromUnixTimeSeconds(1_700_000_000) });
        b.Save();
        MakeSync(path).Backup(b);

        var merged = DecodeBackup(path);
        var work = Assert.Single(merged.Works);
        Assert.Equal("New Title", work.Title);
        // Cloud chapters (and their AO3 ids) must survive a metadata-only backup.
        Assert.Equal([900, 901, 902], work.Chapters.Select(c => c.AoId));
    }

    /// <summary>Stats from two devices union in the backup file: per-day maxima,
    /// and a total lifted to Σ DaySeconds rather than the max of the totals.</summary>
    [Fact]
    public void BackupMergesStatsAcrossDevices()
    {
        var path = MakeTempBackupPath();

        using var a = MakeContext();
        a.Insert(new ReadingStat(7, "T", "A", totalSeconds: 1000, daySeconds: new Dictionary<string, double> { ["2026-06-01"] = 1000 }));
        a.Save();
        MakeSync(path).Backup(a);

        using var b = MakeContext();
        b.Insert(new ReadingStat(7, "T", "A", totalSeconds: 2000, daySeconds: new Dictionary<string, double> { ["2026-06-02"] = 2000 }));
        b.Save();
        MakeSync(path).Backup(b);

        var stat = Assert.Single(DecodeBackup(path).Stats!);
        Assert.Equal(1000, stat.DaySeconds["2026-06-01"], 3);
        Assert.Equal(2000, stat.DaySeconds["2026-06-02"], 3);
        Assert.Equal(3000, stat.TotalSeconds, 3);
    }

    /// <summary>Restoring a metadata-only backup (chapters: []) must not delete a
    /// fuller offline download.</summary>
    [Fact]
    public async Task RestoreKeepsDownloadedChaptersWhenBackupHasFewer()
    {
        var path = MakeTempBackupPath();

        // A metadata-only device (follow without download) wrote the backup…
        using var metadataOnly = MakeContext();
        metadataOnly.Insert(new Work(1, "T", "A"));
        metadataOnly.Save();
        MakeSync(path).Backup(metadataOnly);

        // …restoring on the device holding the 4-chapter download keeps it.
        using var device = MakeContext();
        WorkPersistence.Upsert(Payload(1, 4), device);
        Assert.True(await MakeSync(path).RestoreAsync(device));
        Assert.Equal(4, Assert.Single(device.All<Work>()).Chapters.Count);
    }

    /// <summary>When the backup carries more chapters than the local copy, they
    /// replace it — and each chapter's AO3 id survives the round trip.</summary>
    [Fact]
    public async Task RestoreReplacesChaptersWhenBackupHasMoreAndKeepsAoId()
    {
        var path = MakeTempBackupPath();

        using var full = MakeContext();
        var downloaded = new Work(1, "T", "A");
        full.Insert(downloaded);
        for (var i = 0; i < 3; i++) full.Insert(new Chapter(downloaded, i + 1, $"Ch {i + 1}", "<p>body</p>", 900 + i));
        full.Save();
        MakeSync(path).Backup(full);

        using var device = MakeContext();
        WorkPersistence.Upsert(Payload(1, 1), device);
        Assert.True(await MakeSync(path).RestoreAsync(device));
        var work = Assert.Single(device.All<Work>());
        var chapters = work.Chapters.OrderBy(c => c.Index).ToList();
        Assert.Equal(3, chapters.Count);
        Assert.Equal([900, 901, 902], chapters.Select(c => c.AoId));
    }

    /// <summary>Restore also runs as a background launch sync, so it must be a
    /// strictly forward merge: an older backup can never rewind a reading
    /// position — but a newer one still advances it.</summary>
    [Fact]
    public async Task RestoreNeverRewindsNewerLocalProgress()
    {
        var path = MakeTempBackupPath();
        var now = DateTimeOffset.Now;

        // The cloud device read work 1 an hour ago (ch 2) but work 2 just now (ch 9).
        using var cloudDevice = MakeContext();
        cloudDevice.Insert(new ReadingProgress(1, 2, 5, "T", "A", now.AddHours(-1)));
        cloudDevice.Insert(new ReadingProgress(2, 9, 0, "U", "A", now));
        cloudDevice.Save();
        MakeSync(path).Backup(cloudDevice);

        // This device is ahead on work 1 (ch 7) and behind on work 2 (ch 1).
        using var device = MakeContext();
        device.Insert(new ReadingProgress(1, 7, 0, "T", "A", now));
        device.Insert(new ReadingProgress(2, 1, 0, "U", "A", now.AddHours(-2)));
        device.Save();

        Assert.True(await MakeSync(path).RestoreAsync(device));
        Assert.Equal(7, device.GetReadingProgress(1)?.ChapterIndex); // kept local
        Assert.Equal(9, device.GetReadingProgress(2)?.ChapterIndex); // took cloud
    }

    /// <summary>Star/follow flags and folder assignments made locally since the
    /// last backup survive a restore (OR/union semantics), and the subscription
    /// notification baseline never regresses to re-fire old alerts.</summary>
    [Fact]
    public async Task RestoreKeepsLocalFlagsFoldersAndSeenBaseline()
    {
        var path = MakeTempBackupPath();

        // The cloud copy predates this device's star, folder, and seen-count.
        using var cloudDevice = MakeContext();
        cloudDevice.Insert(new Work(1, "T", "A") { LastSeenChapterCount = 3 });
        cloudDevice.Save();
        MakeSync(path).Backup(cloudDevice);

        using var device = MakeContext();
        var folder = new CustomFolder("Faves");
        device.Insert(folder);
        var local = new Work(1, "T", "A") { IsStarred = true, IsFollowed = true, LastSeenChapterCount = 8 };
        device.Insert(local);
        local.Folders.Add(folder);
        device.Save();

        Assert.True(await MakeSync(path).RestoreAsync(device));
        var work = Assert.Single(device.All<Work>());
        Assert.True(work.IsStarred);
        Assert.True(work.IsFollowed);
        Assert.Equal(8, work.LastSeenChapterCount);
        Assert.Equal(["Faves"], work.Folders.Select(f => f.Name));
    }

    // MARK: - Library file export and import (RM-113, the Apple app's RM-012)

    private static LibrarySyncManager MakeFileSync() => new(new InMemoryKeyValueStore());

    /// <summary>Exporting a library file and importing it into an empty library
    /// brings back every work (with its chapters and folders), reading
    /// position, stat, bookmark, subscription, saved search and followed author.</summary>
    [Fact]
    public void LibraryFileRoundTripsIntoEmptyStore()
    {
        var read = new DateTimeOffset(2026, 9, 21, 9, 41, 0, TimeSpan.Zero);
        using var source = MakeContext();
        var folder = new CustomFolder("Faves", read);
        source.Insert(folder);
        var work = WorkPersistence.Upsert(Payload(1, 3), source);
        work.IsStarred = true;
        work.IsFollowed = true;
        work.LastSeenChapterCount = 3;
        work.LastReadAt = read;
        work.LastReadChapter = 2;
        work.LastReadProgress = 0.5;
        work.Folders.Add(folder);
        source.Insert(new Work(2, "Metadata only", "B"));
        source.Insert(new ReadingProgress(1, 2, 14, "Test Work 1", "tester", read));
        source.Insert(new ReadingStat(1, "Test Work 1", "tester", fandoms: ["Harry Potter - J. K. Rowling"],
            wordCount: 5000, firstReadAt: read, lastReadAt: read, totalSeconds: 600,
            daySeconds: new Dictionary<string, double> { ["2026-09-21"] = 600 }, maxProgress: 0.5, workIsComplete: true));
        source.Insert(new BookmarkRecord(77, 1, "reread", ["comfort"], read));
        source.Insert(new SubscriptionRecord("work:1", "work", "Test Work 1", "tester") { LastSeenChapterCount = 3 });
        source.Insert(new SavedSearch("Slow burn", "tag:\"Slow Burn\"", savedAt: read));
        source.Insert(new FollowedAuthor("tester", "Tester", read, knownWorkIds: [1]));
        source.Save();

        var file = MakeFileSync().ExportLibraryFile(source);

        using var target = MakeContext();
        MakeFileSync().ImportLibraryFile(file, target);

        Assert.Equal([1, 2], target.All<Work>().Select(w => w.Ao3Id).OrderBy(i => i));
        var restored = target.GetWork(1)!;
        Assert.Equal("Test Work 1", restored.Title);
        Assert.Equal(["<p>Body 1</p>", "<p>Body 2</p>", "<p>Body 3</p>"],
            target.ChaptersOf(restored).OrderBy(c => c.Index).Select(c => c.BodyHtml));
        Assert.True(restored.IsStarred);
        Assert.True(restored.IsFollowed);
        Assert.Equal(3, restored.LastSeenChapterCount);
        Assert.Equal(read, restored.LastReadAt);
        Assert.Equal(2, restored.LastReadChapter);
        Assert.Equal(["Faves"], restored.Folders.Select(f => f.Name));
        Assert.Empty(target.ChaptersOf(target.GetWork(2)!));

        var progress = target.GetReadingProgress(1)!;
        Assert.Equal(2, progress.ChapterIndex);
        Assert.Equal(14, progress.ParagraphIndex);
        Assert.Equal(read, progress.UpdatedAt);

        var stat = target.GetReadingStat(1)!;
        Assert.Equal(600, stat.TotalSeconds, 3);
        Assert.Equal(0.5, stat.MaxProgress, 3);
        Assert.True(stat.WorkIsComplete);

        var bookmark = target.GetBookmark(77)!;
        Assert.Equal("reread", bookmark.Notes);
        Assert.Equal(["comfort"], bookmark.Tags);
        Assert.Equal(3, target.GetSubscription("work:1")?.LastSeenChapterCount);
        Assert.NotNull(target.GetSavedSearch("Slow burn"));
        Assert.Equal([1], target.GetFollowedAuthor("tester")!.KnownWorkIds);
    }

    /// <summary>Importing a file exported earlier, after reading further, never
    /// moves progress backwards: the reading position, the work's last-read
    /// chapter, the stat's furthest progress and a subscription's notification
    /// baseline all keep the newer values.</summary>
    [Fact]
    public void ImportingOlderLibraryFileNeverMovesProgressBackwards()
    {
        var earlier = new DateTimeOffset(2026, 9, 21, 9, 41, 0, TimeSpan.Zero);
        var later = earlier.AddDays(1);

        // The file was exported when the reader was on chapter 2.
        using var old = MakeContext();
        old.Insert(new Work(1, "T", "A") { LastReadAt = earlier, LastReadChapter = 2, LastReadProgress = 0.2 });
        old.Insert(new ReadingProgress(1, 2, 3, "T", "A", earlier));
        old.Insert(new ReadingStat(1, "T", "A", firstReadAt: earlier, lastReadAt: earlier, totalSeconds: 100,
            daySeconds: new Dictionary<string, double> { ["2026-09-21"] = 100 }, maxProgress: 0.2));
        old.Insert(new SubscriptionRecord("work:1", "work", "T", "A") { LastSeenChapterCount = 2, LastCheckedAt = earlier });
        old.Save();
        var file = MakeFileSync().ExportLibraryFile(old);

        // Since then this library read on to chapter 7.
        using var device = MakeContext();
        device.Insert(new Work(1, "T", "A") { LastReadAt = later, LastReadChapter = 7, LastReadProgress = 0.7 });
        device.Insert(new ReadingProgress(1, 7, 0, "T", "A", later));
        device.Insert(new ReadingStat(1, "T", "A", firstReadAt: earlier, lastReadAt: later, totalSeconds: 900,
            daySeconds: new Dictionary<string, double> { ["2026-09-21"] = 100, ["2026-09-22"] = 800 }, maxProgress: 0.7));
        device.Insert(new SubscriptionRecord("work:1", "work", "T", "A") { LastSeenChapterCount = 7, LastCheckedAt = later });
        device.Save();

        MakeFileSync().ImportLibraryFile(file, device);

        var progress = device.GetReadingProgress(1)!;
        Assert.Equal(7, progress.ChapterIndex);
        Assert.Equal(later, progress.UpdatedAt);
        var work = device.GetWork(1)!;
        Assert.Equal(7, work.LastReadChapter);
        Assert.Equal(0.7, work.LastReadProgress ?? 0, 3);
        var stat = device.GetReadingStat(1)!;
        Assert.Equal(0.7, stat.MaxProgress, 3);
        Assert.Equal(900, stat.TotalSeconds, 3);
        Assert.Equal(later, stat.LastReadAt);
        var sub = device.GetSubscription("work:1")!;
        Assert.Equal(7, sub.LastSeenChapterCount); // an old file must not re-fire chapter alerts
        Assert.Equal(later, sub.LastCheckedAt);
    }

    /// <summary>A file that isn't a library backup is refused and changes nothing.</summary>
    [Fact]
    public void ImportingNonLibraryFileThrowsAndChangesNothing()
    {
        using var device = MakeContext();
        device.Insert(new Work(1, "T", "A"));
        device.Save();

        Assert.ThrowsAny<System.Text.Json.JsonException>(() =>
            MakeFileSync().ImportLibraryFile("{\"hello\": \"world\"}"u8.ToArray(), device));
        Assert.Equal([1], device.All<Work>().Select(w => w.Ao3Id));
    }

    /// <summary>The Apple apps write the same file without the Windows-only
    /// keys (no followedAuthors, no Windows reader settings); it imports.</summary>
    [Fact]
    public void ImportsAppleLibraryFile()
    {
        var json = """
        {"works":[{"ao3Id":5,"title":"From iPhone","authorName":"I","authorUsername":"i",
        "summary":"","rating":"General Audiences","warnings":[],"categories":[],"fandoms":[],
        "characters":[],"relationships":[],"freeforms":[],"language":"English","wordCount":10,
        "chapterCount":1,"kudos":0,"hits":0,"bookmarksCount":0,"commentsCount":0,
        "isComplete":true,"savedAt":"2026-10-16T09:41:00Z","isFollowed":false,
        "chapters":[{"index":1,"title":"One","bodyHTML":"<p>Hi</p>","aoId":42}],
        "folderNames":[]}],
        "bookmarks":[],"subscriptions":[],"searches":[],
        "progress":[{"ao3Id":5,"chapterIndex":1,"paragraphIndex":2,"title":"From iPhone",
        "author":"I","updatedAt":"2026-10-16T09:41:00Z"}],
        "filters":[],"hidden":[],"timestamp":"2026-10-16T09:41:00Z"}
        """;
        using var device = MakeContext();
        MakeFileSync().ImportLibraryFile(System.Text.Encoding.UTF8.GetBytes(json), device);

        var work = device.GetWork(5)!;
        Assert.Equal("From iPhone", work.Title);
        Assert.Equal(42, Assert.Single(device.ChaptersOf(work)).AoId);
        Assert.Equal(2, device.GetReadingProgress(5)?.ParagraphIndex);
    }

    [Fact]
    public void ExportFileNameIsDated() =>
        Assert.Equal("Fanficly Library 2026-10-18.json",
            LibrarySyncManager.ExportFileName(new DateTimeOffset(2026, 10, 18, 12, 0, 0, TimeSpan.Zero)));

    /// <summary>Two devices backing up in either order end with the same file:
    /// the newest reading position, the fresher AO3 metadata, both folders, and the highest notification baselines and latest check, so the
    /// device that backs up second can't move anything backwards.</summary>
    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void BackupMergeEitherOrderKeepsNewestPositionAndHighestBaseline(bool aFirst)
    {
        var path = MakeTempBackupPath();
        var older = DateTimeOffset.FromUnixTimeSeconds(1_700_000_000);
        var newer = DateTimeOffset.FromUnixTimeSeconds(1_700_090_000);

        // Device A: fresher metadata, starred and followed, baseline 10.
        using var a = MakeContext();
        var aShelf = new CustomFolder("A shelf");
        a.Insert(aShelf);
        var aWork = new Work(1, "New Title", "A")
        {
            UpdatedAt = newer, ChapterCount = 10, Kudos = 50, SavedAt = older,
            LastReadAt = older, LastReadChapter = 2, LastReadProgress = 0.2,
            IsFollowed = true, IsStarred = true, LastSeenChapterCount = 10,
        };
        a.Insert(aWork);
        aWork.Folders.Add(aShelf);
        a.Insert(new SubscriptionRecord("work:1", "work", "Fic") { LastSeenChapterCount = 10, LastCheckedAt = newer });
        a.Save();

        // Device B: read more recently, but older metadata, no flags, a lower work
        // baseline and a null subscription baseline.
        using var b = MakeContext();
        var bShelf = new CustomFolder("B shelf");
        b.Insert(bShelf);
        var bWork = new Work(1, "Old Title", "A")
        {
            UpdatedAt = older, ChapterCount = 8, Kudos = 5, SavedAt = newer,
            LastReadAt = newer, LastReadChapter = 7, LastReadProgress = 0.7,
            LastSeenChapterCount = 4,
        };
        b.Insert(bWork);
        bWork.Folders.Add(bShelf);
        b.Insert(new SubscriptionRecord("work:1", "work", "Fic") { LastCheckedAt = older });
        b.Save();

        var (first, second) = aFirst ? (a, b) : (b, a);
        MakeSync(path).Backup(first);
        MakeSync(path).Backup(second);

        var merged = DecodeBackup(path);
        var work = Assert.Single(merged.Works);
        Assert.Equal("New Title", work.Title);
        Assert.Equal(10, work.ChapterCount);
        Assert.Equal(50, work.Kudos);
        Assert.Equal(newer, work.UpdatedAt);
        Assert.Equal(newer, work.SavedAt);
        Assert.Equal(newer, work.LastReadAt);
        Assert.Equal(7, work.LastReadChapter);
        Assert.Equal(0.7, work.LastReadProgress);
        // Flags are the one exception: the device backing up second keeps its
        // own, so an un-follow can reach the file (restore ORs them instead).
        Assert.Equal(!aFirst, work.IsFollowed);
        Assert.Equal(!aFirst, work.IsStarred);
        Assert.Equal(10, work.LastSeenChapterCount);
        Assert.Equal(["A shelf", "B shelf"], (work.FolderNames ?? []).Order());
        var sub = Assert.Single(merged.Subscriptions);
        Assert.Equal(10, sub.LastSeenChapterCount);
        Assert.Equal(newer, sub.LastCheckedAt);
    }

    /// <summary>An un-follow, un-star or un-pin reaches the file through this
    /// device's own backup, so restoring that file (a reinstall) doesn't bring
    /// them back.</summary>
    [Fact]
    public async Task UnfollowSurvivesTheBackupMergeAndARestore()
    {
        var path = MakeTempBackupPath();
        using var device = MakeContext();
        var work = new Work(1, "T", "A") { IsFollowed = true, IsStarred = true, IsPinned = true };
        device.Insert(work);
        device.Save();
        MakeSync(path).Backup(device);

        work.IsFollowed = false;
        work.IsStarred = false;
        work.IsPinned = false;
        device.Save();
        MakeSync(path).Backup(device);

        using var reinstalled = MakeContext();
        Assert.True(await MakeSync(path).RestoreAsync(reinstalled));
        var restored = reinstalled.GetWork(1)!;
        Assert.False(restored.IsFollowed);
        Assert.False(restored.IsStarred);
        Assert.False(restored.IsPinned);
    }

    /// <summary>Restoring an older backup never lowers a baseline, clears one with
    /// null, or puts back older AO3 metadata; a newer backup still advances them.</summary>
    [Fact]
    public async Task RestoreOlderBackupNeverLowersBaselinesOrMetadata()
    {
        var path = MakeTempBackupPath();
        var older = DateTimeOffset.FromUnixTimeSeconds(1_700_000_000);
        var newer = DateTimeOffset.FromUnixTimeSeconds(1_700_090_000);

        // The backup is behind on work 1 and both subscriptions, ahead on work 2.
        using var cloudDevice = MakeContext();
        cloudDevice.Insert(new Work(1, "Old Title", "A")
        {
            UpdatedAt = older, ChapterCount = 3, Kudos = 5, SavedAt = older, LastSeenChapterCount = 3,
        });
        cloudDevice.Insert(new Work(2, "Newer Title", "A") { UpdatedAt = newer, ChapterCount = 6, LastSeenChapterCount = 6 });
        cloudDevice.Insert(new SubscriptionRecord("work:1", "work", "Fic") { LastSeenChapterCount = 2, LastCheckedAt = older });
        cloudDevice.Insert(new SubscriptionRecord("work:2", "work", "Other"));
        cloudDevice.Save();
        MakeSync(path).Backup(cloudDevice);

        using var device = MakeContext();
        device.Insert(new Work(1, "New Title", "A")
        {
            UpdatedAt = newer, ChapterCount = 8, Kudos = 50, SavedAt = newer, LastSeenChapterCount = 8,
        });
        device.Insert(new Work(2, "Older Title", "A") { UpdatedAt = older, ChapterCount = 4, LastSeenChapterCount = 4 });
        device.Insert(new SubscriptionRecord("work:1", "work", "Fic") { LastSeenChapterCount = 9, LastCheckedAt = newer });
        device.Insert(new SubscriptionRecord("work:2", "work", "Other") { LastSeenChapterCount = 5 });
        device.Save();

        Assert.True(await MakeSync(path).RestoreAsync(device));
        var w1 = device.GetWork(1)!;
        Assert.Equal("New Title", w1.Title);
        Assert.Equal(8, w1.ChapterCount);
        Assert.Equal(50, w1.Kudos);
        Assert.Equal(newer, w1.UpdatedAt);
        Assert.Equal(newer, w1.SavedAt);
        Assert.Equal(8, w1.LastSeenChapterCount);
        var w2 = device.GetWork(2)!;
        Assert.Equal("Newer Title", w2.Title);
        Assert.Equal(6, w2.ChapterCount);
        Assert.Equal(6, w2.LastSeenChapterCount);
        Assert.Equal(9, device.GetSubscription("work:1")!.LastSeenChapterCount);
        Assert.Equal(newer, device.GetSubscription("work:1")!.LastCheckedAt);
        // A null baseline in the backup must not switch alerts off.
        Assert.Equal(5, device.GetSubscription("work:2")!.LastSeenChapterCount);
    }

    /// <summary>Only works with restored chapter text (downloaded on the device
    /// that made the backup) and no local EPUB file are offered for re-download.</summary>
    [Fact]
    public void RedownloadCandidatesRequireChapters()
    {
        using var ctx = MakeContext();
        WorkPersistence.Upsert(Payload(987654321, 2), ctx);            // downloaded
        ctx.Insert(new Work(987654322, "Metadata only", "A"));          // follow
        ctx.Save();
        Assert.Equal([987654321], RestoreDownloadCenter.RedownloadCandidates(ctx));
    }

    /// <summary>Restore's stat merge must keep TotalSeconds == Σ DaySeconds: per-day
    /// maxima from two devices sum past either device's own total, and taking
    /// only max(totals) left All Time showing less than a single Year.</summary>
    [Fact]
    public async Task RestoreStatMergeKeepsTotalAtLeastSumOfDays()
    {
        var path = MakeTempBackupPath();

        // The phone backed up 1000s read on Monday…
        using var phone = MakeContext();
        phone.Insert(new ReadingStat(7, "T", "A", totalSeconds: 1000, daySeconds: new Dictionary<string, double> { ["2026-06-01"] = 1000 }));
        phone.Save();
        MakeSync(path).Backup(phone);

        // …the PC read 2000s on Tuesday, then restores.
        using var pc = MakeContext();
        pc.Insert(new ReadingStat(7, "T", "A", totalSeconds: 2000, daySeconds: new Dictionary<string, double> { ["2026-06-02"] = 2000 }));
        pc.Save();
        Assert.True(await MakeSync(path).RestoreAsync(pc));

        var row = Assert.Single(pc.All<ReadingStat>());
        Assert.Equal(1000, row.DaySeconds["2026-06-01"], 3);
        Assert.Equal(2000, row.DaySeconds["2026-06-02"], 3);
        // Total must be Σ DaySeconds (3000), not max of device totals (2000).
        Assert.Equal(3000, row.TotalSeconds, 3);
    }

    // MARK: - Deletions (#135)

    private static readonly DateTimeOffset AnHourAgo = DateTimeOffset.Now.AddHours(-1);

    /// <summary>Two devices on one backup, both holding works 1 and 2, a hidden
    /// work, a folder, a saved search and a saved filter, all made an hour ago
    /// on the PC and restored onto the iPad.</summary>
    private (LibraryStore Pc, LibrarySyncManager PcSync, LibraryStore Pad, LibrarySyncManager PadSync) TwoSyncedDevices(string path)
    {
        var pc = MakeContext();
        foreach (var id in new[] { 1, 2 }) WorkPersistence.Upsert(Payload(id, 2), pc).SavedAt = AnHourAgo;
        pc.Insert(new HiddenWork(5, "Hidden", AnHourAgo));
        pc.Insert(new CustomFolder("Faves", AnHourAgo));
        pc.Insert(new SavedSearch("Angst", "angst", savedAt: AnHourAgo));
        pc.Insert(new SavedFilter("Long", "{}", AnHourAgo));
        pc.Save();
        var pcSync = MakeSync(path);
        Assert.Equal(BackupOutcome.Written, pcSync.Backup(pc));

        var pad = MakeContext();
        var padSync = MakeSync(path);
        Assert.True(padSync.RestoreAsync(pad).GetAwaiter().GetResult());
        Assert.Equal(2, pad.All<Work>().Count);
        return (pc, pcSync, pad, padSync);
    }

    /// <summary>The bug: a delete on one device came back on that device as soon
    /// as another device backed up its copy. Now the deletion marker keeps it out
    /// of the file, the deleting device's next restore leaves it deleted, and the
    /// other device's restore deletes its copy too.</summary>
    [Fact]
    public async Task DeletedWorkStaysDeletedAfterAnotherDevicesBackup()
    {
        var path = MakeTempBackupPath();
        var (pc, pcSync, pad, padSync) = TwoSyncedDevices(path);
        using var _pc = pc;
        using var _pad = pad;

        // The PC deletes work 1 and backs up.
        SyncDeletions.Record(pcSync.Settings, DeletionKind.Work, 1);
        WorkPersistence.RemoveWork(pc.GetWork(1)!, pc);
        pc.Save();
        pcSync.Backup(pc);
        Assert.Equal([2], DecodeBackup(path).Works.Select(w => w.Ao3Id));

        // The iPad, which hasn't restored since, backs up its copy of work 1:
        // the marker keeps it out of the file.
        padSync.Backup(pad);
        var file = DecodeBackup(path);
        Assert.Equal([2], file.Works.Select(w => w.Ao3Id));
        var marker = Assert.Single(file.Deleted!);
        Assert.Equal(("work", "1"), (marker.Kind, marker.Key));

        // The PC's next launch sync doesn't bring it back…
        Assert.True(await pcSync.RestoreAsync(pc));
        Assert.Null(pc.GetWork(1));

        // …and the iPad's deletes its copy.
        Assert.True(await padSync.RestoreAsync(pad));
        Assert.Null(pad.GetWork(1));
        Assert.NotNull(pad.GetWork(2));
    }

    /// <summary>Un-hiding, and deleting a folder, a saved search or a saved
    /// filter, sticks the same way.</summary>
    [Fact]
    public async Task UnhiddenWorkAndDeletedFolderSearchAndFilterStayDeleted()
    {
        var path = MakeTempBackupPath();
        var (pc, pcSync, pad, padSync) = TwoSyncedDevices(path);
        using var _pc = pc;
        using var _pad = pad;

        SyncDeletions.Record(pcSync.Settings, DeletionKind.Hidden, 5);
        SyncDeletions.Record(pcSync.Settings, DeletionKind.Folder, "Faves");
        SyncDeletions.Record(pcSync.Settings, DeletionKind.Search, "Angst");
        SyncDeletions.Record(pcSync.Settings, DeletionKind.Filter, "Long");
        pc.Delete(pc.GetHiddenWork(5)!);
        pc.Delete(pc.GetFolder("Faves")!);
        pc.Delete(pc.GetSavedSearch("Angst")!);
        pc.Delete(pc.GetSavedFilter("Long")!);
        pc.Save();
        pcSync.Backup(pc);
        padSync.Backup(pad);

        var file = DecodeBackup(path);
        Assert.Empty(file.Hidden);
        Assert.Empty(file.Folders!);
        Assert.Empty(file.Searches);
        Assert.Empty(file.Filters);

        Assert.True(await pcSync.RestoreAsync(pc));
        Assert.Null(pc.GetHiddenWork(5));
        Assert.Null(pc.GetFolder("Faves"));
        Assert.Null(pc.GetSavedSearch("Angst"));
        Assert.Null(pc.GetSavedFilter("Long"));

        Assert.True(await padSync.RestoreAsync(pad));
        Assert.Null(pad.GetHiddenWork(5));
        Assert.Null(pad.GetFolder("Faves"));
        Assert.Null(pad.GetSavedSearch("Angst"));
        Assert.Null(pad.GetSavedFilter("Long"));
    }

    /// <summary>A record saved again after the delete is newer than the marker,
    /// so it comes back everywhere, and a restore doesn't delete it.</summary>
    [Fact]
    public async Task WorkSavedAgainAfterADeleteComesBack()
    {
        var path = MakeTempBackupPath();
        var (pc, pcSync, pad, padSync) = TwoSyncedDevices(path);
        using var _pc = pc;
        using var _pad = pad;

        SyncDeletions.Record(pcSync.Settings, DeletionKind.Work, 1, AnHourAgo.AddMinutes(10));
        WorkPersistence.RemoveWork(pc.GetWork(1)!, pc);
        pc.Save();
        pcSync.Backup(pc);

        // The iPad saves work 1 again (a fresh download, stamped now).
        WorkPersistence.RemoveWork(pad.GetWork(1)!, pad);
        WorkPersistence.Upsert(Payload(1, 3), pad);
        padSync.Backup(pad);
        Assert.Contains(1, DecodeBackup(path).Works.Select(w => w.Ao3Id));

        Assert.True(await pcSync.RestoreAsync(pc));
        Assert.Equal(3, pc.GetWork(1)!.Chapters.Count);
        Assert.True(await padSync.RestoreAsync(pad));
        Assert.NotNull(pad.GetWork(1));
    }

    /// <summary>An app version without deletion markers writes the deleted work
    /// back into the file (and keeps the markers as a key it doesn't know); the
    /// deleting device still doesn't restore it.</summary>
    [Fact]
    public async Task OlderAppWritingADeletedWorkBackDoesNotRestoreIt()
    {
        var path = MakeTempBackupPath();
        var (pc, pcSync, pad, _) = TwoSyncedDevices(path);
        using var _pc = pc;
        using var _pad = pad;

        SyncDeletions.Record(pcSync.Settings, DeletionKind.Work, 1);
        WorkPersistence.RemoveWork(pc.GetWork(1)!, pc);
        pc.Save();
        pcSync.Backup(pc);

        // The older app: its own records unioned in, the markers kept as-is.
        var file = DecodeBackup(path);
        var older = new LibrarySyncManager(new InMemoryKeyValueStore()).MakeLocalBackup(pad);
        File.WriteAllBytes(path, LibraryBackupJson.Encode(older with { Deleted = file.Deleted }));
        Assert.Contains(1, DecodeBackup(path).Works.Select(w => w.Ao3Id));

        Assert.True(await pcSync.RestoreAsync(pc));
        Assert.Null(pc.GetWork(1));
    }

    /// <summary>Markers live 90 days; an older one no longer removes anything.</summary>
    [Fact]
    public void DeletionMarkersArePrunedAfterNinetyDays()
    {
        var now = DateTimeOffset.Now;
        var pruned = SyncDeletions.Pruned(
        [
            new DeletionBackup("work", "1", now.AddDays(-91)),
            new DeletionBackup("work", "2", now.AddDays(-89)),
            new DeletionBackup("work", "2", now.AddDays(-100)),
        ], now);
        var kept = Assert.Single(pruned);
        Assert.Equal("2", kept.Key);
        Assert.Equal(now.AddDays(-89), kept.DeletedAt);
    }

    /// <summary>The library actions record their deletions in the app's settings.</summary>
    [Fact]
    public void DeletingAWorkFolderOrHiddenWorkRecordsADeletion()
    {
        using var store = MakeContext();
        var work = WorkPersistence.Upsert(Payload(731_001, 1), store);
        var folder = WorkPersistence.CreateFolder("Deletion test 731001", store)!;
        HiddenWorkStore.Hide(731_002, "Hidden", store);

        WorkPersistence.DeleteWork(work, store);
        WorkPersistence.DeleteFolder(folder, store);
        HiddenWorkStore.Unhide(731_002, store);
        HiddenWorkStore.Unhide(731_003, store); // never hidden: nothing to record

        var recorded = new DeletionIndex(SyncDeletions.Local(LibrarySyncManager.SharedSettings));
        Assert.NotNull(recorded.DeletedAt(DeletionKind.Work, "731001"));
        Assert.NotNull(recorded.DeletedAt(DeletionKind.Folder, "Deletion test 731001"));
        Assert.NotNull(recorded.DeletedAt(DeletionKind.Hidden, "731002"));
        Assert.Null(recorded.DeletedAt(DeletionKind.Hidden, "731003"));
    }

    /// <summary>"Remove Download" on one PC: a restore of another device's full
    /// copy doesn't put the chapters back (so there's nothing to offer to
    /// re-download), while the file keeps that device's download.</summary>
    [Fact]
    public async Task RemovedDownloadStaysRemovedAfterARestore()
    {
        var path = MakeTempBackupPath();
        var (pc, pcSync, pad, padSync) = TwoSyncedDevices(path);
        using var _pc = pc;
        using var _pad = pad;

        SyncDeletions.SetDownloadRemoved(pcSync.Settings, 1, removed: true);
        foreach (var chapter in pc.GetWork(1)!.Chapters.ToList()) pc.Delete(chapter);
        pc.Save();
        pcSync.Backup(pc);
        padSync.Backup(pad);
        Assert.Equal(2, DecodeBackup(path).Works.Single(w => w.Ao3Id == 1).Chapters.Count);

        Assert.True(await pcSync.RestoreAsync(pc));
        Assert.Empty(pc.GetWork(1)!.Chapters);
        Assert.DoesNotContain(1, RestoreDownloadCenter.RedownloadCandidates(pc));
    }

    /// <summary>A launch sync that brings no new chapter text doesn't bring the
    /// re-download prompt back: only the restore that added the text offers it (#152).</summary>
    [Fact]
    public async Task RestoreOffersRedownloadOnlyWhenTextIsAdded()
    {
        var path = MakeTempBackupPath();
        var center = RestoreDownloadCenter.Shared;
        center.DismissProposal();
        using var phone = MakeContext();
        WorkPersistence.Upsert(Payload(731_152, 2), phone);
        phone.Insert(new Work(731_153, "Metadata only", "A"));
        phone.Save();
        MakeSync(path).Backup(phone);

        using var pc = MakeContext();
        try
        {
            Assert.True(await MakeSync(path).RestoreAsync(pc));
            center.ProposeRedownload(pc);
            Assert.Equal([731_152], center.ProposedIds!);
            center.DismissProposal();

            Assert.True(await MakeSync(path).RestoreAsync(pc));
            center.ProposeRedownload(pc);
            Assert.Null(center.ProposedIds); // the second restore added no text
        }
        finally
        {
            center.DismissProposal();
        }
    }

    /// <summary>Removing a download marks it on this device; saving the work
    /// offline again clears the mark.</summary>
    [Fact]
    public void RemoveDownloadMarksTheWorkUntilItIsSavedAgain()
    {
        using var store = MakeContext();
        var work = WorkPersistence.Upsert(Payload(731_010, 2), store);
        WorkPersistence.RemoveDownload(work, store);
        Assert.Empty(work.Chapters);
        Assert.Contains(731_010, SyncDeletions.RemovedDownloads(LibrarySyncManager.SharedSettings));

        WorkPersistence.Upsert(Payload(731_010, 2), store);
        Assert.DoesNotContain(731_010, SyncDeletions.RemovedDownloads(LibrarySyncManager.SharedSettings));
    }

    [Fact]
    public void WorkMatchesSearchQuery()
    {
        var work = new Work(
            101, "The Golden Snitch", "GryffindorWriter",
            summary: "A story about quidditch",
            rating: "Teen",
            warnings: ["Graphic Depictions Of Violence"],
            categories: ["F/M"],
            fandoms: ["Harry Potter - J. K. Rowling"],
            characters: ["Harry Potter", "Hermione Granger"],
            relationships: ["Harry Potter/Hermione Granger"],
            freeforms: ["Quidditch", "Enemies to Lovers"]);

        // Matching titles
        Assert.True(work.Matches("Golden"));
        Assert.True(work.Matches("snitch"));      // Case-insensitive
        Assert.True(work.Matches("  Snitch  "));  // Trimmed whitespace
        // Matching authors
        Assert.True(work.Matches("Gryffindor"));
        // Matching fandoms
        Assert.True(work.Matches("Rowling"));
        // Matching characters
        Assert.True(work.Matches("Hermione"));
        // Matching relationships
        Assert.True(work.Matches("Harry Potter/Hermione Granger"));
        // Matching tags/freeforms
        Assert.True(work.Matches("Enemies"));
        // Matching warnings & rating
        Assert.True(work.Matches("Teen"));
        Assert.True(work.Matches("Violence"));
        // No match
        Assert.False(work.Matches("Snape"));
    }

    // MARK: - Notes and personal tags (RM-009)

    [Fact]
    public void PersonalTagsParseTrimAndDedupe()
    {
        Assert.Equal(["for a bad day", "reread at Christmas"],
            Work.ParsePersonalTags(" for a bad day, reread at Christmas ,,For a Bad Day, "));
        Assert.Empty(Work.ParsePersonalTags("   "));
    }

    [Fact]
    public void SetNotesTrimsAndStoresBlankAsNull()
    {
        using var store = MakeContext();
        var work = new Work(1, "T", "A");
        store.Insert(work);
        Assert.Null(work.Note);
        Assert.Empty(work.PersonalTags);

        WorkPersistence.SetNotes(work, "  Comfort read  ", "for a bad day, reread at Christmas", store);
        Assert.Equal("Comfort read", work.Note);
        Assert.Equal(["for a bad day", "reread at Christmas"], work.PersonalTags);

        WorkPersistence.SetNotes(work, "   ", "", store);
        Assert.Null(work.Note);
        Assert.Empty(work.PersonalTags);
    }

    [Fact]
    public void SetNotesTreatsTextBoxLineEndingsAsUnchanged()
    {
        // A note written on an iPhone uses "\n"; WinUI's TextBox reads it back
        // with "\r". Saving it untouched must not count as an edit.
        var work = new Work(1, "T", "A");
        var earlier = DateTimeOffset.FromUnixTimeSeconds(1_700_000_000);
        work.SetNotes("line one\nline two", "", earlier);
        Assert.Equal(earlier, work.NotesUpdatedAt);

        work.SetNotes("line one\rline two", "", earlier.AddHours(1));
        Assert.Equal("line one\nline two", work.Note);
        Assert.Equal(earlier, work.NotesUpdatedAt);

        work.SetNotes("line one\r\nline three", "", earlier.AddHours(2));
        Assert.Equal("line one\nline three", work.Note);
        Assert.Equal(earlier.AddHours(2), work.NotesUpdatedAt);
    }

    [Fact]
    public void LibrarySearchMatchesNoteAndPersonalTags()
    {
        var work = new Work(1, "Golden Snitch", "A");
        work.SetNotes("Recommended by Sam", "reread at Christmas");
        Assert.True(work.Matches("sam"));
        Assert.True(work.Matches("Christmas"));
        Assert.False(work.Matches("birthday"));
        Assert.False(new Work(2, "Other", "B").Matches("christmas"));
    }

    [Fact]
    public void NoteAndTagMerge()
    {
        Assert.Equal("cloud", LibrarySyncManager.MergedNote(null, "cloud"));
        Assert.Equal("cloud", LibrarySyncManager.MergedNote("  ", "cloud"));
        Assert.Equal("local", LibrarySyncManager.MergedNote("local", null));
        Assert.Equal("local", LibrarySyncManager.MergedNote("local", "cloud"));
        Assert.Null(LibrarySyncManager.MergedNote(" ", null));
        Assert.Equal(["x"], LibrarySyncManager.MergedPersonalTags([], ["x"]));
        Assert.Empty(LibrarySyncManager.MergedPersonalTags([], null));
        Assert.Equal(["y"], LibrarySyncManager.MergedPersonalTags(["y"], ["x"]));

        // With edit stamps, the newest side wins outright, a clear included.
        var older = DateTimeOffset.FromUnixTimeSeconds(1_000);
        var newer = DateTimeOffset.FromUnixTimeSeconds(2_000);
        var filled = new WorkNotes("old", ["t"], older);
        var cleared = new WorkNotes(null, [], newer);
        Assert.Same(cleared, LibrarySyncManager.MergedNotes(filled, cleared));
        Assert.Same(cleared, LibrarySyncManager.MergedNotes(cleared, filled));
        // A stamped side beats an unstamped (never edited) one; ties go to local.
        Assert.Same(filled, LibrarySyncManager.MergedNotes(new WorkNotes(null, [], null), filled));
        Assert.Same(filled, LibrarySyncManager.MergedNotes(filled, new WorkNotes("other", [], older)));
        // Neither stamped: the forward-only fallback.
        var fallback = LibrarySyncManager.MergedNotes(new WorkNotes(null, [], null), new WorkNotes("x", ["y"], null));
        Assert.Equal("x", fallback.Note);
        Assert.Equal(["y"], fallback.PersonalTags);
    }

    [Fact]
    public void SetNotesStampsOnlyRealChanges()
    {
        var work = new Work(1, "T", "A");
        var t1 = DateTimeOffset.FromUnixTimeSeconds(1_000);
        work.SetNotes("a", "x", t1);
        Assert.Equal(t1, work.NotesUpdatedAt);
        work.SetNotes(" a ", "x,", DateTimeOffset.FromUnixTimeSeconds(2_000));
        Assert.Equal(t1, work.NotesUpdatedAt); // unchanged text isn't a newer edit
    }

    /// <summary>Clearing a note on one device reaches the others: the newer,
    /// empty value replaces the note in the backup and then on restore.</summary>
    [Fact]
    public async Task ClearedNoteSyncsInsteadOfComingBack()
    {
        var path = MakeTempBackupPath();

        using var pad = MakeContext();
        var padWork = new Work(1, "T", "A");
        padWork.SetNotes("old note", "old", DateTimeOffset.Now.AddHours(-1));
        pad.Insert(padWork);
        pad.Save();
        MakeSync(path).Backup(pad);

        using var phone = MakeContext();
        Assert.True(await MakeSync(path).RestoreAsync(phone));
        var phoneWork = Assert.Single(phone.All<Work>());
        Assert.Equal("old note", phoneWork.Note);
        WorkPersistence.SetNotes(phoneWork, "", "", phone);
        MakeSync(path).Backup(phone);

        var backedUp = Assert.Single(DecodeBackup(path).Works);
        Assert.Null(backedUp.Note);
        Assert.Empty(backedUp.PersonalTags!);

        Assert.True(await MakeSync(path).RestoreAsync(pad));
        Assert.Null(padWork.Note);
        Assert.Empty(padWork.PersonalTags);
    }

    /// <summary>A device that never edited the note doesn't erase another
    /// device's note in the backup file, and a later edit replaces it.</summary>
    [Fact]
    public void BackupMergeKeepsNotesUntilANewerEdit()
    {
        var path = MakeTempBackupPath();

        using var phone = MakeContext();
        var noted = new Work(1, "T", "A");
        noted.SetNotes("phone note", "comfort");
        phone.Insert(noted);
        phone.Save();
        MakeSync(path).Backup(phone);

        using var pad = MakeContext();
        pad.Insert(new Work(1, "T", "A"));
        pad.Save();
        MakeSync(path).Backup(pad);

        var work = Assert.Single(DecodeBackup(path).Works);
        Assert.Equal("phone note", work.Note);
        Assert.Equal(["comfort"], work.PersonalTags!);

        using var pc = MakeContext();
        var pcWork = new Work(1, "T", "A");
        pcWork.SetNotes("pc note", "angst");
        pc.Insert(pcWork);
        pc.Save();
        MakeSync(path).Backup(pc);

        work = Assert.Single(DecodeBackup(path).Works);
        Assert.Equal("pc note", work.Note);
        Assert.Equal(["angst"], work.PersonalTags!);
    }

    /// <summary>Restore fills a never-edited note and tags from the backup, and
    /// keeps this device's own when they were edited after the backup's.</summary>
    [Fact]
    public async Task RestoreKeepsNewerLocalNotesAndFillsEmptyOnes()
    {
        var path = MakeTempBackupPath();

        using var cloudDevice = MakeContext();
        foreach (var id in new[] { 1, 2 })
        {
            var w = new Work(id, $"T{id}", "A");
            w.SetNotes("cloud note", "cloud tag");
            cloudDevice.Insert(w);
        }
        cloudDevice.Save();
        MakeSync(path).Backup(cloudDevice);

        using var device = MakeContext();
        var own = new Work(1, "T1", "A");
        own.SetNotes("my note", "my tag");
        device.Insert(own);
        device.Insert(new Work(2, "T2", "A"));
        device.Save();

        Assert.True(await MakeSync(path).RestoreAsync(device));
        var first = device.All<Work>().Single(w => w.Ao3Id == 1);
        var second = device.All<Work>().Single(w => w.Ao3Id == 2);
        Assert.Equal("my note", first.Note);
        Assert.Equal(["my tag"], first.PersonalTags);
        Assert.Equal("cloud note", second.Note);
        Assert.Equal(["cloud tag"], second.PersonalTags);
    }

    /// <summary>A backup written before notes and personal tags existed
    /// restores without touching this device's.</summary>
    [Fact]
    public async Task OldBackupWithoutNoteFieldsKeepsLocalNotes()
    {
        var path = MakeTempBackupPath();
        File.WriteAllText(path,
            "{\"works\":[{\"ao3Id\":1,\"title\":\"T\",\"authorName\":\"A\",\"authorUsername\":\"\",\"summary\":\"\",\"rating\":\"Not Rated\"," +
            "\"warnings\":[],\"categories\":[],\"fandoms\":[],\"characters\":[],\"relationships\":[],\"freeforms\":[],\"language\":\"en\"," +
            "\"wordCount\":0,\"chapterCount\":1,\"kudos\":0,\"hits\":0,\"bookmarksCount\":0,\"commentsCount\":0,\"isComplete\":false," +
            "\"savedAt\":\"2025-01-01T00:00:00Z\",\"isFollowed\":false,\"chapters\":[]}],\"bookmarks\":[],\"subscriptions\":[],\"searches\":[]," +
            "\"progress\":[],\"filters\":[],\"hidden\":[],\"timestamp\":\"2025-01-01T00:00:00Z\"}");

        using var device = MakeContext();
        var local = new Work(1, "T", "A");
        local.SetNotes("keep me", "keep");
        device.Insert(local);
        device.Save();

        Assert.True(await MakeSync(path).RestoreAsync(device));
        var work = Assert.Single(device.All<Work>());
        Assert.Equal("keep me", work.Note);
        Assert.Equal(["keep"], work.PersonalTags);
    }

    [Fact]
    public void WorkMultiFolderPersistence()
    {
        using var ctx = MakeContext();
        var work = new Work(999, "Multi Folder Story", "author");
        ctx.Insert(work);

        var folder1 = new CustomFolder("Folder A");
        var folder2 = new CustomFolder("Folder B");
        ctx.Insert(folder1);
        ctx.Insert(folder2);

        work.Folders.Add(folder1);
        work.Folders.Add(folder2);

        ctx.Save();

        // Fetch back and assert
        var fetched = ctx.All<Work>().FirstOrDefault();
        Assert.NotNull(fetched);
        Assert.Equal(2, fetched.Folders.Count);
        Assert.Contains(fetched.Folders, f => f.Name == "Folder A");
        Assert.Contains(fetched.Folders, f => f.Name == "Folder B");

        // Inverse relationship
        var fetchedFolder = ctx.GetFolder("Folder A");
        Assert.NotNull(fetchedFolder);
        Assert.Single(fetchedFolder.Works);
        Assert.Equal(999, fetchedFolder.Works[0].Ao3Id);
    }

    // MARK: - Subscription list sync (fail closed)

    private static void SeedSubscriptionRecords(LibraryStore ctx)
    {
        ctx.Insert(new SubscriptionRecord("work:1", "work", "Fic One") { LastSeenChapterCount = 5 });
        ctx.Insert(new SubscriptionRecord("series:9", "series", "Saga"));
        ctx.TrySave();
    }

    /// <summary>An empty fetch (stale session, markup drift) must never prune the
    /// stored records — a wrong delete also destroys the LastSeenChapterCount
    /// baselines that new-chapter notifications compare against.</summary>
    [Fact]
    public async Task SyncSubscriptionList_EmptyFetchKeepsRecords()
    {
        using var ctx = MakeContext();
        SeedSubscriptionRecords(ctx);
        var client = new PollerFakeClient { SubscriptionsResponse = [] };

        var poller = new SubscriptionPoller(client, ctx, "reader", syncStamps: new InMemoryKeyValueStore());
        await poller.SyncSubscriptionListAsync();

        var remaining = ctx.All<SubscriptionRecord>();
        Assert.Equal(2, remaining.Count);
        Assert.Equal(5, remaining.First(r => r.Key == "work:1").LastSeenChapterCount);
    }

    /// <summary>A non-empty fetch is trusted: records missing from it are pruned
    /// and new ones inserted.</summary>
    [Fact]
    public async Task SyncSubscriptionList_NonEmptyFetchPrunesStaleRecords()
    {
        using var ctx = MakeContext();
        SeedSubscriptionRecords(ctx);
        var client = new PollerFakeClient
        {
            SubscriptionsResponse =
            [
                new AO3Subscription(AO3SubscriptionKind.Work, "1", "Fic One", "alice"),
                new AO3Subscription(AO3SubscriptionKind.User, "carol", "carol", null),
            ],
        };

        var poller = new SubscriptionPoller(client, ctx, "reader", syncStamps: new InMemoryKeyValueStore());
        await poller.SyncSubscriptionListAsync();

        Assert.Equal(new HashSet<string> { "work:1", "user:carol" }, ctx.All<SubscriptionRecord>().Select(r => r.Key).ToHashSet());
    }
}

/// <summary>The Spotlight hook follows the library, not the follow flag, as in
/// Swift's WorkPersistence (RM-016): saving indexes, unfollowing keeps the work
/// indexed, deleting removes it.</summary>
[Collection(GlobalStoreCollection.Name)]
public sealed class SearchIndexHookTests : IDisposable
{
    private sealed class RecordingIndexer : IWorkSearchIndexer
    {
        public readonly List<string> Calls = [];
        public void Index(Work work) { lock (Calls) Calls.Add($"index {work.Ao3Id}"); }
        public void Remove(int ao3Id) { lock (Calls) Calls.Add($"remove {ao3Id}"); }
        public List<string> For(int id) { lock (Calls) return Calls.Where(c => c.EndsWith($" {id}")).ToList(); }
    }

    private readonly RecordingIndexer _indexer = new();

    public SearchIndexHookTests() => LibraryHooks.SearchIndexer = _indexer;

    public void Dispose() => LibraryHooks.SearchIndexer = null;

    private static AO3WorkSummary Summary(int id) => new()
    {
        Id = id, Title = $"Work {id}", Author = "tester", ChapterCount = 1, TotalChapters = 1,
    };

    [Fact]
    public void SavingAnUnfollowedWorkIndexesIt()
    {
        using var store = LibraryStore.OpenInMemory();
        var work = WorkPersistence.UpsertMetadata(Summary(81001), store);
        Assert.False(work.IsFollowed);
        Assert.Equal(["index 81001"], _indexer.For(81001));
    }

    [Fact]
    public void UnfollowingKeepsTheWorkIndexed()
    {
        using var store = LibraryStore.OpenInMemory();
        Assert.True(WorkPersistence.ToggleFollow(Summary(81002), store));
        Assert.False(WorkPersistence.ToggleFollow(Summary(81002), store));
        WorkPersistence.Unfollow(store.GetWork(81002)!, store);
        Assert.DoesNotContain("remove 81002", _indexer.For(81002));
    }

    [Fact]
    public void DeletingAWorkRemovesItFromTheIndex()
    {
        using var store = LibraryStore.OpenInMemory();
        var work = WorkPersistence.UpsertMetadata(Summary(81003), store);
        WorkPersistence.DeleteWork(work, store);
        Assert.Equal(["index 81003", "remove 81003"], _indexer.For(81003));
    }
}
