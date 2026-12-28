using System.Globalization;
using System.Text;
using System.Text.Json;

namespace Fanficly.Core;

/// <summary>Where the sign-in's tokens are kept (the app: DPAPI, like the AO3 cookies).</summary>
public interface ICloudTokenStore
{
    CloudTokens? Load();
    void Save(CloudTokens? tokens);
}

public sealed class InMemoryCloudTokenStore : ICloudTokenStore
{
    private CloudTokens? _tokens;
    public CloudTokens? Load() => _tokens;
    public void Save(CloudTokens? tokens) => _tokens = tokens;
}

/// <summary>What this PC last agreed with Fanficly Cloud, kept beside the
/// library: the cursor and a digest of each synced record (Swift:
/// <c>CloudSyncState</c>). Also the last Cloud+ pass, so its expiry counts
/// at launch.</summary>
public sealed class CloudSyncState
{
    public string? Cursor { get; set; }
    public Dictionary<int, CloudWorkHashes> Works { get; set; } = [];
    public Dictionary<int, string> Positions { get; set; } = [];
    public Dictionary<int, string> Stats { get; set; } = [];
    public DateTimeOffset? LastSyncedAt { get; set; }
    public string? Email { get; set; }
    public string? Plan { get; set; }
    public string? PassToken { get; set; }

    public byte[] Encode()
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream))
        {
            w.WriteStartObject();
            if (Cursor is { } c) w.WriteString("cursor", c);
            w.WriteStartObject("works");
            foreach (var (id, h) in Works.OrderBy(p => p.Key))
            {
                w.WriteStartArray(id.ToString(CultureInfo.InvariantCulture));
                foreach (var s in new[] { h.All, h.Notes, h.Star, h.Flags, h.Folders }) w.WriteStringValue(s);
                w.WriteEndArray();
            }
            w.WriteEndObject();
            WriteMap(w, "positions", Positions);
            WriteMap(w, "stats", Stats);
            if (LastSyncedAt is { } at) w.WriteString("lastSyncedAt", CloudJson.Date(at));
            if (Email is { } e) w.WriteString("email", e);
            if (Plan is { } p) w.WriteString("plan", p);
            if (PassToken is { } t) w.WriteString("pass", t);
            w.WriteEndObject();
        }
        return stream.ToArray();
    }

    private static void WriteMap(Utf8JsonWriter w, string name, Dictionary<int, string> map)
    {
        w.WriteStartObject(name);
        foreach (var (id, h) in map.OrderBy(p => p.Key)) w.WriteString(id.ToString(CultureInfo.InvariantCulture), h);
        w.WriteEndObject();
    }

    public static CloudSyncState? Decode(byte[] data)
    {
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return null;
            string? Get(string name) => root.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
            var state = new CloudSyncState
            {
                Cursor = Get("cursor"),
                LastSyncedAt = CloudJson.ParseDate(Get("lastSyncedAt")),
                Email = Get("email"),
                Plan = Get("plan"),
                PassToken = Get("pass"),
            };
            if (root.TryGetProperty("works", out var works) && works.ValueKind == JsonValueKind.Object)
                foreach (var p in works.EnumerateObject())
                {
                    if (!int.TryParse(p.Name, NumberStyles.Integer, CultureInfo.InvariantCulture, out var id) || p.Value.ValueKind != JsonValueKind.Array) continue;
                    var parts = p.Value.EnumerateArray().Select(x => x.ValueKind == JsonValueKind.String ? x.GetString()! : "").ToList();
                    if (parts.Count == 5) state.Works[id] = new CloudWorkHashes(parts[0], parts[1], parts[2], parts[3], parts[4]);
                }
            ReadMap(root, "positions", state.Positions);
            ReadMap(root, "stats", state.Stats);
            return state;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static void ReadMap(JsonElement root, string name, Dictionary<int, string> map)
    {
        if (!root.TryGetProperty(name, out var v) || v.ValueKind != JsonValueKind.Object) return;
        foreach (var p in v.EnumerateObject())
            if (int.TryParse(p.Name, NumberStyles.Integer, CultureInfo.InvariantCulture, out var id) && p.Value.ValueKind == JsonValueKind.String)
                map[id] = p.Value.GetString()!;
    }
}

/// <summary>The library as the sync sees it, taken on the records thread.</summary>
public sealed class CloudSnapshot
{
    public Dictionary<int, CloudWork> Works { get; } = [];
    public Dictionary<int, CloudPosition> Positions { get; } = [];
    public Dictionary<int, CloudStat> Stats { get; } = [];
    /// <summary>The works whose text is on this PC (shown on the web).</summary>
    public HashSet<int> Downloaded { get; } = [];

    public sealed class Digests
    {
        public Dictionary<int, CloudWorkHashes> Works { get; init; } = [];
        public Dictionary<int, string> Positions { get; init; } = [];
        public Dictionary<int, string> Stats { get; init; } = [];
    }

    /// <summary>Digests of every record; run off the UI thread.</summary>
    public Digests Hashes() => new()
    {
        Works = Works.ToDictionary(p => p.Key, p => CloudHash.Work(p.Value)),
        Positions = Positions.ToDictionary(p => p.Key, p => CloudHash.Position(p.Value)),
        Stats = Stats.ToDictionary(p => p.Key, p => CloudHash.Stat(p.Value)),
    };
}

