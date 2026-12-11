namespace Fanficly.Core;

/// <summary>Saving works into the library and the local follow / star / pin /
/// folder / history actions on them.</summary>
public static class WorkPersistence
{
    /// <summary>Where downloaded EPUBs live (Swift: <c>Documents/library</c>).
    /// The app sets it at launch; the default is a folder under LocalAppData.</summary>
    public static string LibraryFolder { get; set; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Fanficly", "library");

    /// <summary>Saves a fully-fetched work: its metadata plus all its chapters,
    /// replacing any chapters already stored.</summary>
    public static Work Upsert(AO3WorkPayload payload, LibraryStore store, bool save = true)
    {
        var work = UpsertMetadata(payload.Summary, store, save: false);
        // New text makes a saved EPUB stale; the caller saves a current one
        // (Save Offline, an import), and until then Export builds from the text (#173).
        RemoveSavedEpub(payload.Summary.Id);

        foreach (var ch in work.Chapters.ToList()) store.Delete(ch);
        foreach (var ch in payload.Chapters)
        {
            var chapter = new Chapter(work, ch.Index, ch.Title, ch.BodyHtml, ch.AoId);
            store.Insert(chapter);
        }
        // Saved for offline again, so restores may update its chapters again.
        SyncDeletions.SetDownloadRemoved(LibrarySyncManager.SharedSettings, work.Ao3Id, removed: false);

        if (save) store.TrySave();
        return work;
    }

    /// <summary>Saves a work opened from a shared, dropped or pasted link (#176):
    /// its metadata and every chapter, so it reads offline. The work is
    /// followed; one already followed keeps when it was saved and followed
    /// (re-sharing a saved story used to move it to the top as if new).</summary>
    public static Work SaveImported(AO3WorkPayload payload, LibraryStore store)
    {
        Work work;
        if (store.GetWork(payload.Summary.Id) is { } saved
            && store.ChaptersOf(saved).Count > payload.Chapters.Count)
        {
            // AO3 now has fewer chapters than the saved copy (the author deleted
            // some): an import never throws away offline text, as
            // DownloadUpdate.Apply and an EPUB import don't.
            work = UpsertMetadata(payload.Summary, store, save: false);
        }
        else
        {
            work = Upsert(payload, store, save: false);
            // The chapters just saved aren't news: move the follow's and the AO3
            // subscription's baselines up with them, never down, as an update does.
            var count = payload.Summary.ChapterCount;
            if (work.LastSeenChapterCount < count) work.LastSeenChapterCount = count;
            if (store.GetSubscription($"work:{work.Ao3Id}") is { } record && record.LastSeenChapterCount < count)
                record.LastSeenChapterCount = count;
        }
        if (!work.IsFollowed)
        {
            work.IsFollowed = true;
            work.FollowedAt = DateTimeOffset.Now;
            // Following now isn't news: alert only for chapters after this.
            work.LastSeenChapterCount = payload.Summary.ChapterCount;
        }
        // AO3 just answered for it, so an earlier follow's failed checks are over (#195).
        work.NoteCheckSucceeded(DateTimeOffset.Now);
        store.TrySave();
        return work;
    }

    /// <summary>Upsert just the metadata (no chapter bodies). Used by the local
    /// follow action, which doesn't need to download the full work.</summary>
    public static Work UpsertMetadata(AO3WorkSummary summary, LibraryStore store, bool save = true)
    {
        var work = store.GetWork(summary.Id);
        if (work is null)
        {
            work = new Work(summary.Id, summary.Title, summary.Author);
            store.Insert(work);
        }

        work.Title = summary.Title;
        work.AuthorName = summary.Author;
        work.AuthorUsername = summary.AuthorUsername;
        work.Summary = summary.Summary;
        work.Rating = summary.Rating;
        work.Warnings = summary.Warnings;
        work.Categories = summary.Categories;
        work.Fandoms = summary.Fandoms;
        work.Characters = summary.Characters;
        work.Relationships = summary.Relationships;
        work.Freeforms = summary.Freeforms;
        work.Language = summary.Language;
        work.WordCount = summary.WordCount;
        work.ChapterCount = summary.ChapterCount;
        work.TotalChapters = summary.TotalChapters;
        work.Kudos = summary.Kudos;
        work.Hits = summary.Hits;
        work.IsComplete = summary.IsComplete;
        work.UpdatedAt = summary.UpdatedAt;

        if (save) store.TrySave();
        // Every library work is searchable, followed or not (Swift: RM-016).
        IndexWork(work);
        return work;
    }

    public static void IndexWork(Work work) => LibraryHooks.SearchIndexer?.Index(work);

    public static void DeindexWork(int ao3Id) => LibraryHooks.SearchIndexer?.Remove(ao3Id);

    public static bool IsFollowed(int workId, LibraryStore store) => store.GetWork(workId)?.IsFollowed ?? false;

    /// <summary>Toggle the local follow flag, persisting metadata if needed.
    /// Returns the new follow state.</summary>
    public static bool ToggleFollow(AO3WorkSummary summary, LibraryStore store)
    {
        var work = UpsertMetadata(summary, store, save: false);
        work.IsFollowed = !work.IsFollowed;
        if (work.IsFollowed)
        {
            // Following a work deleted a moment ago keeps it (#169); an
            // unfollow leaves its waiting delete alone.
            UndoQueue.Shared.Cancel(UndoQueue.Keys.Work(work.Ao3Id));
            work.FollowedAt = DateTimeOffset.Now;
            work.LastSeenChapterCount = summary.ChapterCount;
            // A follow starts unchecked: an earlier follow's failed checks (or
            // one that worked months ago) say nothing about this one (#195).
            work.LastCheckedAt = null;
            work.LastSucceededAt = null;
            work.CheckFailures = 0;
            work.LastCheckFailure = null;
            // Following opts into the poller's new-chapter alerts — the one
            // notification source that works fully logged out — so this is the
            // moment to ask for permission, not the login-gated Subscriptions tab.
            NotificationsAuthorization.RequestAfterFollow();
        }
        else
        {
            work.FollowedAt = null;
        }
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
        return work.IsFollowed;
    }

    /// <summary>The Library row's Unfollow action (offered on in-progress works).</summary>
    public static void Unfollow(Work work, LibraryStore store)
    {
        work.IsFollowed = false;
        work.FollowedAt = null;
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
    }

    /// <summary>Star / unstar a saved work. Returns the new state.</summary>
    public static bool ToggleStar(Work work, LibraryStore store)
    {
        work.IsStarred = !work.IsStarred;
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
        return work.IsStarred;
    }

    /// <summary>Pin / unpin a saved work (pinned works sort first). Returns the new state.</summary>
    public static bool TogglePin(Work work, LibraryStore store)
    {
        work.IsPinned = !work.IsPinned;
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
        return work.IsPinned;
    }

    /// <summary>Saves the reader's own note and tags on a work (RM-009).</summary>
    public static void SetNotes(Work work, string note, string tagsText, LibraryStore store)
    {
        work.SetNotes(note, tagsText);
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
    }

    /// <summary>Removes a work from the library, with its downloaded EPUB, and
    /// records the deletion so sync carries it to the other devices.</summary>
    public static void DeleteWork(Work work, LibraryStore store)
    {
        LibrarySyncManager.RecordDeletionShared(DeletionKind.Work, work.Ao3Id);
        RemoveWork(work, store);
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
    }

    /// <summary>Removes a work with its downloaded EPUB and search-index entry,
    /// without saving or recording a deletion (a restore applying another
    /// device's delete uses it).</summary>
    internal static void RemoveWork(Work work, LibraryStore store)
    {
        if (EpubPath(work.Ao3Id) is { } path)
        {
            try { File.Delete(path); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
        DeindexWork(work.Ao3Id);
        // A work saved again later starts fresh: another device's chapters may restore.
        SyncDeletions.SetDownloadRemoved(LibrarySyncManager.SharedSettings, work.Ao3Id, removed: false);
        // The Continue reading widget and the jump list mustn't keep its title (#209).
        LibraryHooks.ClearWidgetProgress?.Invoke(work.Ao3Id);
        store.Delete(work);
    }

    /// <summary>Deletes the offline copy (EPUB and stored chapters); the work
    /// stays in the library and reads on demand. Marked on this device so a
    /// restore doesn't put the chapters back from another device's copy and
    /// offer to re-download it.</summary>
    public static void RemoveDownload(Work work, LibraryStore store)
    {
        if (EpubPath(work.Ao3Id) is { } path)
        {
            try { File.Delete(path); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { LibraryHooks.Log?.Invoke($"Removing {path} failed: {e.Message}"); }
        }
        foreach (var chapter in work.Chapters.ToList()) store.Delete(chapter);
        SyncDeletions.SetDownloadRemoved(LibrarySyncManager.SharedSettings, work.Ao3Id, removed: true);
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
    }

    // MARK: - Folders

    /// <summary>Creates a folder named <paramref name="name"/> (trimmed) unless
    /// one exists, optionally putting <paramref name="work"/> in the new folder.
    /// Returns the new folder, or null for a blank or taken name.</summary>
    public static CustomFolder? CreateFolder(string name, LibraryStore store, Work? work = null)
    {
        var trimmed = name.Trim();
        if (trimmed.Length == 0) return null;
        if (store.GetFolder(trimmed) is not null) return null;
        var folder = new CustomFolder(trimmed);
        store.Insert(folder);
        work?.Folders.Add(folder);
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
        return folder;
    }

    /// <summary>Deletes a folder; its works stay in the library.</summary>
    public static void DeleteFolder(CustomFolder folder, LibraryStore store)
    {
        LibrarySyncManager.RecordDeletionShared(DeletionKind.Folder, folder.Name);
        store.Delete(folder);
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
    }

    /// <summary>Adds the work to the folder, or removes it when already there.
    /// Returns whether the work is now in the folder.</summary>
    public static bool ToggleFolder(Work work, CustomFolder folder, LibraryStore store)
    {
        var nowIn = !work.Folders.Contains(folder);
        if (nowIn) work.Folders.Add(folder);
        else work.Folders.Remove(folder);
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
        return nowIn;
    }

    /// <summary>Takes works out of a folder (the folder view's multi-select remove).</summary>
    public static void RemoveFromFolder(IEnumerable<Work> works, CustomFolder folder, LibraryStore store)
    {
        foreach (var work in works) work.Folders.Remove(folder);
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
        LibraryHooks.UpdateWidgetData?.Invoke(store);
    }

    /// <summary>Takes a work out of every folder.</summary>
    public static void ClearFolders(Work work, LibraryStore store)
    {
        work.Folders.Clear();
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
    }

    // MARK: - Recently viewed

    /// <summary>Record (or bump to "now") a work in the recently-viewed history,
    /// keeping its details for the row; then trim the list to the newest
    /// <paramref name="limit"/>.</summary>
    public static void RecordView(AO3WorkSummary summary, LibraryStore store, int limit = 50)
    {
        // History rows open the AO3 work page, which an imported book that
        // isn't on AO3 doesn't have; it stays in the Library instead.
        if (EpubImport.IsLocalWork(summary.Id)) return;
        if (store.GetRecentlyViewed(summary.Id) is { } existing)
        {
            existing.ViewedAt = DateTimeOffset.Now;
            existing.Update(summary);
        }
        else
        {
            store.Insert(new RecentlyViewed(summary));
        }
        Trim(store, limit);
    }

    /// <summary>Overload for Library reads, which carry a <see cref="Work"/>.</summary>
    public static void RecordView(Work work, LibraryStore store, int limit = 50) =>
        RecordView(work.ToSummary(), store, limit);

    private static void Trim(LibraryStore store, int limit)
    {
        var all = store.RecentlyViewedNewestFirst();
        if (all.Count > limit)
            foreach (var stale in all.Skip(limit)) store.Delete(stale);
        store.TrySave();
    }

    /// <summary>Removes entries from the history (swipe / Edit-mode delete),
    /// and the last-read entry when it's one of them (#209).</summary>
    public static void RemoveViews(IEnumerable<RecentlyViewed> items, LibraryStore store)
    {
        foreach (var item in items.ToList())
        {
            LibraryHooks.ClearWidgetProgress?.Invoke(item.Ao3Id);
            store.Delete(item);
        }
        store.TrySave();
    }

    /// <summary>Clears the whole history, and the last-read entry with it
    /// (whichever work it names), so the Continue reading widget and the jump
    /// list don't keep showing what was read (#209). Nothing is deleted from
    /// AO3 or the library, and saved reading places stay.</summary>
    public static void ClearRecentlyViewed(LibraryStore store)
    {
        foreach (var item in store.All<RecentlyViewed>().ToList()) store.Delete(item);
        LibraryHooks.ClearWidgetProgress?.Invoke(null);
        store.TrySave();
    }

    // MARK: - Followed authors

    public static bool IsAuthorFollowed(string username, LibraryStore store)
    {
        if (username.Length == 0) return false;
        return store.GetFollowedAuthor(username) is not null;
    }

    /// <summary>Toggle following an author. <paramref name="seedWorkIds"/> are the
    /// work ids currently visible for the author at follow time, recorded so the
    /// poller doesn't alert for already-published works on its first check.
    /// An empty username (anonymous byline) can't be followed. Returns the new
    /// follow state.</summary>
    public static bool ToggleFollowAuthor(string username, string displayName, LibraryStore store,
                                          IReadOnlyList<int>? seedWorkIds = null)
    {
        if (username.Length == 0) return false;
        if (store.GetFollowedAuthor(username) is { } existing)
        {
            store.Delete(existing);
            store.TrySave();
            LibrarySyncManager.QueueBackupShared(store);
            return false;
        }
        store.Insert(new FollowedAuthor(
            username,
            displayName.Length == 0 ? username : displayName,
            knownWorkIds: seedWorkIds ?? []));
        store.TrySave();
        LibrarySyncManager.QueueBackupShared(store);
        NotificationsAuthorization.RequestAfterFollow(); // see ToggleFollow
        return true;
    }

    // MARK: - Result-row badges (RM-002)

    /// <summary>Badges for one page of search/browse results, keyed by work id
    /// (Swift: <c>WorkPersistence.resultBadges(for:in:)</c>). The store is an
    /// in-memory identity map, so each id is a dictionary lookup, not a query.</summary>
    public static Dictionary<int, ResultBadge> ResultBadges(IEnumerable<AO3WorkSummary> works, LibraryStore store)
    {
        var badges = new Dictionary<int, ResultBadge>();
        foreach (var work in works)
        {
            if (ResultBadgeFor(work, store) is { } badge) badges[work.Id] = badge;
        }
        return badges;
    }

    /// <summary>One result's badge, from its saved <see cref="Work"/>, its
    /// <see cref="ReadingProgress"/> and, for a story read without saving,
    /// its <see cref="ReadingStat"/>'s furthest point.</summary>
    public static ResultBadge? ResultBadgeFor(AO3WorkSummary work, LibraryStore store)
    {
        var saved = store.GetWork(work.Id);
        // The saved position, as the Library row shows it; a story read
        // without saving only has its stats row's furthest point.
        double? progress = null;
        int? chapterReached = null;
        var isComplete = work.IsComplete;
        if (saved?.LastReadProgress is { } own && own > 0)
        {
            progress = own;
            // Only the saved position comes with the chapter it was saved at;
            // a stats row's furthest point has none.
            chapterReached = saved.LastReadChapter;
        }
        else if (store.GetReadingStat(work.Id) is { MaxProgress: > 0 } stat)
        {
            progress = stat.MaxProgress;
            // A furthest point from before the work was completed was measured
            // against fewer chapters: it's only finished once the row itself
            // knows the work is complete.
            isComplete = work.IsComplete && stat.WorkIsComplete;
        }
        return ResultBadgeFor(
            inLibrary: saved is not null,
            started: store.GetReadingProgress(work.Id) is not null || saved?.LastReadAt is not null,
            progress: progress,
            isComplete: isComplete,
            chapterReached: chapterReached,
            chaptersPosted: work.ChapterCount);
    }

    /// <summary>The pure mapping behind a result row's badge (Swift:
    /// <c>WorkPersistence.resultBadge(inLibrary:started:progress:isComplete:)</c>).
    /// Reading status wins over "In Library"; "Finished" and "Caught up" use the
    /// Library row's rule (<see cref="ReadingCompletion"/>): 95% of a complete
    /// work is finished, the end of a work in progress is only caught up (#171).
    /// Chapters posted after the one reached bring the percent back down.</summary>
    public static ResultBadge? ResultBadgeFor(bool inLibrary, bool started, double? progress, bool isComplete,
                                              int? chapterReached = null, int chaptersPosted = 0)
    {
        if (progress is { } raw && double.IsFinite(raw) && raw > 0)
        {
            var p = ReadingCompletion.Progress(raw, chapterReached, chaptersPosted);
            return ReadingCompletion.Of(p, isComplete) switch
            {
                ReadingCompletionKind.Finished => ResultBadge.Finished,
                ReadingCompletionKind.CaughtUp => ResultBadge.CaughtUp,
                _ => ResultBadge.Read(Math.Clamp((int)(p * 100), 1, 99)),
            };
        }
        if (started) return ResultBadge.Started;
        return inLibrary ? ResultBadge.InLibrary : null;
    }

    // MARK: - EPUB files

    /// <summary>Where a work's EPUB is (or will be) stored.</summary>
    public static string EpubTargetPath(int workId) => Path.Combine(LibraryFolder, $"{workId}.epub");

    /// <summary>The saved EPUB's path (AO3's download or an imported book), or
    /// null when there's no file. Only Export reads it (#173); Downloaded
    /// doesn't depend on it, since Settings → Storage can remove them all.</summary>
    public static string? EpubPath(int workId)
    {
        var path = EpubTargetPath(workId);
        return File.Exists(path) ? path : null;
    }

    // MARK: - Works gone from AO3

    /// <summary>AO3 answered 404: the work was deleted there. A story imported
    /// from an EPUB (a Google Drive archive, say) keeps its AO3 id after that,
    /// so it still reads here from its saved text, but AO3 has nothing to give.</summary>
    public static bool IsGoneFromAO3(Exception e) => e is AO3Exception { Kind: AO3ErrorKind.Http, Status: 404 };

    /// <summary>A download of a work AO3 no longer has, with no copy of its
    /// text on this PC or in the sync folder's backup.</summary>
    public sealed class GoneFromAO3Exception() : Exception(
        "AO3 doesn't have this work anymore, and there's no copy of its text on this PC or in your synced backup.");

    /// <summary>Where a download got a work's chapter text: AO3's current copy
    /// (<see cref="Payload"/>), or, when AO3 no longer has the work, the text
    /// another device put in the synced backup (<see cref="BackedUp"/>).</summary>
    public sealed record OfflineText(AO3WorkPayload? Payload, IReadOnlyList<ChapterBackup>? BackedUp);

    /// <summary>The chapter text for downloading a work: AO3's, or the synced
    /// backup's when AO3 no longer has the work (<see cref="GoneFromAO3Exception"/>
    /// when that has none either). Any other failure is AO3's own.</summary>
    public static async Task<OfflineText> OfflineTextAsync(IAO3Client client, int workId, CancellationToken ct = default)
    {
        try
        {
            return new OfflineText(await client.FetchWorkAsync(workId, ct), null);
        }
        catch (Exception e) when (IsGoneFromAO3(e))
        {
            var chapters = LibrarySyncManager.Shared is { } sync ? await sync.BackedUpChaptersAsync(workId, ct) : null;
            return chapters is null ? throw new GoneFromAO3Exception() : new OfflineText(null, chapters);
        }
    }

    /// <summary>Saves <paramref name="text"/> as the work's chapters, and saves.</summary>
    public static void Save(OfflineText text, Work work, LibraryStore store)
    {
        if (text.Payload is { } payload) Upsert(payload, store);
        else if (text.BackedUp is { } chapters) SaveBackedUpText(chapters, work, store);
    }

    /// <summary>Saves chapter text from the synced backup as the work's
    /// chapters, as a restore does, and saves. Like saving AO3's text, it
    /// undoes an earlier Remove Download on this PC.</summary>
    public static void SaveBackedUpText(IReadOnlyList<ChapterBackup> chapters, Work work, LibraryStore store)
    {
        // The text is new here; a saved EPUB would be older (#173).
        RemoveSavedEpub(work.Ao3Id);
        foreach (var ch in work.Chapters.ToList()) store.Delete(ch);
        foreach (var ch in chapters) store.Insert(new Chapter(work, ch.Index, ch.Title, ch.BodyHtml, ch.AoId));
        work.ChapterCount = Math.Max(work.ChapterCount, chapters.Count);
        SyncDeletions.SetDownloadRemoved(LibrarySyncManager.SharedSettings, work.Ao3Id, removed: false);
        store.TrySave();
    }

    /// <summary>AO3's EPUB, when AO3 still has the work. One it no longer has
    /// isn't a failure: the saved text is the offline copy, and Export builds
    /// an EPUB from it (#173).</summary>
    public static async Task DownloadEpubIfOnAO3Async(IAO3Client client, int workId, CancellationToken ct = default)
    {
        try { await client.DownloadEpubAsync(workId, ct); }
        catch (Exception e) when (IsGoneFromAO3(e)) { }
    }

    /// <summary>Deletes one work's saved EPUB, if there is one.</summary>
    public static void RemoveSavedEpub(int workId)
    {
        if (EpubPath(workId) is not { } path) return;
        try { File.Delete(path); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { LibraryHooks.Log?.Invoke($"Removing {path} failed: {e.Message}"); }
    }

    /// <summary>Downloaded means the story's text is saved on this PC, so it
    /// reads offline (#173). The EPUB file is an extra copy for Export: a
    /// restore doesn't bring it back and Settings → Storage can remove them
    /// all, and neither should make a readable story look not downloaded.</summary>
    public static bool IsDownloaded(Work work) => work.Chapters.Count > 0;

    public static bool IsDownloaded(int workId, LibraryStore store) =>
        store.GetWork(workId) is { } work && IsDownloaded(work);

    /// <summary>How many saved EPUBs there are and how many bytes they take,
    /// for Settings → Storage.</summary>
    public static EpubStorage SavedEpubStorage(string? folder = null)
    {
        int count = 0;
        long bytes = 0;
        foreach (var file in SavedEpubFiles(folder))
        {
            try { bytes += new FileInfo(file).Length; count++; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
        return new EpubStorage(count, bytes);
    }

    /// <summary>Deletes every saved EPUB (Settings → Storage). The saved chapter
    /// text stays, so every story still reads offline, shows as Downloaded and
    /// exports (Export builds the EPUB from the text). Returns how many it removed.</summary>
    public static int RemoveAllSavedEpubs(string? folder = null)
    {
        var removed = 0;
        foreach (var file in SavedEpubFiles(folder))
        {
            try { File.Delete(file); removed++; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { LibraryHooks.Log?.Invoke($"Removing {file} failed: {e.Message}"); }
        }
        return removed;
    }

    /// <summary>AO3 downloads only: an imported book that isn't on AO3 (a
    /// negative id) keeps its file, the only copy of the original with its
    /// pictures, which nothing can download again.</summary>
    private static IEnumerable<string> SavedEpubFiles(string? folder)
    {
        var dir = folder ?? LibraryFolder;
        if (!Directory.Exists(dir)) return [];
        try
        {
            return Directory.GetFiles(dir)
                .Where(f => string.Equals(Path.GetExtension(f), ".epub", StringComparison.OrdinalIgnoreCase))
                .Where(f => !(int.TryParse(Path.GetFileNameWithoutExtension(f), out var id) && EpubImport.IsLocalWork(id)))
                .ToList();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return []; }
    }
}

/// <summary>The saved EPUBs' count and total size (Settings → Storage).</summary>
public readonly record struct EpubStorage(int Count, long Bytes);

public enum ResultBadgeKind { Finished, Percent, Started, InLibrary, CaughtUp }

/// <summary>The small status badge on a search or browse result row (Swift:
/// <c>ResultBadge</c>): Finished, a percent read, Started (opened, no fraction
/// known yet), or In Library.</summary>
public readonly record struct ResultBadge(ResultBadgeKind Kind, int Percent = 0)
{
    public static ResultBadge Finished => new(ResultBadgeKind.Finished);
    /// <summary>Read to the latest chapter of a work in progress (#171).</summary>
    public static ResultBadge CaughtUp => new(ResultBadgeKind.CaughtUp);
    public static ResultBadge Started => new(ResultBadgeKind.Started);
    public static ResultBadge InLibrary => new(ResultBadgeKind.InLibrary);
    public static ResultBadge Read(int percent) => new(ResultBadgeKind.Percent, percent);

    public string Text => Kind switch
    {
        ResultBadgeKind.Finished => "Finished",
        ResultBadgeKind.CaughtUp => "Caught up",
        ResultBadgeKind.Percent => $"{Percent}%",
        ResultBadgeKind.Started => "Started",
        _ => "In Library",
    };

    public string AccessibilityLabel => Kind switch
    {
        ResultBadgeKind.Finished => "Finished reading",
        ResultBadgeKind.CaughtUp => "Caught up on the latest chapter",
        ResultBadgeKind.Percent => $"{Percent} percent read",
        ResultBadgeKind.Started => "Started reading",
        _ => "In your Library",
    };

    /// <summary>SF Symbol name, mapped by the app's <c>Symbols</c>.</summary>
    public string Symbol => Kind switch
    {
        ResultBadgeKind.Finished => "checkmark.circle.fill",
        ResultBadgeKind.CaughtUp => "checkmark.circle",
        ResultBadgeKind.InLibrary => "books.vertical",
        _ => "book",
    };
}
