using System.Text;
using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>Fanficly Cloud sign-in, the Cloud+ pass and the two-way sync, as
/// the Apple app's <c>CloudSyncTests</c> check them.</summary>
[Collection(GlobalStoreCollection.Name)]
public sealed class CloudSyncTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), $"cloud-{Guid.NewGuid():N}");

    public CloudSyncTests() => KeyValueStores.Default = new InMemoryKeyValueStore();

    public void Dispose()
    {
        try { Directory.Delete(_dir, recursive: true); } catch (DirectoryNotFoundException) { }
    }

    private static DateTimeOffset At(long seconds) => DateTimeOffset.FromUnixTimeSeconds(seconds);

    private static CloudWork Wire(int id, string? title = null) => new()
    {
        Ao3Id = id,
        Title = title ?? $"Work {id}",
        Author = "someone",
        ChaptersWritten = 1, // as the apps send it; a work always has a chapter here
        SavedAt = At(1_700_000_000),
    };

    // MARK: Signing in

    [Fact]
    public void SignInRequest_UsesPkceAndTheAppsClient()
    {
        var request = new CloudSignInRequest("http://127.0.0.1:5000/oauth/callback", "dBjftJeZ4CVP-mJ92K1xJbpVvFXfXn3H8dkm1aVb5S8", "s1");
        Assert.Equal("6cUS_5jRkCNQFM0YXERFsSScWhBYDdfPARhkIrYjpZQ", request.Challenge);
        var url = request.AuthorizeUrl;
        Assert.Equal("https://cloud.fanficly.app/authorize", url.GetLeftPart(UriPartial.Path));
        var q = CloudSignInRequest.ParseQuery(url.Query);
        Assert.Equal("https://fanficly.app/oauth/windows.json", q["client_id"]);
        Assert.Equal("http://127.0.0.1:5000/oauth/callback", q["redirect_uri"]);
        Assert.Equal("S256", q["code_challenge_method"]);
        Assert.Equal("s1", q["state"]);
        Assert.Equal("code", q["response_type"]);
        Assert.Equal("https://cloud.fanficly.app/api/v1", q["resource"]);
        Assert.Contains("offline_access", q["scope"]);
    }

    [Fact]
    public void SignInCallback_NeedsItsOwnState()
    {
        var request = new CloudSignInRequest("http://127.0.0.1:1/oauth/callback", state: "mine");
        Assert.Equal("abc", request.Code(new Uri("http://127.0.0.1:1/oauth/callback?code=abc&state=mine")));
        Assert.Throws<CloudException>(() => request.Code(new Uri("http://127.0.0.1:1/oauth/callback?code=abc&state=theirs")));
        var denied = Assert.Throws<CloudException>(() => request.Code(new Uri("http://127.0.0.1:1/oauth/callback?error=access_denied&state=mine")));
        Assert.Equal(CloudErrorKind.SignInRefused, denied.Kind);
        Assert.NotEqual(new CloudSignInRequest("x").Verifier, new CloudSignInRequest("x").Verifier);
    }

    [Fact]
    public async Task Loopback_HandsBackTheCallback_AndTellsTheBrowserToGoBack()
    {
        using var loopback = new CloudLoopback();
        Assert.StartsWith("http://127.0.0.1:", loopback.RedirectUri);
        Assert.EndsWith("/oauth/callback", loopback.RedirectUri);
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var wait = loopback.WaitForCallbackAsync(cts.Token);
        using var http = new HttpClient();
        var favicon = await http.GetAsync($"http://127.0.0.1:{loopback.Port}/favicon.ico", cts.Token);
        Assert.Equal(404, (int)favicon.StatusCode);
        var page = await http.GetStringAsync($"{loopback.RedirectUri}?code=xyz&state=s", cts.Token);
        Assert.Contains("Go back to Fanficly", page);
        var callback = await wait;
        Assert.Equal("?code=xyz&state=s", callback.Query);
    }

    [Fact]
    public async Task Loopback_WaitsPastAnotherSignInsCallback_AndSaysWhenItFailed()
    {
        using var loopback = new CloudLoopback();
        using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var wait = loopback.WaitForCallbackAsync("mine", cts.Token);
        using var http = new HttpClient();
        var stray = await http.GetAsync($"{loopback.RedirectUri}?code=xyz&state=other", cts.Token);
        Assert.Equal(400, (int)stray.StatusCode);
        Assert.False(wait.IsCompleted);
        var denied = await http.GetAsync($"{loopback.RedirectUri}?error=access_denied&state=mine", cts.Token);
        Assert.Contains("not signed in", await denied.Content.ReadAsStringAsync(cts.Token));
        var callback = await wait;
        Assert.Equal("?error=access_denied&state=mine", callback.Query);
    }

    [Fact]
    public void Tokens_RoundTrip()
    {
        var tokens = new CloudTokens("a", "r", At(1_900_000_000));
        Assert.Equal(tokens, CloudHttp.Decode(CloudHttp.Encode(tokens)));
        Assert.Null(CloudHttp.Decode("not json"));
        Assert.False(tokens with { ExpiresAt = At(1_000) } is { } t && t.IsFresh(At(1_000)));
    }

    // MARK: The Cloud+ pass

    private const string TestKey = "A6EHv_POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg";
    private const string GoodPass = "eyJhbGciOiJFZERTQSIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJodHRwczovL2Nsb3VkLmZhbmZpY2x5LmFwcCIsImF1ZCI6ImZhbmZpY2x5LWFwcHMiLCJzdWIiOiIwZjhmYWQ1Yi1kOWNiLTQ2OWYtYTE2NS03MDg2NzcyODk1MGUiLCJlbnQiOlsiY2xvdWRfcGx1cyJdLCJleHAiOjQxMDI0NDQ4MDB9.wBpYgpDnQk0eRxUs-9ks0UskOx6R1ObF-pCZWM-FGd5nQuhn3f7u3MRbh2xWoIT2nedNii_6bcw4p0KM9YpNDQ";
    private const string ExpiredPass = "eyJhbGciOiJFZERTQSIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJodHRwczovL2Nsb3VkLmZhbmZpY2x5LmFwcCIsImF1ZCI6ImZhbmZpY2x5LWFwcHMiLCJzdWIiOiIwZjhmYWQ1Yi1kOWNiLTQ2OWYtYTE2NS03MDg2NzcyODk1MGUiLCJlbnQiOlsiY2xvdWRfcGx1cyJdLCJleHAiOjE3MDAwMDAwMDB9.KP6TtwKOzp9JZpDZrbsY7SoJxCc0p1iL2Dla9hnXxxe6w6EPWYoX0bqmdzov3O3VZH2ioccIz9PS_N8sWUOpAA";
    private const string FreePass = "eyJhbGciOiJFZERTQSIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJodHRwczovL2Nsb3VkLmZhbmZpY2x5LmFwcCIsImF1ZCI6ImZhbmZpY2x5LWFwcHMiLCJzdWIiOiIwZjhmYWQ1Yi1kOWNiLTQ2OWYtYTE2NS03MDg2NzcyODk1MGUiLCJlbnQiOltdLCJleHAiOjQxMDI0NDQ4MDB9.0wKFrTdxsGZxwJVsT6nwIWmJ0PIvq0AQs4pOxzX2rlgQ11WySJBE2kp5DCnugHs0qJbXKGiSrSp85saQhs8DAg";
    private const string OtherAudiencePass = "eyJhbGciOiJFZERTQSIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJodHRwczovL2Nsb3VkLmZhbmZpY2x5LmFwcCIsImF1ZCI6InNvbWVvbmUtZWxzZSIsInN1YiI6IjBmOGZhZDViLWQ5Y2ItNDY5Zi1hMTY1LTcwODY3NzI4OTUwZSIsImVudCI6WyJjbG91ZF9wbHVzIl0sImV4cCI6NDEwMjQ0NDgwMH0.PGf14pCdQunLf5M0NtzjenK2pMT2_AIvQE3gwcGJ29AFkc4S__NoRxBdxzruWpQfP8fLP2fbeyOYYtSogf5fDw";
    private const string Hs256Pass = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJodHRwczovL2Nsb3VkLmZhbmZpY2x5LmFwcCIsImF1ZCI6ImZhbmZpY2x5LWFwcHMiLCJzdWIiOiIwZjhmYWQ1Yi1kOWNiLTQ2OWYtYTE2NS03MDg2NzcyODk1MGUiLCJlbnQiOlsiY2xvdWRfcGx1cyJdLCJleHAiOjQxMDI0NDQ4MDB9.B6KPgiWY1MLEB969NqnO8nRqTDX-TK_6NVUdTTYMT_D-id6mesTMhBSpZRRkmLMRJEVTGhQbksAdypl5YDkrDw";

    [Fact]
    public void Ed25519_PassesRfc8032Vectors()
    {
        var key1 = Convert.FromHexString("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a");
        var sig1 = Convert.FromHexString("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b");
        Assert.True(Ed25519.Verify(key1, [], sig1));
        var key2 = Convert.FromHexString("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c");
        var sig2 = Convert.FromHexString("92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00");
        Assert.True(Ed25519.Verify(key2, [0x72], sig2));
        Assert.False(Ed25519.Verify(key2, [0x73], sig2));
        Assert.False(Ed25519.Verify(key1, [0x72], sig2));
        sig2[63] ^= 0x01;
        Assert.False(Ed25519.Verify(key2, [0x72], sig2));
    }

    [Fact]
    public void Pass_ChecksSignatureAndClaims()
    {
        var pass = CloudPass.Verify(GoodPass, TestKey);
        Assert.NotNull(pass);
        Assert.Equal("0f8fad5b-d9cb-469f-a165-70867728950e", pass.Account);
        Assert.Equal(["cloud_plus"], pass.Entitlements);
        Assert.True(pass.Unlocks(DateTimeOffset.UtcNow));

        Assert.False(CloudPass.Verify(ExpiredPass, TestKey)!.Unlocks(DateTimeOffset.UtcNow));
        Assert.False(CloudPass.Verify(FreePass, TestKey)!.Unlocks(DateTimeOffset.UtcNow));
    }

    [Fact]
    public void APassThatDoesntCheckOut_UnlocksNothing()
    {
        Assert.Null(CloudPass.Verify(GoodPass)); // signed with the test key, not Fanficly Cloud's
        Assert.Null(CloudPass.Verify(OtherAudiencePass, TestKey));
        Assert.Null(CloudPass.Verify(Hs256Pass, TestKey));
        Assert.Null(CloudPass.Verify(GoodPass[..^4] + "AAAA", TestKey));
        Assert.Null(CloudPass.Verify("not.a.pass", TestKey));
        Assert.Null(CloudPass.Verify(null));
        Assert.Equal("nKE0s77LtZtW0a-TnF_fZqs0ooMk4xQEuea4uBpH8GE", FanficlyCloud.PassPublicKey);
    }

    // MARK: The wire

    [Fact]
    public void Sanitized_KeepsWithinTheServersLimits()
    {
        var w = Wire(1, title: "");
        w.Title = "";
        w.Summary = new string('x', 25_000);
        w.Warnings = Enumerable.Range(0, 20).Select(i => $"w{i}").ToList();
        w.Folders = ["b", "a"];
        w.Kudos = -3;
        w.Progress = 1.5;
        w.Note = "   ";
        w.SavedAt = DateTimeOffset.FromUnixTimeMilliseconds(1_700_000_000_750);
        var s = w.Sanitized();
        Assert.Equal("1", s.Title);
        Assert.Equal(20_000, s.Summary.Length);
        Assert.Equal(10, s.Warnings.Count);
        Assert.Equal(["a", "b"], s.Folders);
        Assert.Equal(0, s.Kudos);
        Assert.Equal(1, s.Progress);
        Assert.Null(s.Note);
        Assert.Equal(At(1_700_000_000), s.SavedAt);
        // Never cut a character in half.
        Assert.Equal("ab", CloudLimits.Clip("ab😀", 3));
    }

    [Fact]
    public void Request_SendsNullCursorAndServerDates()
    {
        var json = Encoding.UTF8.GetString(CloudJson.Request(new CloudSyncRequest { Works = [Wire(7)] }));
        Assert.StartsWith("{\"cursor\":null,", json);
        Assert.Contains("\"savedAt\":\"2023-11-14T22:13:20Z\"", json);
        Assert.Contains("\"starredAt\":null", json);
        Assert.Contains("\"ao3Id\":7", json);
    }

    [Fact]
    public void Response_DecodesTheServersShape()
    {
        const string json = """
            {"cursor":"abc","more":true,
             "works":[{"ao3Id":5,"title":"T","author":"A","authorUsername":"","summary":"S","rating":"","warnings":[],"categories":[],
               "fandoms":["F"],"characters":[],"relationships":[],"freeforms":[],"language":"","words":100,"chaptersWritten":2,
               "chaptersTotal":null,"complete":false,"kudos":null,"hits":null,"bookmarks":null,"comments":null,"published":null,
               "updated":"2026-01-02T03:04:05Z","savedAt":"2026-01-01T00:00:00Z","lastReadAt":null,"lastReadChapter":null,
               "progress":0.5,"starred":true,"starredAt":"2026-01-03T00:00:00.000Z","pinned":false,"following":true,"flagsAt":null,
               "folders":["To Read"],"foldersAt":null,"note":null,"personalTags":[],"notesAt":null,"downloaded":false,"wantToRead":true}],
             "deleted":[{"ao3Id":6,"deletedAt":"2026-01-01T00:00:00Z"}],
             "positions":[{"ao3Id":5,"chapterIndex":2,"paragraphIndex":9,"title":"","author":"","updatedAt":"2026-01-01T00:00:00Z"}],
             "stats":[{"ao3Id":5,"title":"","author":"","fandoms":[],"categories":[],"relationships":[],"rating":"","wordCount":0,
               "firstReadAt":"2026-01-01T00:00:00Z","lastReadAt":"2026-01-02T00:00:00Z","totalSeconds":60,"daySeconds":{"2026-01-01":60},
               "maxProgress":0.25,"workComplete":false}],
             "account":{"email":"reader@example.com","plan":"plus"},
             "pass":{"token":"t.o.k"}}
            """;
        var r = CloudJson.Response(Encoding.UTF8.GetBytes(json));
        Assert.Equal("abc", r.Cursor);
        Assert.True(r.More);
        var w = Assert.Single(r.Works);
        Assert.Equal(5, w.Ao3Id);
        Assert.True(w.Starred);
        Assert.True(w.WantToRead);
        Assert.Equal(DateTimeOffset.Parse("2026-01-03T00:00:00Z"), w.StarredAt);
        Assert.Equal(["To Read"], w.Folders);
        Assert.Equal(6, Assert.Single(r.Deleted).Ao3Id);
        Assert.Equal(9, Assert.Single(r.Positions).ParagraphIndex);
        Assert.Equal(60, Assert.Single(r.Stats).DaySeconds["2026-01-01"]);
        Assert.Equal(new CloudAccount("reader@example.com", "plus"), r.Account);
        Assert.True(r.HasPass);
        Assert.Equal("t.o.k", r.PassToken);
        Assert.Throws<CloudException>(() => CloudJson.Response("<html>"u8));
    }

    [Fact]
    public void Response_DropsIdsThisAppCantHold()
    {
        var r = CloudJson.Response("""{"cursor":"c","more":false,"works":[],"deleted":[{"ao3Id":1099511627776,"deletedAt":"2026-01-01T00:00:00Z"},{"ao3Id":7,"deletedAt":"2026-01-01T00:00:00Z"}],"positions":[],"stats":[]}"""u8);
        Assert.Equal(7, Assert.Single(r.Deleted).Ao3Id);
    }

    [Fact]
    public void Comparable_IgnoresStampsAndTidiesSummaries()
    {
        var a = Wire(1);
        a.Summary = "One  line\n\nTwo";
        a.StarredAt = At(5);
        a.Words = null;
        var b = Wire(1);
        b.Summary = "One line\nTwo";
        b.Words = 0;
        b.Downloaded = true;
        Assert.Equal(CloudHash.Work(a), CloudHash.Work(b));
        b.Starred = true;
        Assert.NotEqual(CloudHash.Work(a).Star, CloudHash.Work(b).Star);
        Assert.Equal(CloudHash.Work(a).Folders, CloudHash.Work(b).Folders);
    }

    [Fact]
    public void ServerSummary_ReadsBackAsTheSameText()
    {
        var html = CloudText.Html("Line <one> & more\nLine two");
        Assert.Equal("<p>Line &lt;one&gt; &amp; more</p><p>Line two</p>", html);
        Assert.Equal("Line <one> & more\nLine two", LibraryCsv.PlainText(html));
    }

    // MARK: Merging

    [Fact]
    public void Merge_KnownWork_TakesTheServersEditsUnlessChangedHere()
    {
        var local = Wire(1);
        local.Starred = true;
        local.Folders = ["A"];
        var server = Wire(1);
        server.Folders = [];
        server.Note = "from the web";

        var taken = CloudMerge.Work(local, server, CloudChanged.None);
        Assert.False(taken.Starred);
        Assert.Empty(taken.Folders);
        Assert.Equal("from the web", taken.Note);

        var kept = CloudMerge.Work(local, server, CloudChanged.Star);
        Assert.True(kept.Starred);
        Assert.Empty(kept.Folders);
    }

    [Fact]
    public void Merge_DetailsFromTheFresherCopy_PlaceFromTheLaterRead()
    {
        var local = Wire(1, "Old title");
        local.LastReadAt = At(5_000);
        local.LastReadChapter = 4;
        local.Summary = "Same text";
        var server = Wire(1, "New title");
        server.Updated = At(1_695_000_000);
        server.ChaptersWritten = 4;
        server.LastReadAt = At(4_000);
        server.LastReadChapter = 2;
        server.Summary = "Same  text";
        server.SavedAt = At(1_600_000_000);

        var m = CloudMerge.Work(local, server, CloudChanged.None);
        Assert.Equal("New title", m.Title);
        Assert.Equal(4, m.ChaptersWritten);
        Assert.Equal("Same text", m.Summary);
        Assert.Equal(4, m.LastReadChapter);
        Assert.Equal(local.SavedAt, m.SavedAt);

        var back = CloudMerge.Work(m, local, CloudChanged.None);
        Assert.Equal("New title", back.Title);
    }

    [Fact]
    public void MergeStat_TakesTheMostOfEachDay()
    {
        var a = new CloudStat { Ao3Id = 1, FirstReadAt = At(100), LastReadAt = At(200), TotalSeconds = 60, DaySeconds = new() { ["2026-01-01"] = 60 } };
        var b = new CloudStat { Ao3Id = 1, Title = "T", FirstReadAt = At(50), LastReadAt = At(300), TotalSeconds = 90,
                                DaySeconds = new() { ["2026-01-01"] = 30, ["2026-01-02"] = 90 }, MaxProgress = 0.5 };
        var m = CloudMerge.Stat(a, b);
        Assert.Equal(new Dictionary<string, double> { ["2026-01-01"] = 60, ["2026-01-02"] = 90 }, m.DaySeconds);
        Assert.Equal(150, m.TotalSeconds);
        Assert.Equal("T", m.Title);
        Assert.Equal(At(50), m.FirstReadAt);
        Assert.Equal(At(300), m.LastReadAt);
        Assert.Equal(0.5, m.MaxProgress);
    }

    // MARK: What goes out

    [Fact]
    public void Plan_StampsOnlyWhatChanged()
    {
        var now = At(1_800_000_000);
        var @base = Wire(1);
        var agreed = CloudHash.Work(@base);
        @base.Starred = true;
        var snapshot = new CloudSnapshot();
        snapshot.Works[1] = @base;
        snapshot.Works[2] = Wire(2);
        snapshot.Works[3] = Wire(3);
        var state = new CloudSyncState();
        state.Works[1] = agreed;
        state.Works[3] = CloudHash.Work(Wire(3));
        state.Works[4] = CloudHash.Work(Wire(4));

        var req = CloudSyncPlan.Request(snapshot, snapshot.Hashes(), state,
            new Dictionary<int, DateTimeOffset> { [4] = At(1_750_000_000) }, now);
        Assert.Equal([1, 2], req.Works.Select(w => w.Ao3Id));
        Assert.Equal(now, req.Works[0].StarredAt);
        Assert.Null(req.Works[0].FoldersAt);
        Assert.Null(req.Works[0].FlagsAt);
        Assert.Null(req.Works[0].NotesAt);
        Assert.Null(req.Works[1].StarredAt);
        Assert.Equal([new CloudDeletion(4, At(1_750_000_000))], req.Deleted);
    }

    [Fact]
    public void Plan_NeverDeletesEverythingFromAnEmptyLibrary()
    {
        var state = new CloudSyncState();
        for (var id = 1; id <= 30; id++) state.Works[id] = CloudHash.Work(Wire(id));
        var empty = new CloudSnapshot();
        Assert.Empty(CloudSyncPlan.Request(empty, empty.Hashes(), state, new Dictionary<int, DateTimeOffset>(), DateTimeOffset.UtcNow).Deleted);
    }

    [Fact]
    public void Take_SplitsByTheServersLimits()
    {
        var pending = new CloudSyncRequest { Works = Enumerable.Range(1, 1200).Select(i => Wire(i)).ToList() };
        Assert.Equal(500, CloudSyncPlan.Take(pending).Works.Count);
        Assert.Equal(500, CloudSyncPlan.Take(pending).Works.Count);
        Assert.Equal(200, CloudSyncPlan.Take(pending).Works.Count);
        Assert.True(pending.IsEmpty);
    }

    [Fact]
    public void State_RoundTrips()
    {
        var state = new CloudSyncState { Cursor = "c", Email = "e", Plan = "free", PassToken = "p", LastSyncedAt = At(1_800_000_000) };
        state.Works[3] = new CloudWorkHashes("a", "b", "c", "d", "e");
        state.Positions[3] = "x";
        state.Stats[4] = "y";
        var back = CloudSyncState.Decode(state.Encode())!;
        Assert.Equal(state.Encode(), back.Encode());
    }

    // MARK: The engine

    private sealed class FakeServer : ICloudService
    {
        public readonly List<CloudSyncRequest> Requests = [];
        public Func<CloudSyncRequest, CloudSyncResponse> Answer = _ => new CloudSyncResponse { Cursor = "c" };
        public readonly List<CloudTokens> Revoked = [];
        public Task RevokeAsync(CloudTokens tokens)
        {
            lock (Revoked) Revoked.Add(tokens);
            return Task.CompletedTask;
        }
        public Task<CloudTokens> TokensAsync(string code, CloudSignInRequest request, CancellationToken ct) =>
            Task.FromResult(new CloudTokens("a", "r", DateTimeOffset.MaxValue));
        public Task<CloudTokens> RefreshedAsync(CloudTokens tokens, CancellationToken ct) => Task.FromResult(tokens);
        public Task<CloudSyncResponse> SyncAsync(CloudSyncRequest body, string token, CancellationToken ct)
        {
            Requests.Add(body);
            return Task.FromResult(Answer(body));
        }
    }

    private sealed class Refusing : ICloudService
    {
        public Task<CloudTokens> TokensAsync(string code, CloudSignInRequest request, CancellationToken ct) => throw new CloudException(CloudErrorKind.SignedOut, null);
        public Task<CloudTokens> RefreshedAsync(CloudTokens tokens, CancellationToken ct) => throw new CloudException(CloudErrorKind.SignedOut, null);
        public Task<CloudSyncResponse> SyncAsync(CloudSyncRequest body, string token, CancellationToken ct) => throw new CloudException(CloudErrorKind.SignedOut, null);
        public Task RevokeAsync(CloudTokens tokens) => Task.CompletedTask;
    }

    private static InMemoryCloudTokenStore SignedIn()
    {
        var tokens = new InMemoryCloudTokenStore();
        tokens.Save(new CloudTokens("a", "r", DateTimeOffset.MaxValue));
        return tokens;
    }

    private CloudSync MakeSync(LibraryStore store, ICloudService server, ICloudTokenStore? tokens = null) =>
        new(store, server, tokens ?? SignedIn(), Path.Combine(_dir, "state.json"), KeyValueStores.Default);

    private static Work Saved(LibraryStore store, int id)
    {
        var w = new Work(id, $"Work {id}", "someone", savedAt: At(1_700_000_000));
        store.Insert(w);
        return w;
    }

    [Fact]
    public async Task Sync_SendsTheLibraryOnce_ThenOnlyChanges()
    {
        using var store = LibraryStore.OpenInMemory();
        Saved(store, 1);
        var two = Saved(store, 2);
        store.Insert(new Work(-5, "Imported book", "x"));
        store.Save();
        var server = new FakeServer();
        var sync = MakeSync(store, server);

        await sync.SyncNowAsync();
        Assert.Null(sync.LastError);
        Assert.Single(server.Requests);
        Assert.Equal([1, 2], server.Requests[0].Works.Select(w => w.Ao3Id).Order());
        Assert.Null(server.Requests[0].Cursor);

        await sync.SyncNowAsync();
        Assert.Equal(2, server.Requests.Count);
        Assert.Empty(server.Requests[1].Works);
        Assert.Equal("c", server.Requests[1].Cursor);

        two.IsStarred = true;
        store.Save();
        await sync.SyncNowAsync();
        Assert.Equal([2], server.Requests[2].Works.Select(w => w.Ao3Id));
        Assert.NotNull(server.Requests[2].Works[0].StarredAt);

        // A new sync engine reads the agreed state back.
        var again = MakeSync(store, server);
        await again.SyncNowAsync();
        Assert.Empty(server.Requests[^1].Works);
    }

    [Fact]
    public async Task Sync_TakesInEditsAndDeletionsFromElsewhere()
    {
        using var store = LibraryStore.OpenInMemory();
        var starred = Saved(store, 1);
        starred.IsStarred = true;
        Saved(store, 2);
        store.Save();
        var server = new FakeServer();
        var sync = MakeSync(store, server);
        await sync.SyncNowAsync();

        var unstarred = sync.Wire(starred);
        unstarred.Starred = false;
        unstarred.StarredAt = DateTimeOffset.UtcNow;
        unstarred.Folders = ["To Read"];
        var three = Wire(3, "From the phone");
        three.Summary = "Line one\nLine two";
        server.Answer = _ => new CloudSyncResponse
        {
            Cursor = "d",
            Works = [unstarred, three],
            Deleted = [new CloudDeletion(2, DateTimeOffset.UtcNow)],
        };
        await sync.SyncNowAsync();
        Assert.Null(sync.LastError);

        var works = store.Works.ToDictionary(w => w.Ao3Id);
        Assert.Equal([1, 3], works.Keys.Order());
        Assert.False(works[1].IsStarred);
        Assert.Equal(["To Read"], works[1].Folders.Select(f => f.Name));
        Assert.Equal("From the phone", works[3].Title);
        Assert.Equal("Line one\nLine two", LibraryCsv.PlainText(works[3].Summary));

        server.Answer = _ => new CloudSyncResponse { Cursor = "e" };
        await sync.SyncNowAsync();
        Assert.Empty(server.Requests[^1].Works);
        Assert.Empty(server.Requests[^1].Deleted);
    }

    [Fact]
    public async Task Sync_SendsDeletionsMadeHere()
    {
        using var store = LibraryStore.OpenInMemory();
        var doomed = Saved(store, 1);
        Saved(store, 2);
        store.Save();
        var server = new FakeServer();
        var sync = MakeSync(store, server);
        await sync.SyncNowAsync();

        WorkPersistence.DeleteWork(doomed, store);
        await sync.SyncNowAsync();
        Assert.Equal([1], server.Requests[^1].Deleted.Select(d => d.Ao3Id));

        await sync.SyncNowAsync();
        Assert.Empty(server.Requests[^1].Deleted);
    }

    [Fact]
    public async Task Sync_FirstTime_TakesTheServersJoin_KeepingRemovalsMadeElsewhere()
    {
        // An assistant un-starred work 1 and took it out of a folder after this
        // PC last saw it; the PC, signing in for the first time, still has both.
        using var store = LibraryStore.OpenInMemory();
        var local = Saved(store, 1);
        local.IsStarred = true;
        var folder = new CustomFolder("Old");
        store.Insert(folder);
        local.Folders.Add(folder);
        store.Save();
        var server = new FakeServer();
        var sync = MakeSync(store, server);
        server.Answer = req =>
        {
            var joined = Wire(1);
            (joined.Rating, joined.Language) = ("Not Rated", "en"); // as this PC holds them
            joined.Starred = false;
            joined.StarredAt = At(1_750_000_000);
            joined.FoldersAt = At(1_750_000_000);
            return new CloudSyncResponse { Cursor = "c", Works = [joined] };
        };
        await sync.SyncNowAsync();
        Assert.Null(server.Requests[0].Works[0].StarredAt);
        Assert.False(local.IsStarred);
        Assert.Empty(local.Folders);
        // Agreed: nothing goes back, so the removal stays everywhere.
        server.Answer = _ => new CloudSyncResponse { Cursor = "d" };
        await sync.SyncNowAsync();
        Assert.Empty(server.Requests[^1].Works);
    }

    [Fact]
    public async Task Sync_DeletionFromElsewhere_IsMarkedForTheSyncFolderToo()
    {
        using var store = LibraryStore.OpenInMemory();
        Saved(store, 4);
        store.Save();
        var server = new FakeServer();
        var sync = MakeSync(store, server);
        await sync.SyncNowAsync();
        server.Answer = _ => new CloudSyncResponse { Cursor = "d", Deleted = [new CloudDeletion(4, At(1_750_000_000))] };
        await sync.SyncNowAsync();
        Assert.Empty(store.Works);
        Assert.Contains(SyncDeletions.Local(KeyValueStores.Default), d => d.Key == "4" && d.DeletedAt == At(1_750_000_000));
    }

    [Fact]
    public async Task Sync_AfterSigningOutAndBackIn_RunsForTheNewAccount()
    {
        using var store = LibraryStore.OpenInMemory();
        Saved(store, 1);
        store.Save();
        var gate = new TaskCompletionSource();
        var server = new FakeServer();
        var sync = MakeSync(store, server);
        server.Answer = _ =>
        {
            gate.Task.Wait(TimeSpan.FromSeconds(10));
            return new CloudSyncResponse { Cursor = "c", Works = [Wire(1)], HasPass = true, PassToken = "old" };
        };
        string? pass = "unset";
        sync.PassReceived = t => pass = t;
        var first = sync.SyncNowAsync();
        while (server.Requests.Count == 0) await Task.Delay(10);
        sync.SignOut();
        gate.SetResult();
        await first;
        // The old account's answer never lands after the sign-out.
        Assert.Null(pass);
        Assert.Null(sync.PassToken);
        Assert.False(File.Exists(Path.Combine(_dir, "state.json")));

        server.Answer = _ => new CloudSyncResponse { Cursor = "n" };
        await sync.SignInAsync(_ => Task.FromResult<(CloudSignInRequest, Uri)?>((new CloudSignInRequest("http://127.0.0.1:1/oauth/callback", state: "s"), new Uri("http://127.0.0.1:1/oauth/callback?code=c&state=s"))));
        Assert.True(sync.IsSignedIn);
        Assert.Equal(2, server.Requests.Count);
        Assert.Null(sync.LastError);
    }

    [Fact]
    public async Task Sync_DeletedHere_IsntBroughtBack()
    {
        using var store = LibraryStore.OpenInMemory();
        SyncDeletions.Record(KeyValueStores.Default, DeletionKind.Work, 8, At(1_800_000_000));
        var server = new FakeServer { Answer = _ => new CloudSyncResponse { Cursor = "c", Works = [Wire(8)] } };
        var sync = MakeSync(store, server);
        await sync.SyncNowAsync();
        Assert.Empty(store.Works);
        Assert.Equal([8], server.Requests[^1].Deleted.Select(d => d.Ao3Id));
    }

    [Fact]
    public async Task Sync_PositionsAndStats()
    {
        using var store = LibraryStore.OpenInMemory();
        store.Insert(new ReadingProgress(9, 2, 10, updatedAt: At(1_000)));
        store.Save();
        var server = new FakeServer
        {
            Answer = _ => new CloudSyncResponse
            {
                Cursor = "c",
                Positions = [new CloudPosition(9, 5, 1, "", "", At(2_000))],
                Stats = [new CloudStat { Ao3Id = 9, FirstReadAt = At(500), LastReadAt = At(2_000), TotalSeconds = 600, DaySeconds = new() { ["2026-01-01"] = 600 } }],
            },
        };
        var sync = MakeSync(store, server);
        await sync.SyncNowAsync();
        Assert.Equal([9], server.Requests[0].Positions.Select(p => p.Ao3Id));
        Assert.Equal(5, store.GetReadingProgress(9)!.ChapterIndex);
        var s = store.GetReadingStat(9)!;
        Assert.Equal(600, s.TotalSeconds);
        Assert.Equal(600, s.DaySeconds["2026-01-01"]);
    }

    [Fact]
    public async Task Sync_KeepsTheAccountAndPass()
    {
        using var store = LibraryStore.OpenInMemory();
        var server = new FakeServer
        {
            Answer = _ => new CloudSyncResponse { Cursor = "c", Account = new CloudAccount("me@example.com", "trial"), HasPass = true, PassToken = "p" },
        };
        var sync = MakeSync(store, server);
        string? received = "none";
        sync.PassReceived = t => received = t;
        await sync.SyncNowAsync();
        Assert.Equal("me@example.com", sync.Email);
        Assert.Equal("Free trial", sync.PlanName);
        Assert.Equal("p", received);
        Assert.Equal("p", MakeSync(store, server).PassToken);

        sync.SignOut();
        Assert.False(sync.IsSignedIn);
        Assert.Null(received);
        Assert.Null(sync.Email);
    }

    [Fact]
    public async Task SignedOutByTheServer_ForgetsTheAccount()
    {
        using var store = LibraryStore.OpenInMemory();
        var tokens = SignedIn();
        var sync = new CloudSync(store, new Refusing(), tokens, null, KeyValueStores.Default);
        Assert.True(sync.IsSignedIn);
        await sync.SyncNowAsync();
        Assert.False(sync.IsSignedIn);
        Assert.Null(tokens.Load());
        Assert.Equal(new CloudException(CloudErrorKind.SignedOut, null).Message, sync.LastError);
    }

    [Fact]
    public async Task SignOut_EndsTheConnectionOnTheServer()
    {
        using var store = LibraryStore.OpenInMemory();
        var server = new FakeServer();
        var tokens = SignedIn();
        var sync = MakeSync(store, server, tokens);
        sync.SignOut();
        Assert.False(sync.IsSignedIn);
        Assert.Null(tokens.Load());
        await sync.Revoking;
        Assert.Equal(["r"], server.Revoked.Select(t => t.RefreshToken));
    }

    [Fact]
    public async Task SignIn_ExchangesTheCode_ThenSyncs()
    {
        using var store = LibraryStore.OpenInMemory();
        Saved(store, 1);
        store.Save();
        var server = new FakeServer();
        var tokens = new InMemoryCloudTokenStore();
        var sync = MakeSync(store, server, tokens);
        Assert.False(sync.IsSignedIn);
        await sync.SyncNowAsync();
        Assert.Empty(server.Requests);

        await sync.SignInAsync(_ =>
        {
            var request = new CloudSignInRequest("http://127.0.0.1:1/oauth/callback", state: "s");
            return Task.FromResult<(CloudSignInRequest, Uri)?>((request, new Uri("http://127.0.0.1:1/oauth/callback?code=c&state=s")));
        });
        Assert.True(sync.IsSignedIn);
        Assert.NotNull(tokens.Load());
        Assert.Single(server.Requests);

        // Closing the browser signs nobody in.
        sync.SignOut();
        await sync.SignInAsync(_ => Task.FromResult<(CloudSignInRequest, Uri)?>(null));
        Assert.False(sync.IsSignedIn);
        Assert.Null(sync.LastError);
    }

    [Fact]
    public void Disabled_NeverLoadsASignIn()
    {
        using var store = LibraryStore.OpenInMemory();
        Assert.False(new CloudSync(store, new FakeServer(), SignedIn(), null, KeyValueStores.Default, enabled: false).IsSignedIn);
    }
}