public static class CloudSyncPlan
{
    /// <summary>Everything this PC has to tell the server (Swift:
    /// <c>CloudSyncPlan.request</c>): each record that isn't what was last
    /// agreed, and the deletions of works synced before. Changed parts of a
    /// known work carry a fresh stamp (<paramref name="now"/>, or the note's
    /// own edit time); a work the server hasn't agreed on yet goes without
    /// stamps, so the server joins the two copies.</summary>
    public static CloudSyncRequest Request(CloudSnapshot snapshot, CloudSnapshot.Digests hashes, CloudSyncState state,
                                           IReadOnlyDictionary<int, DateTimeOffset> deletions, DateTimeOffset now)
    {
        var req = new CloudSyncRequest { Cursor = state.Cursor };
        var stamp = CloudLimits.Second(now);
        foreach (var (id, work) in snapshot.Works.OrderBy(p => p.Key))
        {
            if (!hashes.Works.TryGetValue(id, out var h)) continue;
            state.Works.TryGetValue(id, out var @base);
            if (@base == h) continue;
            var o = work.Sanitized();
            if (@base is not null)
            {
                var changed = CloudMerge.Changed(@base, h);
                o.NotesAt = changed.HasFlag(CloudChanged.Notes) ? o.NotesAt ?? stamp : null;
                o.StarredAt = changed.HasFlag(CloudChanged.Star) ? stamp : null;
                o.FlagsAt = changed.HasFlag(CloudChanged.Flags) ? stamp : null;
                o.FoldersAt = changed.HasFlag(CloudChanged.Folders) ? stamp : null;
            }
            else
            {
                o.StarredAt = null;
                o.FlagsAt = null;
                o.FoldersAt = null;
            }
            req.Works.Add(o);
        }
        // A library that's suddenly empty is more likely a store that didn't
        // load than a reader who deleted everything: never send that.
        var missing = state.Works.Keys.Where(id => !snapshot.Works.ContainsKey(id)).Order().ToList();
        if (!(snapshot.Works.Count == 0 && missing.Count > 20))
            req.Deleted = missing.Select(id => new CloudDeletion(id, CloudLimits.Second(deletions.TryGetValue(id, out var at) ? at : now))).ToList();
        foreach (var (id, p) in snapshot.Positions.OrderBy(p => p.Key))
            if (state.Positions.GetValueOrDefault(id) != hashes.Positions.GetValueOrDefault(id)) req.Positions.Add(p.Sanitized());
        foreach (var (id, s) in snapshot.Stats.OrderBy(p => p.Key))
            if (state.Stats.GetValueOrDefault(id) != hashes.Stats.GetValueOrDefault(id)) req.Stats.Add(s.Sanitized());
        return req;
    }

    /// <summary>The next request's share of what's left to send, within the server's limits.</summary>
    public static CloudSyncRequest Take(CloudSyncRequest pending)
    {
        static List<T> Cut<T>(List<T> list, int n)
        {
            var head = list.Take(n).ToList();
            list.RemoveRange(0, head.Count);
            return head;
        }
        return new CloudSyncRequest
        {
            Cursor = pending.Cursor,
            Works = Cut(pending.Works, CloudSyncRequest.WorksLimit),
            Deleted = Cut(pending.Deleted, CloudSyncRequest.DeletedLimit),
            Positions = Cut(pending.Positions, CloudSyncRequest.PositionsLimit),
            Stats = Cut(pending.Stats, CloudSyncRequest.StatsLimit),
        };
    }

    /// <summary>The digests to keep for a record after taking the server's
    /// copy in: a part the PC now holds as the server does is agreed; any
    /// other part is left out of agreement, so it goes back to the server.</summary>
    public static CloudWorkHashes Agreed(CloudWork device, CloudWork server)
    {
        var d = CloudHash.Work(device);
        var s = CloudHash.Work(server);
        return new CloudWorkHashes(
            d.All == s.All ? d.All : "",
            d.Notes == s.Notes ? d.Notes : "",
            d.Star == s.Star ? d.Star : "",
            d.Flags == s.Flags ? d.Flags : "",
            d.Folders == s.Folders ? d.Folders : "");
    }
}

/// <summary>
/// Fanficly Cloud on this PC (Swift: <c>CloudSync</c>): the optional sign-in
/// (Settings → Fanficly Cloud) and the automatic two-way sync of the library,
/// reading places, reading time and the Cloud+ pass. Signed out, nothing here
/// talks to any server.
///
/// The sync runs a few seconds after any library change (the app's
/// <see cref="LibraryStore.Changed"/> hook calls <see cref="Queue"/>), at
/// launch, when the window comes back after a minute or more away, and every
/// ten minutes while the app runs. Records are read and written on
/// <see cref="Records"/> (the UI thread); hashing and the requests run on the
/// pool, one sync at a time.
/// </summary>
public sealed class CloudSync
{
    /// <summary>The app-wide instance; null until the app sets it (never in demo mode).</summary>
    public static CloudSync? Shared { get; set; }

