using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>The background poll: one queue of every followed thing, oldest
/// check first, a save after each record, a clean stop on cancellation, and
/// the right notification for each kind of news.</summary>
public sealed class SubscriptionPollerTests
{
    private static readonly DateTimeOffset T0 = DateTimeOffset.FromUnixTimeSeconds(1_780_000_000);

    private static AO3WorkSummary Summary(int id, string title = "") => new() { Id = id, Title = title };

    [Fact]
    public async Task FullPoll_ChecksEveryKindOldestFirst()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:10", "work", "Sub") { LastSeenChapterCount = 2, LastCheckedAt = T0.AddHours(-1) });
        store.Insert(new SubscriptionRecord("series:9", "series", "Saga")); // not a work: never checked
        store.Insert(new Work(20, "Followed", "A") { IsFollowed = true, LastSeenChapterCount = 4, LastCheckedAt = T0.AddHours(-3) });
        store.Insert(new Work(21, "Saved only", "A"));                       // not followed: never checked
        store.Insert(new FollowedAuthor("never-checked", "Never", knownWorkIds: [1]));
        store.Save();

        var client = new PollerFakeClient
        {
            SubscriptionsResponse = [new AO3Subscription(AO3SubscriptionKind.Work, "10", "Sub", "x"),
                                     new AO3Subscription(AO3SubscriptionKind.Series, "9", "Saga", null)],
        };
        client.ChapterCounts[10] = 3;
        client.ChapterCounts[20] = 6;
        client.AuthorWorks["never-checked"] = [Summary(1), Summary(2, "Brand New")];
        var notifier = new RecordingNotifier();

        var posted = await new SubscriptionPoller(client, store, "reader", notifier, new InMemoryKeyValueStore()).RunFullPollAsync();

        // Never checked first, then the oldest stamp.
        Assert.Equal(["author:never-checked", "work:20", "work:10"], client.Requests);
        Assert.Equal(3, posted);
        Assert.Equal(3, notifier.Posted.Count);

        var authorNote = notifier.Posted[0];
        Assert.Equal("Never", authorNote.Title);
        Assert.Equal("New work: Brand New", authorNote.Body);
        Assert.Equal("author-Never-newwork-2", authorNote.Identifier);
        Assert.Equal("newWork", authorNote.Payload["kind"]);
        Assert.Equal("2", authorNote.Payload["workId"]);

        var followedNote = notifier.Posted[1];
        Assert.Equal(("Followed", "2 new chapters posted (6 total)", "work-20-update-6"),
                     (followedNote.Title, followedNote.Body, followedNote.Identifier));
        Assert.Equal("newChapters", followedNote.Payload["kind"]);
        Assert.Equal("1 new chapter posted (3 total)", notifier.Posted[2].Body);