    private readonly LibraryStore _store;
    private readonly ICloudService _service;
    private readonly ICloudTokenStore _tokenStore;
    private readonly string? _statePath;
    private readonly IKeyValueStore _settings;
    private readonly bool _enabled;
    private readonly Lock _gate = new();
    private CloudSyncState _state;
    private CloudTokens? _tokens;
    private CancellationTokenSource _lifetime = new();
    private CancellationTokenSource? _queued;
    private CancellationTokenSource? _signIn;
    private Task? _running;
    /// <summary>The lifetime token the running loop was started with.</summary>
    private CancellationToken _runningToken;
    private bool _runAgain;
    private bool _isApplying;
    private Timer? _periodic;
    private DateTimeOffset _lastAttempt = DateTimeOffset.MinValue;
    /// <summary>Summaries as text, by work, so a sync doesn't convert every one each time.</summary>
    private readonly Dictionary<int, (string Html, string Text)> _summaryText = [];

    public CloudSync(LibraryStore store, ICloudService service, ICloudTokenStore tokenStore, string? statePath,
                     IKeyValueStore settings, bool enabled = true)
    {
        _store = store;
        _service = service;
        _tokenStore = tokenStore;
        _statePath = statePath;
        _settings = settings;
        _enabled = enabled;
        _tokens = enabled ? tokenStore.Load() : null;
        _state = (_tokens is null ? null : ReadState()) ?? new CloudSyncState();
    }

    // MARK: State the app shows

    public bool IsSignedIn => _tokens is not null;
    public string? Email => _state.Email;
    public string? Plan => _state.Plan;
    public DateTimeOffset? LastSyncedAt => _state.LastSyncedAt;
    /// <summary>The last Cloud+ pass the server sent (null signed out).</summary>
    public string? PassToken => _state.PassToken;
    public bool IsSyncing { get; private set; }
    public bool IsSigningIn { get; private set; }
    /// <summary>Why the last sync or sign-in didn't work, for Settings.</summary>
    public string? LastError { get; private set; }

    /// <summary>Something above changed. Raised on whatever thread changed it.</summary>
    public event Action? Changed;

    /// <summary>A new Cloud+ pass (or null: signed out, or the account has none).</summary>
    public Action<string?>? PassReceived { get; set; }

    /// <summary>Where records are read and changed: the UI thread, which the app sets.</summary>
    public RecordsThread? Records { get; set; }

    public Action<string>? Log { get; set; }
    public Func<DateTimeOffset> Now { get; set; } = () => DateTimeOffset.UtcNow;
    public TimeSpan Debounce { get; set; } = TimeSpan.FromSeconds(3);
    public static readonly TimeSpan Interval = TimeSpan.FromMinutes(10);
    /// <summary>How long the window must have been away before coming back syncs.</summary>
    public static readonly TimeSpan ActivationGap = TimeSpan.FromMinutes(1);

    /// <summary>The plan's name for Settings.</summary>
    public string? PlanName => Plan switch
    {
        null => null,
        "free" => "Free",
        "trial" => "Free trial",
        "plus" => "Cloud+",
        { Length: > 0 } p => char.ToUpperInvariant(p[0]) + p[1..],
        _ => null,
    };

    private void RaiseChanged() => Changed?.Invoke();