        // Baselines advanced and every record stamped — and saved.
        Assert.Equal(6, store.GetWork(20)!.LastSeenChapterCount);
        Assert.Equal(3, store.GetSubscription("work:10")!.LastSeenChapterCount);
        Assert.Equal([1, 2], store.GetFollowedAuthor("never-checked")!.KnownWorkIds.Order());
        Assert.NotNull(store.GetFollowedAuthor("never-checked")!.LastCheckedAt);
        Assert.Null(store.GetWork(21)!.LastCheckedAt);
        Assert.False(store.HasChanges);
    }

    [Fact]
    public async Task FullPoll_FetchesAWorkThatsSubscribedAndFollowedOnce()
    {
        // #148: one request per work id per run, one notification, and both
        // records take the new baseline and stamp.
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:10", "work", "Sub name") { LastSeenChapterCount = 2, LastCheckedAt = T0 });
        store.Insert(new Work(10, "Both", "A") { IsFollowed = true, LastSeenChapterCount = 4, LastCheckedAt = T0.AddHours(-2) });
        store.Insert(new Work(20, "Followed", "A") { IsFollowed = true, LastSeenChapterCount = 1, LastCheckedAt = T0.AddHours(-1) });
        store.Save();
        var client = new PollerFakeClient
        {
            SubscriptionsResponse = [new AO3Subscription(AO3SubscriptionKind.Work, "10", "Sub name", "x")],
        };
        client.ChapterCounts[10] = 5;
        client.ChapterCounts[20] = 1;
        var notifier = new RecordingNotifier();

        var posted = await new SubscriptionPoller(client, store, "reader", notifier, new InMemoryKeyValueStore()).RunFullPollAsync();

        // Work 10 is queued by its staler record, the follow.
        Assert.Equal(["work:10", "work:20"], client.Requests);
        Assert.Equal(1, posted);
        var note = Assert.Single(notifier.Posted);
        // Against the higher baseline: the follow had already seen chapter 4.
        Assert.Equal(("Both", "1 new chapter posted (5 total)"), (note.Title, note.Body));
        Assert.Equal(5, store.GetSubscription("work:10")!.LastSeenChapterCount);
        Assert.Equal(5, store.GetWork(10)!.LastSeenChapterCount);
        Assert.True(store.GetSubscription("work:10")!.LastCheckedAt > T0);
        Assert.True(store.GetWork(10)!.LastCheckedAt > T0);
    }

    [Fact]
    public async Task ACheckRefreshesLibraryCountsAndUpdatedDates()
    {
        // #197: the Library row and the widget follow the toast. A followed
        // work and a saved work only subscribed both take AO3's counts and
        // Updated date; the subscription keeps the date for the widget's order.
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:10", "work", "Sub") { LastSeenChapterCount = 11 });
        store.Insert(new Work(10, "Saved, subscribed", "A") { ChapterCount = 11, TotalChapters = 12 });
        store.Insert(new Work(20, "Followed", "A") { IsFollowed = true, LastSeenChapterCount = 11, ChapterCount = 11, TotalChapters = 12 });
        store.Insert(new Work(30, "Follows, check fails", "A") { IsFollowed = true, LastSeenChapterCount = 4, ChapterCount = 4 });
        store.Save();
        var updated = T0.AddDays(-1);
        var client = new PollerFakeClient();
        client.Metadata[10] = new AO3WorkMetadata(10, 12, 12, updated);
        client.Metadata[20] = new AO3WorkMetadata(20, 12, 12, updated);
        var notifier = new RecordingNotifier();

        var posted = await new SubscriptionPoller(client, store, "reader", notifier, new InMemoryKeyValueStore())
            .CheckWorksForNewChaptersAsync();

        Assert.Equal(2, posted);
        foreach (var id in new[] { 10, 20 })
        {
            var work = store.GetWork(id)!;
            Assert.Equal((12, (int?)12, true, (DateTimeOffset?)updated),
                         (work.ChapterCount, work.TotalChapters, work.IsComplete, work.UpdatedAt));
        }
        Assert.Equal(updated, store.GetSubscription("work:10")!.UpdatedAt);
        // A failed check (here a 404) leaves the row alone.
        Assert.Equal((4, (DateTimeOffset?)null), (store.GetWork(30)!.ChapterCount, store.GetWork(30)!.UpdatedAt));
        Assert.False(store.HasChanges);
    }

    [Fact]
    public async Task ManualCheckFetchesAWorkThatsSubscribedAndFollowedOnce()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:10", "work", "Sub name") { LastSeenChapterCount = 2 });
        store.Insert(new Work(10, "Both", "A") { IsFollowed = true, LastSeenChapterCount = 2 });
        store.Save();
        var client = new PollerFakeClient();
        client.ChapterCounts[10] = 5;
        var notifier = new RecordingNotifier();

        var posted = await new SubscriptionPoller(client, store, "reader", notifier).CheckWorksForNewChaptersAsync();

        Assert.Equal(["work:10"], client.Requests);
        Assert.Equal(1, posted);
        Assert.Equal("3 new chapters posted (5 total)", Assert.Single(notifier.Posted).Body);
        Assert.Equal(5, store.GetSubscription("work:10")!.LastSeenChapterCount);
        Assert.Equal(5, store.GetWork(10)!.LastSeenChapterCount);
    }

    [Fact]
    public async Task FullPoll_LoggedOutSkipsAccountSubscriptions()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:10", "work", "Sub") { LastSeenChapterCount = 2 });
        store.Insert(new Work(20, "Followed", "A") { IsFollowed = true, LastSeenChapterCount = 4 });
        store.Save();
        var client = new PollerFakeClient();
        client.ChapterCounts[10] = 9;
        client.ChapterCounts[20] = 4;

        var posted = await new SubscriptionPoller(client, store, username: null, new RecordingNotifier()).RunFullPollAsync();

        Assert.Equal(["work:20"], client.Requests);
        Assert.Equal(0, posted); // no new chapters on the followed work
    }

    [Fact]
    public async Task FailedChecksAreStillStampedSoTheyDontHogTheQueue()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new Work(404, "Deleted on AO3", "A") { IsFollowed = true, LastSeenChapterCount = 1 });
        store.Insert(new SubscriptionRecord("work:bad", "work", "Malformed key"));
        store.Save();
        var client = new PollerFakeClient { SubscriptionsError = AO3Exception.Unauthorized() };

        Assert.Equal(0, await new SubscriptionPoller(client, store, "reader", syncStamps: new InMemoryKeyValueStore()).RunFullPollAsync());
        Assert.NotNull(store.GetWork(404)!.LastCheckedAt);
        Assert.NotNull(store.GetSubscription("work:bad")!.LastCheckedAt);
        Assert.Equal(1, store.GetWork(404)!.LastSeenChapterCount);
        // A failed subscription-list fetch never prunes.
        Assert.Equal(1, store.Count<SubscriptionRecord>());
    }

    /// <summary>A follow that can never be checked (a restricted work followed
    /// while signed out) must not read "checked just now" (#195): every attempt
    /// still moves the rotation stamp, but the row goes by the last check that
    /// worked and, after two failures in a row, says why.</summary>
    [Fact]
    public async Task FailedChecksKeepTheLastSuccessAndSayWhy()
    {
        using var store = LibraryStore.OpenInMemory();
        var work = new Work(7, "Locked", "A") { IsFollowed = true };
        var author = new FollowedAuthor("gone", "Gone");
        store.Insert(work);
        store.Insert(author);
        store.Save();
        var client = new PollerFakeClient();
        client.ChapterCounts[7] = 3;
        client.AuthorWorks["gone"] = [];
        var poller = new SubscriptionPoller(client, store, null);

        await poller.CheckFollowedWorksAsync();
        await poller.CheckFollowedAuthorsAsync();
        var worked = Assert.IsType<DateTimeOffset>(work.LastSucceededAt);
        Assert.Equal(CheckStatus.Checked(worked), work.CurrentCheckStatus());
        Assert.Equal(CheckStatus.Checked(author.LastSucceededAt!.Value), author.CurrentCheckStatus());

        client.WorkErrors[7] = AO3Exception.Unauthorized();
        client.AuthorWorks.Remove("gone"); // a 404
        await poller.CheckFollowedWorksAsync();
        await poller.CheckFollowedAuthorsAsync();
        // One failure is just AO3 having a bad minute.
        Assert.Equal(1, work.CheckFailures);
        Assert.Equal(CheckStatus.Checked(worked), work.CurrentCheckStatus());
        Assert.True(work.LastCheckedAt >= worked);

        await poller.CheckFollowedWorksAsync();
        await poller.CheckFollowedAuthorsAsync();
        Assert.Equal(CheckStatus.Failing(CheckFailure.SignIn), work.CurrentCheckStatus());
        Assert.Equal(CheckStatus.Failing(CheckFailure.NotFound), author.CurrentCheckStatus());
        Assert.Equal(worked, work.LastSucceededAt);

        // The next check that works clears it.
        client.WorkErrors.Clear();
        await poller.CheckFollowedWorksAsync();
        Assert.Equal(0, work.CheckFailures);
        Assert.Null(work.LastCheckFailure);
        Assert.Equal(CheckStatus.Checked(work.LastSucceededAt!.Value), work.CurrentCheckStatus());
    }

    /// <summary>Following a work again starts it unchecked (#195).</summary>
    [Fact]
    public void RefollowClearsCheckStatus()
    {
        using var store = LibraryStore.OpenInMemory();
        var summary = new AO3WorkSummary { Id = 3, Title = "Again" };
        WorkPersistence.ToggleFollow(summary, store);
        var work = store.GetWork(3)!;
        work.LastCheckedAt = T0;
        work.NoteCheckFailed(CheckFailure.SignIn);
        work.NoteCheckFailed(CheckFailure.SignIn);
        Assert.False(WorkPersistence.ToggleFollow(summary, store));
        Assert.True(WorkPersistence.ToggleFollow(summary, store));
        Assert.Null(work.CurrentCheckStatus());
        Assert.Null(work.LastCheckedAt);
    }

    /// <summary>A subscription's failures are counted like a follow's, and a record
    /// from before #195 (an attempt stamp, nothing else) still shows it.</summary>
    [Fact]
    public async Task CheckStatus_SubscriptionsAndOlderRecords()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:5", "work", "Fic"));
        store.Save();
        var client = new PollerFakeClient();
        client.WorkErrors[5] = AO3Exception.Http(503);
        var poller = new SubscriptionPoller(client, store, "reader", syncStamps: new InMemoryKeyValueStore());
        await poller.CheckForNewChaptersAsync();
        await poller.CheckForNewChaptersAsync();
        Assert.Equal(CheckStatus.Failing(CheckFailure.Other), store.GetSubscription("work:5")!.CurrentCheckStatus());

        var attempted = T0;
        Assert.Equal(CheckStatus.Checked(attempted), CheckStatus.Of(attempted, null, 0, null));
        // One failure with no success on record: nothing to vouch for.
        Assert.Null(CheckStatus.Of(attempted, null, 1, "signIn"));
        Assert.Null(CheckStatus.Of(null, null, 0, null));
        // An unknown kind (a newer app's) reads as a plain failure.
        Assert.Equal(CheckStatus.Failing(CheckFailure.Other), CheckStatus.Of(attempted, attempted, 3, "later"));
    }

    /// <summary>A run with the list synced in the last day goes straight to the
    /// checks (#150): with hundreds of subscriptions the list walk was the whole
    /// background run.</summary>
    [Fact]
    public async Task FullPoll_FreshListSyncSkipsTheListWalk()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:10", "work", "Sub") { LastSeenChapterCount = 2 });
        store.Save();
        var client = new PollerFakeClient { SubscriptionsResponse = [new AO3Subscription(AO3SubscriptionKind.Work, "10", "Sub", "x")] };
        client.ChapterCounts[10] = 2;
        var poller = new SubscriptionPoller(client, store, "reader", syncStamps: new InMemoryKeyValueStore());
        await poller.SyncSubscriptionListAsync();
        Assert.Equal(1, client.SubscriptionsFetchCount);
        Assert.False(poller.ListSyncIsDue());

        await poller.RunFullPollAsync();

        Assert.Equal(1, client.SubscriptionsFetchCount);
        Assert.Equal(["work:10"], client.Requests);
    }

    /// <summary>With no sync yet, or the last one a day old, a run syncs the list
    /// once and stamps it, so the next run skips it.</summary>
    [Fact]
    public async Task FullPoll_SyncsTheListOnceADay()
    {
        using var store = LibraryStore.OpenInMemory();
        var client = new PollerFakeClient { SubscriptionsResponse = [new AO3Subscription(AO3SubscriptionKind.Work, "7", "New Sub", "dana")] };
        client.ChapterCounts[7] = 1;
        var poller = new SubscriptionPoller(client, store, "reader", syncStamps: new InMemoryKeyValueStore());
        Assert.True(poller.ListSyncIsDue());

        await poller.RunFullPollAsync();
        Assert.Equal(1, client.SubscriptionsFetchCount);
        Assert.Equal(["work:7"], store.All<SubscriptionRecord>().Select(r => r.Key));

        await poller.RunFullPollAsync();
        Assert.Equal(1, client.SubscriptionsFetchCount);

        Assert.True(poller.ListSyncIsDue(DateTimeOffset.Now + SubscriptionPoller.ListSyncInterval + TimeSpan.FromMinutes(1)));
    }

    /// <summary>A failed list walk is stamped too, so a list too long for one
    /// background run isn't retried, and cut off, every run.</summary>
    [Fact]
    public async Task FullPoll_FailedListSyncWaitsADayToo()
    {
        using var store = LibraryStore.OpenInMemory();
        var client = new PollerFakeClient { SubscriptionsError = AO3Exception.Network("offline") };
        var poller = new SubscriptionPoller(client, store, "reader", syncStamps: new InMemoryKeyValueStore());

        await poller.RunFullPollAsync();
        await poller.RunFullPollAsync();

        Assert.Equal(1, client.SubscriptionsFetchCount);
    }

    /// <summary>A list that ran past the 50-page ceiling is missing real
    /// subscriptions (#150): it adds and updates what it read, but deletes nothing.</summary>
    [Fact]
    public async Task IncompleteListPrunesNothing()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new SubscriptionRecord("work:1", "work", "Fic One") { LastSeenChapterCount = 5 });
        store.Insert(new SubscriptionRecord("series:9", "series", "Saga"));
        store.Save();
        var client = new PollerFakeClient
        {
            SubscriptionsResponse =
            [
                new AO3Subscription(AO3SubscriptionKind.Work, "1", "Fic One (renamed)", "alice"),
                new AO3Subscription(AO3SubscriptionKind.User, "carol", "carol", null),
            ],
            SubscriptionsComplete = false,
        };

        await new SubscriptionPoller(client, store, "reader", syncStamps: new InMemoryKeyValueStore()).SyncSubscriptionListAsync();

        Assert.Equal(new HashSet<string> { "work:1", "series:9", "user:carol" }, store.All<SubscriptionRecord>().Select(r => r.Key).ToHashSet());
        Assert.Equal("Fic One (renamed)", store.GetSubscription("work:1")!.DisplayName);
        Assert.Equal(5, store.GetSubscription("work:1")!.LastSeenChapterCount);
    }

    [Fact]
    public void ListSyncIsNeverDueSignedOut()
    {
        using var store = LibraryStore.OpenInMemory();
        Assert.False(new SubscriptionPoller(new PollerFakeClient(), store, null, syncStamps: new InMemoryKeyValueStore()).ListSyncIsDue());
    }

    [Fact]
    public async Task FailedChecksAreCountedSoARefreshCanSaySo()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new Work(404, "Unreachable", "A") { IsFollowed = true, LastSeenChapterCount = 1 });
        store.Insert(new Work(20, "Fine", "A") { IsFollowed = true, LastSeenChapterCount = 4 });
        store.Save();
        var client = new PollerFakeClient();
        client.ChapterCounts[20] = 4;
        var poller = new SubscriptionPoller(client, store, null);

        Assert.Equal(0, await poller.CheckFollowedWorksAsync());
        Assert.Equal(1, poller.FailedChecks);
    }

    [Fact]
    public async Task FirstPollOfAnUnseededAuthorDoesNotAlertForTheBackCatalogue()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new FollowedAuthor("prolific", "Prolific"));
        store.Save();
        var client = new PollerFakeClient();
        client.AuthorWorks["prolific"] = [Summary(1), Summary(2), Summary(3)];
        var notifier = new RecordingNotifier();
        var poller = new SubscriptionPoller(client, store, null, notifier);

        Assert.Equal(0, await poller.CheckFollowedAuthorsAsync());
        Assert.Empty(notifier.Posted);
        Assert.Equal([1, 2, 3], store.GetFollowedAuthor("prolific")!.KnownWorkIds.Order());

        // Two new works at once → one notification that opens the author.
        client.AuthorWorks["prolific"] = [Summary(5, "Five"), Summary(4, "Four"), Summary(1)];
        Assert.Equal(2, await poller.CheckFollowedAuthorsAsync());
        var note = Assert.Single(notifier.Posted);
        Assert.Equal("2 new works posted", note.Body);
        Assert.Equal("newWorks", note.Payload["kind"]);
        Assert.Equal("prolific", note.Payload["authorUsername"]);
        Assert.Equal("Prolific", note.Payload["authorName"]);
    }

    /// <summary>AO3 lists an author's works by last update, so an old work that
    /// was never in the baseline (past page 1 at follow time) rises to the top
    /// when it gets a chapter. It isn't a new work: alerting for it opened that
    /// old story, or the author's page when a real new work came in with it.</summary>
    [Fact]
    public async Task AnUpdatedOlderWorkIsNotANewWork()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new FollowedAuthor("prolific", "Prolific", knownWorkIds: [50, 60]));
        store.Save();
        var client = new PollerFakeClient();
        client.AuthorWorks["prolific"] = [Summary(70, "Brand New"), Summary(10, "Old, Just Updated") with { ChapterCount = 4 }, Summary(60), Summary(50)];
        var notifier = new RecordingNotifier();
        var poller = new SubscriptionPoller(client, store, null, notifier);

        Assert.Equal(1, await poller.CheckFollowedAuthorsAsync());
        var note = Assert.Single(notifier.Posted);
        Assert.Equal("New work: Brand New", note.Body);
        Assert.Equal("newWork", note.Payload["kind"]);
        Assert.Equal("70", note.Payload["workId"]);
        // The old work joins the baseline quietly.
        Assert.Equal([10, 50, 60, 70], store.GetFollowedAuthor("prolific")!.KnownWorkIds.Order());

        // Only an updated old work: no alert at all.
        client.AuthorWorks["prolific"] = [Summary(5, "Older Still") with { ChapterCount = 2 }, Summary(70), Summary(10)];
        Assert.Equal(0, await poller.CheckFollowedAuthorsAsync());
        Assert.Single(notifier.Posted);

        // A one-chapter work with a lower id (a gift revealed from an anonymous
        // collection, a long-held draft) is still a new work.
        client.AuthorWorks["prolific"] = [Summary(65, "Revealed Gift"), Summary(70), Summary(10)];
        Assert.Equal(1, await poller.CheckFollowedAuthorsAsync());
        Assert.Equal("New work: Revealed Gift", notifier.Posted[^1].Body);
    }

    /// <summary>Follow tapped before the author's list loaded: no baseline. The
    /// first poll must neither alert for the back catalogue nor swallow a work
    /// posted after the follow (#151). Works last updated since the day before the
    /// follow (AO3's UTC days) are dated from their work page; an old one that got a
    /// chapter stays quiet.</summary>
    [Fact]
    public async Task FollowedBeforeTheListLoadedAlertsOnlyForWorksPostedSince()
    {
        var followDay = new DateTimeOffset(DateTime.Today.AddDays(-3));
        DateTimeOffset Day(int offset) => followDay.AddDays(offset);
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new FollowedAuthor("prolific", "Prolific", followedAt: followDay.AddHours(15)));
        store.Save();
        var client = new PollerFakeClient();
        client.AuthorWorks["prolific"] =
        [
            Summary(90, "Brand New") with { ChapterCount = 3, UpdatedAt = Day(2) },
            Summary(10, "Old, Just Updated") with { ChapterCount = 7, UpdatedAt = Day(1) },
            Summary(85, "Posted After A Follow East Of UTC") with { ChapterCount = 2, UpdatedAt = Day(-1) },
            Summary(80, "Back Catalogue") with { ChapterCount = 2, UpdatedAt = Day(-5) },
            Summary(70) with { UpdatedAt = Day(-40) },
        ];
        client.ChapterCounts[90] = 3;
        client.PublishedDates[90] = Day(2);
        client.ChapterCounts[10] = 7;
        client.PublishedDates[10] = Day(-400);
        client.ChapterCounts[85] = 2;
        client.PublishedDates[85] = Day(-1);
        var notifier = new RecordingNotifier();
        var poller = new SubscriptionPoller(client, store, null, notifier);

        Assert.Equal(2, await poller.CheckFollowedAuthorsAsync());
        Assert.Equal("2 new works posted", Assert.Single(notifier.Posted).Body);
        // Only the works updated since the day before the follow were looked up.
        Assert.Equal(["author:prolific", "work:90", "work:10", "work:85"], client.Requests);
        Assert.Equal([10, 70, 80, 85, 90], store.GetFollowedAuthor("prolific")!.KnownWorkIds.Order());

        // With a baseline the usual rule applies, with no extra requests.
        client.AuthorWorks["prolific"] = [Summary(95, "Next"), Summary(10) with { ChapterCount = 8, UpdatedAt = DateTimeOffset.Now }];
        Assert.Equal(1, await poller.CheckFollowedAuthorsAsync());
        Assert.Equal("New work: Next", notifier.Posted[^1].Body);
        Assert.Equal(["author:prolific", "work:90", "work:10", "work:85", "author:prolific"], client.Requests);
    }

    /// <summary>A new work whose page won't load isn't guessed at, and isn't lost:
    /// it stays out of the baseline, so the next poll dates it again.</summary>
    [Fact]
    public async Task WithNoBaselineAnUndatableWorkIsDatedAgainNextPoll()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new FollowedAuthor("quiet", "Quiet"));
        store.Save();
        var client = new PollerFakeClient();
        client.AuthorWorks["quiet"] = [Summary(5) with { UpdatedAt = DateTimeOffset.Now }]; // no metadata: 404
        var notifier = new RecordingNotifier();
        var poller = new SubscriptionPoller(client, store, null, notifier);

        Assert.Equal(0, await poller.CheckFollowedAuthorsAsync());
        Assert.Empty(notifier.Posted);
        Assert.Empty(store.GetFollowedAuthor("quiet")!.KnownWorkIds);
        Assert.Equal(0, poller.FailedChecks);

        client.ChapterCounts[5] = 1;
        client.PublishedDates[5] = DateTimeOffset.Now;
        Assert.Equal(1, await poller.CheckFollowedAuthorsAsync());
        Assert.Equal([5], store.GetFollowedAuthor("quiet")!.KnownWorkIds);
    }

    /// <summary>Signed in, a guest page means the session expired (#131): the
    /// public works still alert, and the poller says so.</summary>
    [Fact]
    public async Task GuestAuthorPageWhileSignedInFlagsTheExpiredSession()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new FollowedAuthor("locked", "Locked", knownWorkIds: [1]));
        store.Save();
        var client = new PollerFakeClient();
        client.AuthorWorks["locked"] = [Summary(1), Summary(2)];
        client.GuestAuthorPages.Add("locked");
        var notifier = new RecordingNotifier();
        var poller = new SubscriptionPoller(client, store, "reader", notifier);

        Assert.Equal(1, await poller.CheckFollowedAuthorsAsync());
        Assert.Single(notifier.Posted);
        Assert.True(poller.SessionExpired);
        Assert.Equal([1, 2], store.GetFollowedAuthor("locked")!.KnownWorkIds.Order());

        // Signed out, the guest page is all there is.
        var guest = new SubscriptionPoller(client, store, null, notifier);
        await guest.CheckFollowedAuthorsAsync();
        Assert.False(guest.SessionExpired);
    }

    [Fact]
    public async Task CancellationStopsAfterTheCurrentRecordAndKeepsItsStamp()
    {
        using var store = LibraryStore.OpenInMemory();
        for (var id = 1; id <= 3; id++)
            store.Insert(new Work(id, $"W{id}", "A") { IsFollowed = true, LastSeenChapterCount = 1, LastCheckedAt = T0.AddMinutes(id) });
        store.Save();
        using var cts = new CancellationTokenSource();
        var client = new PollerFakeClient { OnRequest = _ => cts.Cancel() };
        for (var id = 1; id <= 3; id++) client.ChapterCounts[id] = 1;

        await new SubscriptionPoller(client, store, null).RunFullPollAsync(cts.Token);

        Assert.Equal(["work:1"], client.Requests);
        Assert.NotEqual(T0.AddMinutes(1), store.GetWork(1)!.LastCheckedAt);
        Assert.Equal(T0.AddMinutes(2), store.GetWork(2)!.LastCheckedAt);
        Assert.False(store.HasChanges); // the checked record was saved
    }

    [Fact]
    public void NotificationContent()
    {
        var chapter = SubscriptionPoller.NewChapterContent("A Fic", oldCount: 3, newCount: 5, workId: 12345);
        Assert.Equal("A Fic", chapter.Title);
        Assert.Equal("2 new chapters posted (5 total)", chapter.Body);
        Assert.Equal("12345", chapter.Payload["workId"]);

        var single = SubscriptionPoller.NewWorkContent("someone", "Some Pseud", [Summary(67890, "Brand New")]);
        Assert.Equal("New work: Brand New", single.Body);
        Assert.Equal("newWork", single.Payload["kind"]);
        Assert.Equal("67890", single.Payload["workId"]);

        var several = SubscriptionPoller.NewWorkContent("someone", "Some Pseud", [Summary(1, "One"), Summary(2, "Two")]);
        Assert.Equal("Some Pseud", several.Title);
        Assert.Equal("2 new works posted", several.Body);
        Assert.Equal("someone", several.Payload["authorUsername"]);
    }

    [Fact]
    public async Task RestoreDownloadCenterDownloadsSequentiallyAndCountsFailures()
    {
        using var store = LibraryStore.OpenInMemory();
        foreach (var (id, title) in new[] { (987650001, "Beta"), (987650002, "alpha"), (987650003, "Gamma") })
        {
            var work = new Work(id, title, "A");
            store.Insert(work);
            new Chapter(work, 1, "Ch", "<p>x</p>");
        }
        store.Insert(new Work(987650004, "Metadata only", "A"));
        store.Save();

        var center = new RestoreDownloadCenter(new InMemoryKeyValueStore()) { FinishedBannerDuration = TimeSpan.Zero };
        var announcements = new List<string>();
        center.Announcement += announcements.Add;
        center.NoteRestoredText([987650001, 987650002, 987650003, 987650004]);
        center.ProposeRedownload(store);
        Assert.Equal([987650002, 987650001, 987650003], center.ProposedIds!); // by title, case-insensitive

        var client = new PollerFakeClient();
        // Not a 404: a work gone from AO3 since isn't a failure (its text is restored).
        client.DownloadErrors[987650001] = AO3Exception.Http(503);
        await center.StartDownloads(client, signedIn: true);

        Assert.Equal(["epub:987650002", "epub:987650001", "epub:987650003"], client.Requests);
        Assert.Null(center.ProposedIds);
        Assert.Null(center.Progress); // the finished banner cleared itself
        Assert.Equal("Downloads finished. 2 succeeded, 1 failed.", announcements[^1]);
    }

    [Fact]
    public async Task RestoreDownloadCenterCancelStopsTheRun()
    {
        using var store = LibraryStore.OpenInMemory();
        for (var id = 987660001; id <= 987660003; id++)
        {
            var work = new Work(id, $"W{id}", "A");
            store.Insert(work);
            new Chapter(work, 1, "Ch", "<p>x</p>");
        }
        store.Save();
        var center = new RestoreDownloadCenter(new InMemoryKeyValueStore());
        center.NoteRestoredText([987660001, 987660002, 987660003]);
        center.ProposeRedownload(store);
        var client = new PollerFakeClient();
        client.OnRequest = _ => center.Cancel();

        await center.StartDownloads(client, signedIn: true);

        Assert.Single(client.Requests);
        Assert.Null(center.Progress);
        Assert.False(center.IsDownloading);
    }

    // MARK: - Folder Download All (RM-010)

    [Fact]
    public void FolderDownloadCandidatesSkipDownloadedKeepOrder()
    {
        var works = new[] { 3, 1, 2, 1 }.Select(id => new Work(id, $"W{id}", "A")).ToList();
        Assert.Equal([3, 1], RestoreDownloadCenter.FolderDownloadCandidates(works, id => id == 2));
        Assert.Empty(RestoreDownloadCenter.FolderDownloadCandidates(works, _ => true));
    }

    [Fact]
    public void DownloadProgressBookkeeping()
    {
        var tally = new RestoreDownloadCenter.DownloadProgress(0, 0, 3, false)
            .Recording(succeeded: true).Recording(succeeded: false).Recording(succeeded: true);
        Assert.Equal(new RestoreDownloadCenter.DownloadProgress(2, 1, 3, false), tally);
        Assert.Equal(new RestoreDownloadCenter.DownloadProgress(2, 1, 3, true), tally.Finishing());
    }

    [Fact]
    public async Task DownloadQueueSkipsFailures()
    {
        var downloaded = new List<int>();
        var reports = new List<RestoreDownloadCenter.DownloadProgress>();
        var result = await RestoreDownloadCenter.RunQueueAsync([1, 2, 3], (id, _) =>
        {
            if (id == 2) throw AO3Exception.Http(404);
            downloaded.Add(id);
            return Task.CompletedTask;
        }, reports.Add, CancellationToken.None);

        Assert.Equal([1, 3], downloaded);
        Assert.Equal(3, reports.Count);
        Assert.Equal(new RestoreDownloadCenter.DownloadProgress(2, 1, 3, true), result);
    }

    /// <summary>Cancelling mid-run stops before the next story and undoes
    /// nothing: the stories that finished stay downloaded.</summary>
    [Fact]
    public async Task DownloadQueueCancelKeepsFinished()
    {
        using var cts = new CancellationTokenSource();
        var downloaded = new List<int>();
        var reports = new List<RestoreDownloadCenter.DownloadProgress>();
        var result = await RestoreDownloadCenter.RunQueueAsync([1, 2, 3], (id, _) =>
        {
            downloaded.Add(id);
            if (id == 2) cts.Cancel();
            return Task.CompletedTask;
        }, reports.Add, cts.Token);

        Assert.Null(result);
        Assert.Equal([1, 2], downloaded);
        Assert.Equal([new RestoreDownloadCenter.DownloadProgress(1, 0, 3, false)], reports);
    }

    /// <summary>The prompt offers only works a restore gave text, and Not Now
    /// is remembered: the same works noted again (the next launch sync) aren't
    /// offered, while a newly restored one is (#152).</summary>
    [Fact]
    public void RedownloadPromptOffersRestoredTextAndRemembersNotNow()
    {
        using var store = LibraryStore.OpenInMemory();
        foreach (var id in new[] { 987690001, 987690002, 987690003 })
        {
            var work = new Work(id, $"W{id}", "A");
            store.Insert(work);
            new Chapter(work, 1, "Ch", "<p>x</p>");
        }
        store.Save();
        var settings = new InMemoryKeyValueStore();
        var center = new RestoreDownloadCenter(settings);

        center.ProposeRedownload(store);
        Assert.Null(center.ProposedIds); // nothing restored, nothing offered

        center.NoteRestoredText([987690001]);
        center.ProposeRedownload(store);
        Assert.Equal([987690001], center.ProposedIds!);
        center.DeclineProposal();
        Assert.Null(center.ProposedIds);
        Assert.Equal("987690001", settings.GetString(RestoreDownloadCenter.DeclinedKey));

        center.NoteRestoredText([987690001]);
        center.ProposeRedownload(store);
        Assert.Null(center.ProposedIds); // declined

        center.NoteRestoredText([987690001, 987690002]);
        center.ProposeRedownload(store);
        Assert.Equal([987690002], center.ProposedIds!);
    }

    /// <summary>A rate limit or a sign-in wall ends the run: the stories after
    /// it aren't tried, and the tally says why (#152).</summary>
    [Theory]
    [InlineData(AO3ErrorKind.RateLimited, RestoreDownloadCenter.StopReason.RateLimited)]
    [InlineData(AO3ErrorKind.Unauthorized, RestoreDownloadCenter.StopReason.SignInNeeded)]
    public async Task RunQueueStopsWhenAO3Refuses(AO3ErrorKind kind, RestoreDownloadCenter.StopReason reason)
    {
        var attempted = new List<int>();
        var result = await RestoreDownloadCenter.RunQueueAsync([1, 2, 3, 4], (id, _) =>
        {
            attempted.Add(id);
            return id == 2 ? throw new AO3Exception(kind) : Task.CompletedTask;
        }, _ => { }, CancellationToken.None);

        Assert.Equal([1, 2], attempted);
        Assert.Equal(new RestoreDownloadCenter.DownloadProgress(1, 1, 4, true, reason), result);
        Assert.Equal(3, result!.Value.Untried);
        Assert.NotNull(result.Value.StoppedDetail);
        Assert.StartsWith("Downloads stopped.", result.Value.Announcement);
    }

    /// <summary>Signed out, Unauthorized is a restricted work: it fails alone
    /// and the public stories after it still download.</summary>
    [Fact]
    public async Task RunQueueSkipsRestrictedWorkWhenSignedOut()
    {
        var result = await RestoreDownloadCenter.RunQueueAsync([1, 2, 3], (id, _) =>
            id == 2 ? throw new AO3Exception(AO3ErrorKind.Unauthorized) : Task.CompletedTask,
            _ => { }, CancellationToken.None, signedIn: false);
        Assert.Equal(new RestoreDownloadCenter.DownloadProgress(2, 1, 3, true), result);
    }

    /// <summary>A stopped restore run puts the stories it didn't reach back in
    /// the pending list, so the next restore offers them again.</summary>
    [Fact]
    public async Task StoppedRestoreRunOffersTheRestAgain()
    {
        using var store = LibraryStore.OpenInMemory();
        foreach (var id in new[] { 987691001, 987691002, 987691003 })
        {
            var work = new Work(id, $"W{id}", "A");
            store.Insert(work);
            new Chapter(work, 1, "Ch", "<p>x</p>");
        }
        store.Save();
        var center = new RestoreDownloadCenter(new InMemoryKeyValueStore()) { FinishedBannerDuration = TimeSpan.Zero };
        center.NoteRestoredText([987691001, 987691002, 987691003]);
        center.ProposeRedownload(store);
        var client = new PollerFakeClient();
        client.DownloadErrors[987691002] = new AO3Exception(AO3ErrorKind.RateLimited);
        await center.StartDownloads(client, signedIn: true);

        Assert.Equal(["epub:987691001", "epub:987691002"], client.Requests);
        center.ProposeRedownload(store);
        Assert.Equal([987691002, 987691003], center.ProposedIds!);
    }

    /// <summary>Other failures (a deleted work, a server error) are still
    /// counted and skipped.</summary>
    [Fact]
    public async Task RunQueueSkipsOtherAO3Errors()
    {
        var result = await RestoreDownloadCenter.RunQueueAsync([1, 2, 3], (id, _) =>
            id == 2 ? throw new AO3Exception(AO3ErrorKind.Http, status: 404) : Task.CompletedTask,
            _ => { }, CancellationToken.None);
        Assert.Equal(new RestoreDownloadCenter.DownloadProgress(2, 1, 3, true), result);
    }

    [Fact]
    public async Task FolderDownloadSavesTextWhenMissingThenEpub()
    {
        using var store = LibraryStore.OpenInMemory();
        var withText = new Work(987670001, "Saved text", "A");
        store.Insert(withText);
        new Chapter(withText, 1, "Ch", "<p>x</p>");
        store.Insert(new Work(987670002, "Metadata only", "A"));
        store.Save();

        var client = new PollerFakeClient();
        client.Works[987670002] = new AO3WorkPayload(
            new AO3WorkSummary { Id = 987670002, Title = "Metadata only", Author = "A", ChapterCount = 2 },
            [new AO3ChapterPayload(1, "One", "<p>1</p>"), new AO3ChapterPayload(2, "Two", "<p>2</p>")]);
        var center = new RestoreDownloadCenter { FinishedBannerDuration = TimeSpan.Zero };
        await center.StartFolderDownload(client, store, [987670001, 987670002], signedIn: true);

        // Stored text isn't fetched again; the metadata-only work gets its chapters first.
        Assert.Equal(["epub:987670001", "fetch:987670002", "epub:987670002"], client.Requests);
        Assert.Equal(2, store.ChaptersOf(store.GetWork(987670002)!).Count);
        Assert.Equal(RestoreDownloadCenter.DownloadKind.Folder, center.Kind);
        Assert.False(center.IsDownloading);
        Assert.Null(center.Progress);
    }

    /// <summary>A story removed from the library before its turn is skipped:
    /// no request, no EPUB, and it doesn't come back.</summary>
    [Fact]
    public async Task FolderDownloadSkipsWorksRemovedMidRun()
    {
        using var store = LibraryStore.OpenInMemory();
        var gone = new Work(987680001, "Gone", "A");
        store.Insert(gone);
        store.Save();
        store.Delete(gone);
        store.Save();

        var client = new PollerFakeClient();
        await RestoreDownloadCenter.SaveOfflineAsync(client, store, 987680001);

        Assert.Empty(client.Requests);
        Assert.Null(store.GetWork(987680001));
    }
}