    private CloudSyncState? ReadState()
    {
        if (_statePath is null) return null;
        try { return File.Exists(_statePath) ? CloudSyncState.Decode(File.ReadAllBytes(_statePath)) : null; }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    private void SaveState()
    {
        lock (_gate) SaveStateLocked();
    }

    /// <summary>Writes the state file; call with the gate held, so a sign-out
    /// that deletes it can't run in between and leave it behind.</summary>
    private void SaveStateLocked()
    {
        if (_statePath is null || _tokens is null) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_statePath)!);
            var temp = _statePath + ".tmp";
            File.WriteAllBytes(temp, _state.Encode());
            File.Move(temp, _statePath, overwrite: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Log?.Invoke($"Fanficly Cloud: couldn't save the sync state ({e.GetType().Name})");
        }
    }

    // MARK: Signing in and out

    /// <summary>Signs in through Fanficly Cloud's own page, which
    /// <paramref name="authenticate"/> opens in the browser and waits on
    /// (<see cref="CloudLoopback"/>), then syncs at once. Null from it means
    /// the reader gave up; so does <see cref="CancelSignIn"/>.</summary>
    public async Task SignInAsync(Func<CancellationToken, Task<(CloudSignInRequest Request, Uri Callback)?>> authenticate)
    {
        if (!_enabled || IsSigningIn) return;
        IsSigningIn = true;
        LastError = null;
        var cts = _signIn = new CancellationTokenSource();
        RaiseChanged();
        try
        {
            if (await authenticate(cts.Token).ConfigureAwait(false) is not { } result) return;
            var code = result.Request.Code(result.Callback);
            var tokens = await _service.TokensAsync(code, result.Request, cts.Token).ConfigureAwait(false);
            _tokenStore.Save(tokens);
            lock (_gate)
            {
                _tokens = tokens;
                _state = new CloudSyncState();
                _lifetime = new CancellationTokenSource();
            }
            SaveState();
        }
        catch (OperationCanceledException)
        {
            return;
        }
        catch (CloudException e)
        {
            LastError = e.Message;
            return;
        }
        catch (Exception e)
        {
            Log?.Invoke($"Fanficly Cloud sign-in failed: {e.GetType().Name}");
            LastError = new CloudException(CloudErrorKind.SignInRefused, null).Message;
            return;
        }
        finally
        {
            IsSigningIn = false;
            _signIn = null;
            cts.Dispose();
            RaiseChanged();
        }
        StartPeriodic();
        await SyncNowAsync().ConfigureAwait(false);
    }

    /// <summary>Ending the last connection on Fanficly Cloud after a sign-out.</summary>
    public Task Revoking { get; private set; } = Task.CompletedTask;

    /// <summary>Stops waiting for the browser.</summary>
    public void CancelSignIn() => _signIn?.Cancel();

    /// <summary>Signs out on this PC. The library stays here and on Fanficly
    /// Cloud; the next sign-in joins them again.</summary>
    public void SignOut()
    {
        CloudTokens? tokens;
        lock (_gate)
        {
            _queued?.Cancel();
            _lifetime.Cancel();
            tokens = _tokens;
        }
        StopPeriodic();
        if (tokens is not null) Revoking = Task.Run(() => _service.RevokeAsync(tokens));
        ForgetAccount();
        LastError = null;
        RaiseChanged();
    }

    private void ForgetAccount()
    {
        _tokenStore.Save(null);
        lock (_gate)
        {
            _tokens = null;
            _state = new CloudSyncState();
            if (_statePath is not null)
            {
                try { File.Delete(_statePath); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            }
            // Under the gate too: a sync's pass can't land after this one.
            PassReceived?.Invoke(null);
        }
    }

    /// <summary>A token that works now, refreshed when it's about to run out.</summary>
    private async Task<string> AccessTokenAsync(CancellationToken ct)
    {
        var tokens = _tokens ?? throw new CloudException(CloudErrorKind.SignedOut, null);
        if (!tokens.IsFresh(Now()))
        {
            tokens = await _service.RefreshedAsync(tokens, ct).ConfigureAwait(false);
            // Signed out while the refresh was out: don't sign back in.
            if (_tokens is null) throw new CloudException(CloudErrorKind.SignedOut, null);
            _tokenStore.Save(tokens);
            _tokens = tokens;
        }
        return tokens.AccessToken;
    }

    /// <summary>Calls the server with a fresh token, refreshing once if it says the token ran out.</summary>
    private async Task<T> WithTokenAsync<T>(Func<string, Task<T>> body, CancellationToken ct)
    {
        try
        {
            return await body(await AccessTokenAsync(ct).ConfigureAwait(false)).ConfigureAwait(false);
        }
        catch (CloudException e) when (e.Kind == CloudErrorKind.SignedOut && _tokens?.RefreshToken is not null)
        {
            _tokens = _tokens with { ExpiresAt = DateTimeOffset.MinValue };
            return await body(await AccessTokenAsync(ct).ConfigureAwait(false)).ConfigureAwait(false);
        }
    }

    // MARK: When to sync

    /// <summary>A library change: syncs a few seconds later, once the changes settle.</summary>
    public void Queue()
    {
        if (!_enabled || !IsSignedIn || _isApplying) return;
        CancellationTokenSource cts;
        lock (_gate)
        {
            _queued?.Cancel();
            cts = _queued = CancellationTokenSource.CreateLinkedTokenSource(_lifetime.Token);
        }
        _ = Task.Run(async () =>
        {
            try { await Task.Delay(Debounce, cts.Token).ConfigureAwait(false); }
            catch (OperationCanceledException) { return; }
            await SyncNowAsync().ConfigureAwait(false);
        });
    }

    /// <summary>Launch, or the window back after a while: syncs now, and every ten minutes after.</summary>
    public void BecameActive()
    {
        if (!_enabled || !IsSignedIn) return;
        StartPeriodic();
        if (Now() - _lastAttempt < ActivationGap) return;
        _ = SyncNowAsync();
    }

    private void StartPeriodic()
    {
        lock (_gate)
            _periodic ??= new Timer(_ => _ = SyncNowAsync(), null, Interval, Interval);
    }

    private void StopPeriodic()
    {
        lock (_gate)
        {
            _periodic?.Dispose();
            _periodic = null;
        }
    }

    /// <summary>Syncs now (Settings → Sync Now, and every trigger above). A
    /// sync asked for while one runs runs once more after it. A loop that a
    /// sign-out cancelled doesn't count: the next account gets its own.</summary>
    public Task SyncNowAsync()
    {
        if (!_enabled || !IsSignedIn) return Task.CompletedTask;
        lock (_gate)
        {
            if (_running is { } running && !_runningToken.IsCancellationRequested)
            {
                _runAgain = true;
                return running;
            }
            var ct = _runningToken = _lifetime.Token;
            _runAgain = false;
            return _running = Task.Run(() => LoopAsync(ct));
        }
    }

    private async Task LoopAsync(CancellationToken ct)
    {
        IsSyncing = true;
        RaiseChanged();
        try
        {
            while (true)
            {
                _lastAttempt = Now();
                var stop = false;
                try
                {
                    await SyncAsync(ct).ConfigureAwait(false);
                    LastError = null;
                }
                catch (Exception) when (ct.IsCancellationRequested)
                {
                    // Signed out meanwhile: nothing to report.
                    stop = true;
                }
                catch (CloudException e) when (e.Kind == CloudErrorKind.SignedOut)
                {
                    Log?.Invoke("Fanficly Cloud signed this PC out");
                    StopPeriodic();
                    ForgetAccount();
                    LastError = e.Message;
                    stop = true;
                }
                catch (CloudException e)
                {
                    Log?.Invoke("Fanficly Cloud sync failed");
                    LastError = e.Message;
                    stop = true;
                }
                catch (Exception e)
                {
                    Log?.Invoke($"Fanficly Cloud sync failed: {e}");
                    LastError = "Syncing with Fanficly Cloud didn't finish. The app tries again later.";
                    stop = true;
                }
                lock (_gate)
                {
                    // Ending and clearing _running happen together, so a sync
                    // asked for after this check starts a loop of its own.
                    if (stop || !_runAgain || !IsSignedIn || ct.IsCancellationRequested)
                    {
                        if (_running is not null && _runningToken == ct)
                        {
                            _running = null;
                            _runAgain = false;
                        }
                        return;
                    }
                    _runAgain = false;
                }
            }
        }
        finally
        {
            bool idle;
            lock (_gate)
            {
                if (_running is not null && _runningToken == ct && _running.IsCompleted)
                    _running = null;
                idle = _running is null || _runningToken == ct;
            }
            if (idle) IsSyncing = false;
            RaiseChanged();
        }
    }

    // MARK: The sync

    /// <summary>One sync: send what changed, take in what changed elsewhere,
    /// and once more for anything the server's answer left to send back.</summary>
    private async Task SyncAsync(CancellationToken ct)
    {
        var state = _state;
        for (var round = 0; round < 3; round++)
        {
            var snapshot = await RecordsThread.RunAsync(Records, TakeSnapshot).ConfigureAwait(false);
            var hashes = snapshot.Hashes();
            ct.ThrowIfCancellationRequested();
            var known = new Dictionary<int, CloudWorkHashes>(_state.Works);
            var pending = CloudSyncPlan.Request(snapshot, hashes, _state, WorkDeletions(), Now());
            if (round > 0 && pending.IsEmpty) break;
            foreach (var w in pending.Works) w.Downloaded = snapshot.Downloaded.Contains(w.Ao3Id);
            var pages = 0;
            bool more;
            do
            {
                var body = CloudSyncPlan.Take(pending);
                body.Cursor = _state.Cursor;
                var response = await WithTokenAsync(t => _service.SyncAsync(body, t, ct), ct).ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();
                if (!IsSignedIn) return;
                await RecordsThread.RunAsync(Records, () => Apply(response, body, hashes, known, state, ct)).ConfigureAwait(false);
                lock (_gate)
                {
                    // Signed out while the answer was applied: it belongs to no one now.
                    if (!ReferenceEquals(state, _state) || ct.IsCancellationRequested) throw new OperationCanceledException(ct);
                    state.Cursor = response.Cursor;
                    if (response.Account is { } account)
                    {
                        state.Email = account.Email;
                        state.Plan = account.Plan;
                    }
                    if (response.HasPass)
                    {
                        state.PassToken = response.PassToken;
                        PassReceived?.Invoke(response.PassToken);
                    }
                    state.LastSyncedAt = Now();
                    SaveStateLocked();
                }
                RaiseChanged();
                more = response.More;
                pages++;
            } while ((!pending.IsEmpty || more) && pages < 200);
        }
    }

    /// <summary>This PC's deletion markers for works, by id.</summary>
    private Dictionary<int, DateTimeOffset> WorkDeletions()
    {
        var o = new Dictionary<int, DateTimeOffset>();
        var kind = SyncDeletions.Raw(DeletionKind.Work);
        foreach (var d in SyncDeletions.Local(_settings))
            if (d.Kind == kind && int.TryParse(d.Key, NumberStyles.Integer, CultureInfo.InvariantCulture, out var id))
                o[id] = o.TryGetValue(id, out var at) && at > d.DeletedAt ? at : d.DeletedAt;
        return o;
    }

    /// <summary>Only AO3 works sync; imported books (negative ids) stay on the PC.</summary>
    public static bool Syncs(int ao3Id) => ao3Id > 0;

    private CloudSnapshot TakeSnapshot()
    {
        var s = new CloudSnapshot();
        foreach (var work in _store.Works)
        {
            if (!Syncs(work.Ao3Id)) continue;
            s.Works[work.Ao3Id] = Wire(work);
            if (WorkPersistence.IsDownloaded(work)) s.Downloaded.Add(work.Ao3Id);
        }
        foreach (var p in _store.All<ReadingProgress>())
            if (Syncs(p.Ao3Id)) s.Positions[p.Ao3Id] = Wire(p);
        foreach (var st in _store.All<ReadingStat>())
            if (Syncs(st.Ao3Id)) s.Stats[st.Ao3Id] = Wire(st);
        return s;
    }

    // MARK: Model ⇄ wire

    internal CloudWork Wire(Work work)
    {
        string text;
        if (_summaryText.TryGetValue(work.Ao3Id, out var cached) && cached.Html == work.Summary) text = cached.Text;
        else
        {
            text = LibraryCsv.PlainText(work.Summary);
            _summaryText[work.Ao3Id] = (work.Summary, text);
        }
        return new CloudWork
        {
            Ao3Id = work.Ao3Id,
            Title = work.Title,
            Author = work.AuthorName,
            AuthorUsername = work.AuthorUsername,
            Summary = text,
            Rating = work.Rating,
            Warnings = [.. work.Warnings],
            Categories = [.. work.Categories],
            Fandoms = [.. work.Fandoms],
            Characters = [.. work.Characters],
            Relationships = [.. work.Relationships],
            Freeforms = [.. work.Freeforms],
            Language = work.Language,
            Words = work.WordCount,
            ChaptersWritten = work.ChapterCount,
            ChaptersTotal = work.TotalChapters,
            Complete = work.IsComplete,
            Kudos = work.Kudos,
            Hits = work.Hits,
            Bookmarks = work.BookmarksCount,
            Comments = work.CommentsCount,
            Published = work.PublishedAt,
            Updated = work.UpdatedAt,
            SavedAt = work.SavedAt,
            LastReadAt = work.LastReadAt,
            LastReadChapter = work.LastReadChapter,
            Progress = work.LastReadProgress,
            Starred = work.IsStarred,
            Pinned = work.IsPinned,
            Following = work.IsFollowed,
            Folders = work.Folders.Select(f => f.Name).Order(StringComparer.Ordinal).ToList(),
            Note = work.Note,
            PersonalTags = [.. work.PersonalTags],
            NotesAt = work.NotesUpdatedAt,
        }.Sanitized();
    }

    internal static CloudPosition Wire(ReadingProgress p) =>
        new CloudPosition(p.Ao3Id, p.ChapterIndex, p.ParagraphIndex, p.Title, p.Author, p.UpdatedAt).Sanitized();

    internal static CloudStat Wire(ReadingStat s) => new CloudStat
    {
        Ao3Id = s.Ao3Id,
        Title = s.Title,
        Author = s.Author,
        Fandoms = [.. s.Fandoms],
        Categories = [.. s.Categories],
        Relationships = [.. s.Relationships],
        Rating = s.Rating,
        WordCount = s.WordCount,
        FirstReadAt = s.FirstReadAt,
        LastReadAt = s.LastReadAt,
        TotalSeconds = s.TotalSeconds,
        DaySeconds = new Dictionary<string, double>(s.DaySeconds),
        MaxProgress = s.MaxProgress,
        WorkComplete = s.WorkIsComplete,
    }.Sanitized();

    private static bool Same(IReadOnlyList<string> a, IReadOnlyList<string> b) => a.SequenceEqual(b, StringComparer.Ordinal);

    /// <summary>Writes a merged work into the record, touching only what differs.</summary>
    private void Write(CloudWork w, Work work, Dictionary<string, CustomFolder> folders)
    {
        if (work.Title != w.Title) work.Title = w.Title;
        if (work.AuthorName != w.Author) work.AuthorName = w.Author;
        if (work.AuthorUsername != w.AuthorUsername) work.AuthorUsername = w.AuthorUsername;
        if (CloudText.Lines(Wire(work).Summary) != CloudText.Lines(w.Summary)) work.Summary = CloudText.Html(w.Summary);
        if (work.Rating != w.Rating) work.Rating = w.Rating;
        if (!Same(work.Warnings, w.Warnings)) work.Warnings = [.. w.Warnings];
        if (!Same(work.Categories, w.Categories)) work.Categories = [.. w.Categories];
        if (!Same(work.Fandoms, w.Fandoms)) work.Fandoms = [.. w.Fandoms];
        if (!Same(work.Characters, w.Characters)) work.Characters = [.. w.Characters];
        if (!Same(work.Relationships, w.Relationships)) work.Relationships = [.. w.Relationships];
        if (!Same(work.Freeforms, w.Freeforms)) work.Freeforms = [.. w.Freeforms];
        work.Language = w.Language;
        work.WordCount = w.Words ?? 0;
        work.ChapterCount = w.ChaptersWritten ?? work.ChapterCount;
        work.TotalChapters = w.ChaptersTotal;
        work.IsComplete = w.Complete;
        work.Kudos = w.Kudos ?? 0;
        work.Hits = w.Hits ?? 0;
        work.BookmarksCount = w.Bookmarks ?? 0;
        work.CommentsCount = w.Comments ?? 0;
        if (CloudLimits.Second(work.PublishedAt) != w.Published) work.PublishedAt = w.Published;
        if (CloudLimits.Second(work.UpdatedAt) != w.Updated) work.UpdatedAt = w.Updated;
        if (CloudLimits.Second(work.SavedAt) != w.SavedAt) work.SavedAt = w.SavedAt;
        if (CloudLimits.Second(work.LastReadAt) != w.LastReadAt) work.LastReadAt = w.LastReadAt;
        work.LastReadChapter = w.LastReadChapter;
        if (CloudLimits.Fraction(work.LastReadProgress) != w.Progress) work.LastReadProgress = w.Progress;
        work.IsStarred = w.Starred;
        work.IsPinned = w.Pinned;
        if (w.Following && !work.IsFollowed)
        {
            // Followed on another device: alerts start from the chapters it has now.
            work.FollowedAt ??= Now();
            work.LastSeenChapterCount ??= work.ChapterCount;
        }
        work.IsFollowed = w.Following;
        if (w.Note != work.Note || !Same(work.PersonalTags, w.PersonalTags))
        {
            work.Note = w.Note;
            work.PersonalTags = [.. w.PersonalTags];
            work.NotesUpdatedAt = w.NotesAt;
        }
        else if (w.NotesAt is { } stamp && CloudLimits.Second(work.NotesUpdatedAt) != stamp)
        {
            work.NotesUpdatedAt = stamp;
        }
        var current = work.Folders.Select(f => f.Name).ToHashSet(StringComparer.Ordinal);
        if (!current.SetEquals(w.Folders))
        {
            work.Folders.Clear();
            foreach (var name in w.Folders.Distinct(StringComparer.Ordinal))
            {
                if (!folders.TryGetValue(name, out var folder))
                {
                    folder = new CustomFolder(name);
                    _store.Insert(folder);
                    folders[name] = folder;
                }
                work.Folders.Add(folder);
            }
        }
    }

    // MARK: Taking the server's answer in

    private void Apply(CloudSyncResponse response, CloudSyncRequest sent, CloudSnapshot.Digests snapshot,
                       Dictionary<int, CloudWorkHashes> known, CloudSyncState state, CancellationToken ct)
    {
        // On the records thread, like SignOut: either this runs for the account
        // that asked, or not at all.
        if (!ReferenceEquals(state, _state) || ct.IsCancellationRequested) return;
        _isApplying = true;
        try
        {
            ApplyRecords(response, sent, snapshot, known);
        }
        finally
        {
            _isApplying = false;
        }
    }

    private void ApplyRecords(CloudSyncResponse response, CloudSyncRequest sent, CloudSnapshot.Digests snapshot,
                              Dictionary<int, CloudWorkHashes> known)
    {
        var works = new Dictionary<int, Work>();
        foreach (var w in _store.Works) works.TryAdd(w.Ao3Id, w);
        var folders = new Dictionary<string, CustomFolder>(StringComparer.Ordinal);
        foreach (var f in _store.All<CustomFolder>()) folders.TryAdd(f.Name, f);
        var deletions = WorkDeletions();
        var changedWorks = new List<Work>();
        var returned = response.Works.Select(w => w.Ao3Id).ToHashSet();
        var sentIds = sent.Works.Select(w => w.Ao3Id).ToHashSet();
        var removed = response.Deleted.Select(d => d.Ao3Id).ToHashSet();
        var dirty = false;

        foreach (var server in response.Works)
        {
            if (!Syncs(server.Ao3Id)) continue;
            var id = server.Ao3Id;
            if (works.TryGetValue(id, out var work))
            {
                // Never synced and not in this request: it goes out unstamped
                // later in this sync, the server joins the two copies and its
                // answer is taken in then. Joining here would stamp the join as
                // this PC's edit and undo a removal made elsewhere.
                var joined = known.ContainsKey(id) || sentIds.Contains(id);
                if (!joined) continue;
                var device = Wire(work);
                var changed = snapshot.Works.TryGetValue(id, out var before)
                    ? CloudMerge.Changed(before, CloudHash.Work(device)) : CloudChanged.All;
                var merged = CloudMerge.Work(device, server, changed);
                if (!merged.SameAs(device))
                {
                    Write(merged, work, folders);
                    changedWorks.Add(work);
                    dirty = true;
                }
                _state.Works[id] = CloudSyncPlan.Agreed(Wire(work), server);
            }
            else
            {
                // Deleted here since it was saved there: the deletion goes out instead.
                if (deletions.TryGetValue(id, out var deletedAt) && CloudLimits.Second(deletedAt) >= CloudLimits.Second(server.SavedAt))
                {
                    _state.Works[id] = CloudWorkHashes.Dirty;
                    continue;
                }
                var fresh = new Work(id, server.Title, server.Author);
                _store.Insert(fresh);
                works[id] = fresh;
                Write(server.Sanitized(), fresh, folders);
                changedWorks.Add(fresh);
                dirty = true;
                _state.Works[id] = CloudSyncPlan.Agreed(Wire(fresh), server);
            }
        }

        foreach (var deletion in response.Deleted)
        {
            var id = deletion.Ao3Id;
            _state.Works.Remove(id);
            if (!works.TryGetValue(id, out var work)) continue;
            // Saved again here since: it stays, and goes back to the server.
            if (CloudLimits.Second(work.SavedAt) <= CloudLimits.Second(deletion.DeletedAt))
            {
                // Marked like a delete made here, so the sync folder's backup
                // carries it too instead of bringing the work back.
                SyncDeletions.Record(_settings, DeletionKind.Work, id, deletion.DeletedAt);
                WorkPersistence.RemoveWork(work, _store);
                works.Remove(id);
                changedWorks.Remove(work);
                dirty = true;
            }
        }

        // What went out and came back unchanged is agreed as sent.
        foreach (var w in sent.Works)
            if (!returned.Contains(w.Ao3Id) && !removed.Contains(w.Ao3Id) && snapshot.Works.TryGetValue(w.Ao3Id, out var h))
                _state.Works[w.Ao3Id] = h;
        foreach (var d in sent.Deleted)
            if (!returned.Contains(d.Ao3Id)) _state.Works.Remove(d.Ao3Id);

        var positions = new Dictionary<int, ReadingProgress>();
        foreach (var p in _store.All<ReadingProgress>()) positions.TryAdd(p.Ao3Id, p);
        var returnedPositions = response.Positions.Select(p => p.Ao3Id).ToHashSet();
        foreach (var server in response.Positions)
        {
            if (!Syncs(server.Ao3Id)) continue;
            var s = server.Sanitized();
            if (positions.TryGetValue(s.Ao3Id, out var local))
            {
                var device = Wire(local);
                if (CloudMerge.Position(device, s) == s && device != s)
                {
                    local.ChapterIndex = s.ChapterIndex;
                    local.ParagraphIndex = s.ParagraphIndex;
                    if (s.Title.Length > 0) local.Title = s.Title;
                    if (s.Author.Length > 0) local.Author = s.Author;
                    local.UpdatedAt = s.UpdatedAt;
                    dirty = true;
                }
            }
            else
            {
                local = new ReadingProgress(s.Ao3Id, s.ChapterIndex, s.ParagraphIndex, s.Title, s.Author, s.UpdatedAt);
                _store.Insert(local);
                positions[s.Ao3Id] = local;
                dirty = true;
            }
            var after = CloudHash.Position(Wire(local));
            _state.Positions[s.Ao3Id] = after == CloudHash.Position(s) ? after : "";
        }
        foreach (var p in sent.Positions)
            if (!returnedPositions.Contains(p.Ao3Id) && snapshot.Positions.TryGetValue(p.Ao3Id, out var h))
                _state.Positions[p.Ao3Id] = h;

        var stats = new Dictionary<int, ReadingStat>();
        foreach (var st in _store.All<ReadingStat>()) stats.TryAdd(st.Ao3Id, st);
        var returnedStats = response.Stats.Select(s => s.Ao3Id).ToHashSet();
        foreach (var server in response.Stats)
        {
            if (!Syncs(server.Ao3Id)) continue;
            var s = server.Sanitized();
            if (!stats.TryGetValue(s.Ao3Id, out var stat))
            {
                stat = new ReadingStat(s.Ao3Id, firstReadAt: s.FirstReadAt, lastReadAt: s.LastReadAt);
                _store.Insert(stat);
                stats[s.Ao3Id] = stat;
                dirty = true;
            }
            var m = CloudMerge.Stat(Wire(stat), s);
            if (m.Title != stat.Title) { stat.Title = m.Title; dirty = true; }
            if (m.Author != stat.Author) { stat.Author = m.Author; dirty = true; }
            if (!Same(m.Fandoms, stat.Fandoms)) { stat.Fandoms = m.Fandoms; dirty = true; }
            if (!Same(m.Categories, stat.Categories)) { stat.Categories = m.Categories; dirty = true; }
            if (!Same(m.Relationships, stat.Relationships)) { stat.Relationships = m.Relationships; dirty = true; }
            if (m.Rating != stat.Rating) { stat.Rating = m.Rating; dirty = true; }
            if (m.WordCount != stat.WordCount) { stat.WordCount = m.WordCount; dirty = true; }
            if (m.FirstReadAt < CloudLimits.Second(stat.FirstReadAt)) { stat.FirstReadAt = m.FirstReadAt; dirty = true; }
            if (m.LastReadAt > CloudLimits.Second(stat.LastReadAt)) { stat.LastReadAt = m.LastReadAt; dirty = true; }
            if (m.TotalSeconds > stat.TotalSeconds) { stat.TotalSeconds = m.TotalSeconds; dirty = true; }
            if (!SameDays(m.DaySeconds, stat.DaySeconds)) { stat.DaySeconds = m.DaySeconds; dirty = true; }
            if (m.MaxProgress > stat.MaxProgress) { stat.MaxProgress = m.MaxProgress; dirty = true; }
            if (m.WorkComplete && !stat.WorkIsComplete) { stat.WorkIsComplete = true; dirty = true; }
            var after = CloudHash.Stat(Wire(stat));
            _state.Stats[s.Ao3Id] = after == CloudHash.Stat(s) ? after : "";
        }
        foreach (var s in sent.Stats)
            if (!returnedStats.Contains(s.Ao3Id) && snapshot.Stats.TryGetValue(s.Ao3Id, out var h))
                _state.Stats[s.Ao3Id] = h;

        if (!dirty) return;
        // The app's Changed hook refreshes the widgets and queues the sync
        // folder's backup when that's on; it doesn't start another sync here.
        _store.TrySave();
        foreach (var work in changedWorks)
            if (work.IsInserted) WorkPersistence.IndexWork(work);
    }

    private static bool SameDays(IReadOnlyDictionary<string, double> a, IReadOnlyDictionary<string, double> b) =>
        a.Count == b.Count && a.All(p => b.TryGetValue(p.Key, out var v) && v == p.Value);
}
