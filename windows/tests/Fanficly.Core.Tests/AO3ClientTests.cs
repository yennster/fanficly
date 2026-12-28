using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>Exercises the live client's transport against a scripted handler:
/// status mapping, which failures retry (and how long they wait), cookies,
/// redirects and the CSRF flows. The Swift app had no tests here; this is the
/// riskiest seam of the port.</summary>
public sealed class AO3ClientTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "fanficly-client-tests-" + Guid.NewGuid().ToString("N"));
    private readonly FakeHandler _handler = new();
    private readonly InMemoryCookieVault _vault = new();
    private readonly List<TimeSpan> _sleeps = [];
    private bool _online = true;

    public void Dispose()
    {
        try { Directory.Delete(_dir, recursive: true); } catch (DirectoryNotFoundException) { }
    }

    private readonly AO3ErrorLog _errors = new();

    private AO3Client MakeClient(Throttle? throttle = null) =>
        new(Path.Combine(_dir, "library"), _vault, "9.9.9", handler: _handler, throttle: throttle ?? new Throttle(TimeSpan.Zero))
        {
            ErrorLog = _errors,
            Sleep = (d, _) => { lock (_sleeps) _sleeps.Add(d); return Task.CompletedTask; },
            IsNetworkAvailable = () => _online,
            ExportsDirectory = Path.Combine(_dir, "exports"),
        };

    private const string WorkHtml = """
        <html><body><dl class="stats"><dd class="chapters">3/5</dd><dd class="status">2024-03-12</dd></dl></body></html>
        """;

    // MARK: - Headers & status mapping

    [Fact]
    public async Task SendsIdentifyingHeaders()
    {
        _handler.Respond(_ => FakeHandler.Html(WorkHtml));
        var meta = await MakeClient().FetchWorkMetadataAsync(7);

        Assert.Equal(3, meta.ChapterCount);
        var req = Assert.Single(_handler.Requests);
        Assert.Equal("GET", req.Method);
        // The light page, not view_full_work (#148).
        Assert.Equal("https://archiveofourown.org/works/7?view_adult=true", req.Uri.AbsoluteUri);
        Assert.Equal("Fanficly/9.9.9 (Windows; https://github.com/yennster/fanficly)", req.Header("User-Agent"));
        Assert.Equal("text/html,application/xhtml+xml", req.Header("Accept"));
        Assert.Equal("en-US,en;q=0.9", req.Header("Accept-Language"));
    }

    [Fact]
    public async Task FetchSeriesRequestsTheSeriesPage()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="main" class="series-show region"><h2 class="heading">Shore</h2>
            <dl class="series meta group"><dt>Creator:</dt><dd><a rel="author" href="/users/ana/pseuds/ana">ana</a></dd></dl>
            <ul class="series work index group"><li id="work_11" class="work blurb group"><h4 class="heading"><a href="/works/11">One</a></h4></li></ul>
            </div></body></html>
            """));
        var series = await MakeClient().FetchSeriesAsync(9, 2);

        Assert.Equal("Shore", series.Title);
        Assert.Equal([11], series.Works.Select(w => w.Id));
        var req = Assert.Single(_handler.Requests);
        Assert.Equal("GET", req.Method);
        Assert.Equal("https://archiveofourown.org/series/9?page=2", req.Uri.AbsoluteUri);
    }

    [Fact]
    public async Task AsksForHttp3WithFallback()
    {
        _handler.Respond(_ => FakeHandler.Html(WorkHtml));
        await MakeClient().FetchWorkMetadataAsync(7);

        var req = Assert.Single(_handler.Requests);
        Assert.Equal(HttpVersion.Version30, req.Version);
        Assert.Equal(HttpVersionPolicy.RequestVersionOrLower, req.VersionPolicy);
    }

    [Fact]
    public async Task AsksForHttp3OutrightWhenPreferred()
    {
        _handler.Respond(_ => { var r = FakeHandler.Html(WorkHtml); r.Version = HttpVersion.Version30; return r; });
        var client = MakeClient();
        client.PreferHttp3 = true;
        await client.FetchWorkMetadataAsync(7);
        await client.FetchWorkMetadataAsync(8);

        Assert.All(_handler.Requests, req =>
        {
            Assert.Equal(HttpVersion.Version30, req.Version);
            Assert.Equal(HttpVersionPolicy.RequestVersionExact, req.VersionPolicy);
        });
    }

    /// <summary>Where QUIC can't connect (UDP blocked, a proxy) the same request
    /// goes again over HTTP/2 at once, and later ones skip HTTP/3.</summary>
    [Fact]
    public async Task FallsBackToHttp2WhenHttp3CantConnect()
    {
        _handler.Respond(req => req.Version.Major == 3
            ? throw new HttpRequestException(HttpRequestError.ConnectionError, "QUIC handshake failed")
            : FakeHandler.Html(WorkHtml));
        var lines = new List<string>();
        var client = MakeClient();
        client.PreferHttp3 = true;
        client.Log = lines.Add;

        Assert.Equal(3, (await client.FetchWorkMetadataAsync(7)).ChapterCount);
        await client.FetchWorkMetadataAsync(8);

        Assert.Equal(
            new (Version, HttpVersionPolicy)[]
            {
                (HttpVersion.Version30, HttpVersionPolicy.RequestVersionExact),
                (HttpVersion.Version20, HttpVersionPolicy.RequestVersionOrLower),
                (HttpVersion.Version20, HttpVersionPolicy.RequestVersionOrLower),
            },
            _handler.Requests.Select(r => (r.Version, r.VersionPolicy)));
        Assert.Contains(lines, l => l.StartsWith("HTTP/3 to archiveofourown.org failed", StringComparison.Ordinal)
                                    && l.Contains("QUIC handshake failed", StringComparison.Ordinal));
    }

    /// <summary>Where UDP is silently dropped the QUIC connect times out, which
    /// SocketsHttpHandler reports as a cancellation wrapping a TimeoutException.
    /// Nothing went out, so the request (even a POST) goes again over HTTP/2, and
    /// later requests skip HTTP/3.</summary>
    [Theory]
    [InlineData("GET")]
    [InlineData("POST")]
    public async Task FallsBackToHttp2WhenTheHttp3ConnectTimesOut(string method)
    {
        _handler.Respond(req => req.Version.Major == 3
            ? throw new TaskCanceledException("connect timed out", new TimeoutException("connect timed out"))
            : new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(WorkHtml) });
        var client = MakeClient();
        client.PreferHttp3 = true;
        var spec = new AO3Client.RequestSpec(new HttpMethod(method), new Uri("https://archiveofourown.org/works/7"),
            "text/html", [], method == "POST" ? "a=1" : null, TimeSpan.FromSeconds(30));

        Assert.Equal(200, (await client.PerformRequestAsync(spec)).Status);
        await client.FetchWorkMetadataAsync(8);

        Assert.Equal(
            new[] { HttpVersion.Version30, HttpVersion.Version20, HttpVersion.Version20 },
            _handler.Requests.Select(r => r.Version));
        Assert.Empty(_sleeps);
    }

    /// <summary>A slow but working HTTP/3 answer (AO3 search often takes 20–30 s to
    /// start) is waited for, not cut off and sent again over HTTP/2 (#147).</summary>
    [Fact]
    public async Task ASlowHttp3GetIsNotSentAgain()
    {
        _handler.RespondAsync(async (req, ct) =>
        {
            await Task.Delay(TimeSpan.FromSeconds(5.5), ct);
            var r = FakeHandler.Html(WorkHtml);
            r.Version = req.Version;
            return r;
        });
        var client = MakeClient();
        client.PreferHttp3 = true;

        Assert.Equal(3, (await client.FetchWorkMetadataAsync(7)).ChapterCount);

        var req = Assert.Single(_handler.Requests);
        Assert.Equal(HttpVersion.Version30, req.Version);
        Assert.Empty(_sleeps);
    }

    /// <summary>The HTTP/2 resend is a request of its own, so it waits for a throttle
    /// slot instead of going straight out (#147).</summary>
    [Fact]
    public async Task AnHttp2ResendWaitsForTheThrottle()
    {
        _handler.Respond(
            _ => throw new HttpRequestException(HttpRequestError.ConnectionError, "QUIC handshake failed"),
            _ => FakeHandler.Html(WorkHtml));
        var client = MakeClient(new Throttle(TimeSpan.FromSeconds(0.3)));
        client.PreferHttp3 = true;

        await client.FetchWorkMetadataAsync(7);

        Assert.Equal(2, _handler.Requests.Count);
        var gap = Stopwatch.GetElapsedTime(_handler.Requests[0].SentAt, _handler.Requests[1].SentAt);
        Assert.True(gap >= TimeSpan.FromSeconds(0.25), $"the resend went out {gap} after the first try");
    }

    /// <summary>A QUIC connection lost after a POST went out can surface as a
    /// connection error, so a POST isn't sent again over HTTP/2: a comment could
    /// land twice. Later requests still skip HTTP/3 (#147).</summary>
    [Fact]
    public async Task APostThatFailsOverHttp3IsNotSentAgain()
    {
        _handler.Respond(
            req => { var r = FakeHandler.Html(KudosPageHtml); r.Version = req.Version; return r; },
            _ => throw new HttpRequestException(HttpRequestError.ConnectionError, "QUIC connection lost"),
            _ => FakeHandler.Html(WorkHtml));
        var client = MakeClient();
        client.PreferHttp3 = true;

        var e = await Assert.ThrowsAsync<AO3Exception>(() => client.LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Network, e.Kind);
        Assert.Equal(["GET", "POST"], _handler.Requests.Select(r => r.Method));

        await client.FetchWorkMetadataAsync(8);
        Assert.Equal(HttpVersion.Version20, _handler.Requests[^1].Version);
    }

    /// <summary>Where HTTP/3 was never on offer (no QUIC, a proxy), nothing went
    /// out, so even a POST goes again over HTTP/2.</summary>
    [Fact]
    public async Task APostGoesAgainOverHttp2WhenHttp3WasNeverOnOffer()
    {
        _handler.Respond(
            req => req.Version.Major == 3
                ? throw new HttpRequestException(HttpRequestError.VersionNegotiationError, "HTTP/3 unavailable")
                : new HttpResponseMessage(HttpStatusCode.Created));
        var client = MakeClient();
        client.PreferHttp3 = true;

        var response = await client.PerformRequestAsync(new AO3Client.RequestSpec(HttpMethod.Post,
            new Uri("https://archiveofourown.org/kudos.js"), "*/*", [], "a=1", TimeSpan.FromSeconds(30)));

        Assert.Equal(201, response.Status);
        Assert.Equal(
            new (string, Version)[] { ("POST", HttpVersion.Version30), ("POST", HttpVersion.Version20) },
            _handler.Requests.Select(r => (r.Method, r.Version)));
    }

    [Fact]
    public async Task LogsEachRequestAsItsRouteShape()
    {
        _handler.Respond(_ => FakeHandler.Html(WorkHtml));
        var lines = new List<string>();
        var client = MakeClient();
        client.Log = lines.Add;
        await client.FetchWorkMetadataAsync(7);

        var line = Assert.Single(lines);
        // Which work was opened stays out of the log (#208), and so does the query.
        Assert.StartsWith("GET /works/{id} → 200 over HTTP/", line);
        Assert.Equal("GET /works/{id} ", line.Split('→')[0]);
        Assert.DoesNotContain("view_adult", line);
    }

    [Theory]
    [InlineData(401, AO3ErrorKind.Unauthorized)]
    [InlineData(403, AO3ErrorKind.Forbidden)]
    [InlineData(404, AO3ErrorKind.Http)]
    [InlineData(500, AO3ErrorKind.Http)]
    public async Task MapsErrorStatusesWithoutRetrying(int status, AO3ErrorKind kind)
    {
        _handler.Respond(_ => new HttpResponseMessage((HttpStatusCode)status));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(kind, e.Kind);
        if (kind == AO3ErrorKind.Http) Assert.Equal(status, e.Status);
        Assert.Single(_handler.Requests);
        Assert.Empty(_sleeps);
    }

    // A 403 is a sign-in problem only when it's AO3's login page (#146): Cloudflare's
    // bot challenge and block pages, and AO3's own forbidden pages, answer 403 to
    // signed-out readers too.

    /// <summary>Cloudflare's managed challenge ("Just a moment..."), trimmed.</summary>
    private const string ChallengeHtml = """
        <!DOCTYPE html><html lang="en-US"><head><title>Just a moment...</title></head><body>
        <h2 class="h2" id="challenge-running">Checking if the site connection is secure</h2>
        <script>(function(){window._cf_chl_opt={cvId: '3',cZone: "archiveofourown.org",cType: 'managed'};}());</script>
        </body></html>
        """;

    /// <summary>Cloudflare's firewall block page (error 1020), trimmed.</summary>
    private const string BlockHtml = """
        <!DOCTYPE html><html lang="en-US"><head><title>Attention Required! | Cloudflare</title></head><body>
        <div id="cf-error-details"><h1>Sorry, you have been blocked</h1></div></body></html>
        """;

    /// <summary>An AO3 page that isn't the login page, with the bot-detection script
    /// Cloudflare injects into ordinary pages.</summary>
    private const string AO3ForbiddenHtml = """
        <html><body><div id="main" class="errors-forbidden region"><h2 class="heading">Error 403</h2>
        <p>Sorry, you don't have permission to access the page you were trying to reach.</p></div>
        <script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script></body></html>
        """;

    private const string LoginPageHtml = """
        <html><body><div id="main" class="sessions-new system session region">
        <p>This work is only available to registered users of the Archive.</p>
        <div id="loginform"><form id="new_user" action="/users/login" method="post"><input name="user[login]"/></form></div>
        </div></body></html>
        """;

    private static HttpResponseMessage Forbidden(string html, string? cfMitigated = null)
    {
        var r = new HttpResponseMessage(HttpStatusCode.Forbidden) { Content = new StringContent(html, Encoding.UTF8, "text/html") };
        r.Headers.Add("Server", "cloudflare");
        if (cfMitigated is not null) r.Headers.Add("cf-mitigated", cfMitigated);
        return r;
    }

    [Fact]
    public async Task Cloudflare403IsBlockedByProtection_ByHeaderOrPage()
    {
        _handler.Respond(_ => Forbidden("", cfMitigated: "challenge"), _ => Forbidden(ChallengeHtml), _ => Forbidden(BlockHtml));
        var client = MakeClient();
        for (var i = 0; i < 3; i++)
        {
            var e = await Assert.ThrowsAsync<AO3Exception>(() => client.FetchWorkMetadataAsync(1));
            Assert.Equal(AO3ErrorKind.BlockedByProtection, e.Kind);
            Assert.Equal("AO3's protection blocked the request. Wait a few minutes, then try again.", e.Message);
        }
        Assert.Equal(3, _handler.Requests.Count);
        Assert.Empty(_sleeps);
    }

    [Fact]
    public async Task Cloudflare403OnTheLoginUrlIsBlockedByProtection()
    {
        // Cloudflare can challenge the login page itself: signing in again wouldn't help.
        _handler.Respond(_ => FakeHandler.Redirect("/users/login?restricted=true"), _ => Forbidden("", cfMitigated: "challenge"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.BlockedByProtection, e.Kind);
    }

    [Fact]
    public async Task Login403IsUnauthorized()
    {
        _handler.Respond(_ => Forbidden(LoginPageHtml));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task AO3sOwn403IsForbidden_EvenWithCloudflaresInjectedScript()
    {
        _handler.Respond(_ => Forbidden(AO3ForbiddenHtml));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.Forbidden, e.Kind);
        Assert.Equal("AO3 refused this request. Try again later, or open the page on the AO3 website.", e.Message);
    }

    [Fact]
    public async Task NonUtf8BodyIsAParseFailure()
    {
        _handler.Respond(_ => new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent([0xC3, 0x28, 0xFF]) });
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
        Assert.Equal("Work response not UTF-8", e.Reason);
    }

    // MARK: - Retries

    [Fact]
    public async Task TransientGetFailuresRetryWithBackoff()
    {
        _handler.Respond(
            _ => throw new HttpRequestException(HttpRequestError.ConnectionError, "refused"),
            _ => throw new HttpRequestException(HttpRequestError.NameResolutionError, "dns"),
            _ => FakeHandler.Html(WorkHtml));

        var meta = await MakeClient().FetchWorkMetadataAsync(1);

        Assert.Equal(3, meta.ChapterCount);
        Assert.Equal(3, _handler.Requests.Count);
        Assert.Equal([TimeSpan.FromSeconds(0.5), TimeSpan.FromSeconds(1)], _sleeps);
    }

    [Theory]
    [InlineData(502)]
    [InlineData(503)]
    [InlineData(504)]
    [InlineData(520)]
    [InlineData(525)]
    [InlineData(526)]
    public async Task ServerUnavailableGetsRetryPolitely(int status)
    {
        _handler.Respond(
            _ => new HttpResponseMessage((HttpStatusCode)status),
            _ => new HttpResponseMessage((HttpStatusCode)status),
            _ => FakeHandler.Html(WorkHtml));

        var meta = await MakeClient().FetchWorkMetadataAsync(1);

        Assert.Equal(3, meta.ChapterCount);
        Assert.Equal(3, _handler.Requests.Count);
        Assert.Equal([TimeSpan.FromSeconds(2), TimeSpan.FromSeconds(5)], _sleeps);
    }

    [Fact]
    public async Task AFailedRequestIsNotedOnceAfterItsRetries()
    {
        _handler.Respond(_ => new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));

        await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));

        Assert.Equal(3, _handler.Requests.Count);
        Assert.Equal(1, _errors.Summary.Count);
        Assert.Equal("HTTP 503", _errors.Summary.LastKind);
    }

    [Fact]
    public async Task ARetriedSuccessNotesNothing()
    {
        _handler.Respond(_ => new HttpResponseMessage(HttpStatusCode.ServiceUnavailable), _ => FakeHandler.Html(WorkHtml));

        await MakeClient().FetchWorkMetadataAsync(1);

        Assert.Equal(0, _errors.Summary.Count);
    }

    [Fact]
    public async Task ServerUnavailableSurfacesAPlainMessageAfterRetries()
    {
        _handler.Respond(_ => new HttpResponseMessage((HttpStatusCode)525));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.Http, e.Kind);
        Assert.Equal(525, e.Status);
        Assert.Equal(3, _handler.Requests.Count);
        Assert.Equal("AO3 isn't responding right now (HTTP 525). This is on AO3's side; try again in a minute.", e.Message);
    }

    [Fact]
    public async Task ServerUnavailablePostIsNeverRetried()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ => new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
        await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LoginAsync("user", "pw"));
        Assert.Equal(["GET", "POST"], _handler.Requests.Select(r => r.Method));
        Assert.Empty(_sleeps);
    }

    [Fact]
    public async Task RetriesAreCappedThenSurfaceAsNetworkError()
    {
        _handler.Respond(_ => throw new HttpRequestException(HttpRequestError.SecureConnectionError, "tls"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.Network, e.Kind);
        Assert.Equal(3, _handler.Requests.Count); // first try + 2 retries
    }

    [Fact]
    public async Task TimeoutsAndResetsAreTransient()
    {
        _handler.Respond(
            _ => throw new TaskCanceledException("timed out"),
            _ => throw new IOException("reset", new SocketException((int)SocketError.ConnectionReset)),
            _ => FakeHandler.Html(WorkHtml));
        await MakeClient().FetchWorkMetadataAsync(1);
        Assert.Equal(3, _handler.Requests.Count);
    }

    [Fact]
    public async Task PermanentFailuresAreNotRetried()
    {
        _handler.Respond(_ => throw new HttpRequestException(HttpRequestError.InvalidResponse, "garbage"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.Network, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task NeverRetriesWhileOffline()
    {
        _online = false;
        _handler.Respond(_ => throw new HttpRequestException(HttpRequestError.NameResolutionError, "no network"));
        await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Single(_handler.Requests);
        Assert.Empty(_sleeps);
    }

    [Fact]
    public async Task NetworkUnreachableCountsAsOffline()
    {
        _handler.Respond(_ => throw new HttpRequestException(HttpRequestError.ConnectionError, "down",
            new SocketException((int)SocketError.NetworkUnreachable)));
        await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task PostsAreNeverRetried()
    {
        // Replaying a POST after a timeout could double-submit (a comment that
        // landed but whose response was lost).
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => throw new HttpRequestException(HttpRequestError.ConnectionError, "refused"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(5));
        Assert.Equal(AO3ErrorKind.Network, e.Kind);
        Assert.Equal(["GET", "POST"], _handler.Requests.Select(r => r.Method));
    }

    [Fact]
    public async Task SearchRetriesOnlyOnce()
    {
        _handler.Respond(_ => throw new TaskCanceledException("timed out"));
        await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SearchAsync(new AO3SearchFilters(), 1));
        Assert.Equal(2, _handler.Requests.Count);
        Assert.Equal([TimeSpan.FromSeconds(0.5)], _sleeps);
    }

    [Fact]
    public async Task CallerCancellationPropagatesWithoutRetry()
    {
        using var cts = new CancellationTokenSource();
        _handler.Respond(_ =>
        {
            cts.Cancel();
            throw new TaskCanceledException();
        });
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => MakeClient().FetchWorkMetadataAsync(1, cts.Token));
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task RateLimitWithShortRetryAfterWaitsItOut()
    {
        _handler.Respond(_ => FakeHandler.TooManyRequests("2"), _ => FakeHandler.Html(WorkHtml));
        await MakeClient().FetchWorkMetadataAsync(1);
        Assert.Equal(2, _handler.Requests.Count);
        Assert.Equal([TimeSpan.FromSeconds(2)], _sleeps);
    }

    [Theory]
    [InlineData("30")]                              // longer than we politely wait
    [InlineData("Wed, 21 Oct 2026 07:28:00 GMT")]  // the HTTP-date form isn't honoured
    [InlineData(null)]                              // no header: fail fast, no blind backoff
    public async Task RateLimitOtherwiseFailsFast(string? retryAfter)
    {
        _handler.Respond(_ => FakeHandler.TooManyRequests(retryAfter));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(1));
        Assert.Equal(AO3ErrorKind.RateLimited, e.Kind);
        Assert.Single(_handler.Requests);
        Assert.Empty(_sleeps);
    }

    [Fact]
    public async Task EveryRequestGoesThroughTheThrottle()
    {
        _handler.Respond(_ => FakeHandler.Html(WorkHtml));
        var client = MakeClient(new Throttle(TimeSpan.FromSeconds(0.1)));
        var sw = Stopwatch.StartNew();
        await Task.WhenAll(client.FetchWorkMetadataAsync(1), client.FetchWorkMetadataAsync(2), client.FetchWorkMetadataAsync(3));
        Assert.True(sw.Elapsed >= TimeSpan.FromSeconds(0.18), $"three throttled requests took {sw.Elapsed}");
    }

    // MARK: - Cookies & login

    private const string LoginFormHtml = """
        <html><body><form id="new_user" action="/users/login" method="post">
          <input name="authenticity_token" type="hidden" value="TOKEN1"/>
          <input name="user[login]"/>
        </form></body></html>
        """;

    [Fact]
    public async Task LoginReplaysTheFormFollowsTheRedirectAndPersistsTheSession()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ =>
            {
                var r = new HttpResponseMessage(HttpStatusCode.Found);
                r.Headers.Location = new Uri("/users/reader", UriKind.Relative);
                r.Headers.Add("Set-Cookie", "_otwarchive_session=abc123; path=/; secure; HttpOnly");
                r.Headers.Add("Set-Cookie", "remember_user_token=xyz; path=/; expires=Wed, 21 Oct 2037 07:28:00 GMT; secure");
                return r;
            },
            _ => FakeHandler.Html("""<html><body><div id="greeting"><a href="/users/reader">reader</a></div></body></html>"""));

        var client = MakeClient();
        await client.LoginAsync("reader", "p@ss word");

        Assert.Equal("reader", await client.CurrentUsernameAsync());
        var post = _handler.Requests[1];
        Assert.Equal("POST", post.Method);
        Assert.Equal("https://archiveofourown.org/users/login", post.Uri.AbsoluteUri);
        Assert.Equal("application/x-www-form-urlencoded", post.Header("Content-Type"));
        Assert.Equal("https://archiveofourown.org", post.Header("Origin"));
        Assert.Equal("https://archiveofourown.org/users/login", post.Header("Referer"));
        Assert.Equal(
            "utf8=%E2%9C%93&authenticity_token=TOKEN1&user%5Blogin%5D=reader&user%5Bpassword%5D=p%40ss%20word&user%5Bremember_me%5D=1&commit=Log%20in",
            post.Body);

        // The 302 continues as a GET, without the body, carrying the new cookies.
        var follow = _handler.Requests[2];
        Assert.Equal("GET", follow.Method);
        Assert.Equal("https://archiveofourown.org/users/reader", follow.Uri.AbsoluteUri);
        Assert.Null(follow.Body);
        Assert.Contains("_otwarchive_session=abc123", follow.Header("Cookie"));
        Assert.Contains("remember_user_token=xyz", follow.Header("Cookie"));

        var saved = _vault.LoadCookies();
        Assert.Equal(["_otwarchive_session", "remember_user_token"], saved.Select(c => c.Name).Order());
        Assert.Null(saved.Single(c => c.Name == "_otwarchive_session").ExpiresDate);
        Assert.NotNull(saved.Single(c => c.Name == "remember_user_token").ExpiresDate);
    }

    [Fact]
    public async Task LoginFailureFlashSurfaces()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ => FakeHandler.Html("""<html><body><div id="flash_error">The password or username you entered doesn't match our records.</div></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LoginAsync("reader", "wrong"));
        Assert.Equal(AO3ErrorKind.LoginFailed, e.Kind);
        Assert.Contains("password", e.Reason);
    }

    [Fact]
    public async Task LoginStillOnTheFormIsRejected()
    {
        _handler.Respond(_ => FakeHandler.Html(LoginFormHtml));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LoginAsync("reader", "wrong"));
        Assert.Equal("Incorrect username or password.", e.Reason);
    }

    [Fact]
    public async Task LoginWithoutTokenIsAParseFailure()
    {
        _handler.Respond(_ => FakeHandler.Html("<html></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LoginAsync("reader", "x"));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task LoginTrustsASessionCookieWhenThePageIsUnrecognised()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ => FakeHandler.Html("<html><body>Welcome</body></html>", "user_credentials=1; path=/"));
        var client = MakeClient();
        await client.LoginAsync("typed_name", "x");
        Assert.Equal("typed_name", await client.CurrentUsernameAsync());
    }

    [Fact]
    public async Task LoginWithAnEmailReturnsTheAO3LoginName()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ => FakeHandler.Redirect("/users/real_reader"),
            _ => FakeHandler.Html("""<html><body><div id="greeting"><a href="/users/real_reader">real_reader</a></div></body></html>"""));
        var client = MakeClient();
        Assert.Equal("real_reader", await client.LoginAsync("reader@example.com", "pw"));
        Assert.Equal("real_reader", await client.CurrentUsernameAsync());
        Assert.Contains("user%5Blogin%5D=reader%40example.com", _handler.Requests[1].Body);
    }

    [Fact]
    public async Task LoginWithAnEmailAndAnUnrecognisedPageAsksAO3ForTheName()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ => FakeHandler.Html("<html><body>Welcome</body></html>", "user_credentials=1; path=/"),
            _ => FakeHandler.Html("""<html><body><div id="greeting"><a href="/users/real_reader">real_reader</a></div></body></html>"""));
        Assert.Equal("real_reader", await MakeClient().LoginAsync("reader@example.com", "x"));
        Assert.Equal("https://archiveofourown.org/", _handler.Requests[2].Uri.AbsoluteUri);
    }

    [Fact]
    public async Task LoginWithAnEmailNeverStoresTheEmail()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ => FakeHandler.Html("<html><body>Welcome</body></html>", "user_credentials=1; path=/"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LoginAsync("reader@example.com", "x"));
        Assert.Equal(AO3ErrorKind.LoginFailed, e.Kind);
    }

    [Fact]
    public async Task CurrentUsernameReadsAO3sHeaderWhenNotSignedInThisRun()
    {
        _handler.Respond(_ => FakeHandler.Html("""<html><body><div id="greeting"><a href="/users/real_reader">real_reader</a></div></body></html>"""));
        var client = MakeClient();
        Assert.Equal("real_reader", await client.CurrentUsernameAsync());
        Assert.Equal("real_reader", await client.CurrentUsernameAsync());
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task SigningInWithAnEmailStoresTheAO3LoginName()
    {
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ => FakeHandler.Redirect("/users/real_reader"),
            _ => FakeHandler.Html("""<html><body><div id="greeting"><a href="/users/real_reader">real_reader</a></div></body></html>"""));
        var auth = new AuthState(_vault);
        await auth.LoginAsync(MakeClient(), " reader@example.com ", "pw");

        Assert.Null(auth.LastError);
        Assert.Equal("real_reader", auth.Username);
        Assert.Equal("real_reader", _vault.StoredUsername());
    }

    [Fact]
    public async Task CurrentUsernameIsNullWhenAO3IsUnreachable()
    {
        _online = false;
        Assert.Null(await MakeClient().CurrentUsernameAsync());
    }

    [Fact]
    public async Task CurrentUsernameIsNullOnAGuestPage()
    {
        _handler.Respond(_ => FakeHandler.Html($"<html><body>{AO3PageFixtures.GuestHeader}</body></html>"));
        Assert.Null(await MakeClient().CurrentUsernameAsync());
    }

    // MARK: - A chapter at a time

    [Fact]
    public async Task FirstChapterIsOneLightPage()
    {
        _handler.Respond(_ => FakeHandler.Html(WorkChapterPageTests.ChapterPage(1)));
        var page = await MakeClient().FetchWorkChapterAsync(55);

        var req = Assert.Single(_handler.Requests);
        Assert.Equal("https://archiveofourown.org/works/55?view_adult=true", req.Uri.AbsoluteUri);
        Assert.Equal(1, Assert.Single(page.Payload.Chapters).Index);
        Assert.False(page.IsWholeWork);
    }

    [Fact]
    public async Task ALaterChapterFollowsTheFirstPagesMenu()
    {
        _handler.Respond(
            _ => FakeHandler.Html(WorkChapterPageTests.ChapterPage(1)),
            _ => FakeHandler.Html(WorkChapterPageTests.ChapterPage(3)));
        var page = await MakeClient().FetchWorkChapterAsync(55, chapter: 3);

        Assert.Equal(
            ["https://archiveofourown.org/works/55?view_adult=true", "https://archiveofourown.org/works/55/chapters/703?view_adult=true"],
            _handler.Requests.Select(r => r.Uri.AbsoluteUri));
        var chapter = Assert.Single(page.Payload.Chapters);
        Assert.Equal(3, chapter.Index);
        Assert.Equal(703, chapter.AoId);
    }

    [Fact]
    public async Task AChapterPastTheEndStaysOnTheFirst()
    {
        _handler.Respond(_ => FakeHandler.Html(WorkChapterPageTests.ChapterPage(1)));
        var page = await MakeClient().FetchWorkChapterAsync(55, chapter: 9);

        Assert.Single(_handler.Requests);
        Assert.Equal(1, Assert.Single(page.Payload.Chapters).Index);
    }

    [Fact]
    public async Task UnreadableChapterPageFallsBackToTheWholeWork()
    {
        _handler.Respond(
            _ => FakeHandler.Html("<html><body>Something else</body></html>"),
            _ => FakeHandler.Html(WorkChapterPageTests.ChapterPage(1)));
        var page = await MakeClient().FetchWorkChapterAsync(55);

        Assert.Equal("https://archiveofourown.org/works/55?view_full_work=true&view_adult=true", _handler.Requests[1].Uri.AbsoluteUri);
        Assert.True(page.IsWholeWork);
    }

    [Fact]
    public async Task SavedCookiesAreLoadedBeforeTheFirstRequest()
    {
        _vault.SetUsername("reader");
        _vault.SaveCookies([new SerializableCookie("_otwarchive_session", "saved", "archiveofourown.org", "/", null, true, true)]);
        _handler.Respond(_ => FakeHandler.Html(WorkHtml));
        await MakeClient().FetchWorkMetadataAsync(1);
        Assert.Equal("_otwarchive_session=saved", _handler.Requests[0].Header("Cookie"));
    }

    [Fact]
    public async Task SavedCookiesAreNotLoadedWhenSignedOut()
    {
        _vault.SaveCookies([new SerializableCookie("remember_user_token", "stale", "archiveofourown.org", "/", null, true, true)]);
        _handler.Respond(_ => FakeHandler.Html(WorkHtml));
        await MakeClient().FetchWorkMetadataAsync(1);
        Assert.Null(_handler.Requests[0].Header("Cookie"));
    }

    private const string SignedInHtml = """
        <html><head><meta name="csrf-token" content="LOGOUT_TOK"></head><body>
        <div id="greeting"><a href="/users/reader">reader</a></div></body></html>
        """;

    private void SignedInVault()
    {
        _vault.SetUsername("reader");
        _vault.SaveCookies([
            new SerializableCookie("_otwarchive_session", "saved", "archiveofourown.org", "/", null, true, true),
            new SerializableCookie("remember_user_token", "remember", "archiveofourown.org", "/", null, true, true),
        ]);
    }

    [Fact]
    public async Task LogoutEndsTheSessionOnAO3OnceThenForgetsIt()
    {
        SignedInVault();
        _handler.Respond(
            _ => FakeHandler.Html(WorkHtml),
            _ => FakeHandler.Html(SignedInHtml),
            _ => FakeHandler.Html("<html><body>Signed out</body></html>", "_otwarchive_session=guest; path=/; secure"),
            _ => FakeHandler.Html(WorkHtml));
        var client = MakeClient();
        await client.FetchWorkMetadataAsync(1);
        await client.LogoutAsync();
        await client.FetchWorkMetadataAsync(1);

        Assert.Equal(["GET /works/1", "GET /", "POST /users/logout", "GET /works/1"],
            _handler.Requests.Select(r => $"{r.Method} {r.Uri.AbsolutePath}"));
        Assert.Contains("remember_user_token=remember", _handler.Requests[1].Header("Cookie"));
        Assert.Equal("_method=delete&authenticity_token=LOGOUT_TOK", _handler.Requests[2].Body);
        Assert.Null(_handler.Requests[3].Header("Cookie"));
        Assert.Empty(_vault.LoadCookies());
        Assert.Null(await client.CurrentUsernameAsync());
    }

    [Fact]
    public async Task LogoutWhenAO3CantBeReachedStillForgetsTheSessionAndDoesNotRetry()
    {
        SignedInVault();
        _handler.Respond(
            _ => FakeHandler.Html(WorkHtml),
            _ => throw new HttpRequestException("offline", new SocketException((int)SocketError.TimedOut)),
            _ => FakeHandler.Html(WorkHtml));
        var client = MakeClient();
        await client.FetchWorkMetadataAsync(1);
        await client.LogoutAsync();
        await client.FetchWorkMetadataAsync(1);

        Assert.Equal(["GET /works/1", "GET /", "GET /works/1"],
            _handler.Requests.Select(r => $"{r.Method} {r.Uri.AbsolutePath}"));
        Assert.Null(_handler.Requests[2].Header("Cookie"));
        Assert.Empty(_vault.LoadCookies());
    }

    [Fact]
    public async Task AResponseArrivingAfterLogoutDoesNotBringItsCookieBack()
    {
        using var started = new SemaphoreSlim(0);
        using var release = new ManualResetEventSlim();
        _handler.Respond(
            _ => FakeHandler.Html(LoginFormHtml),
            _ =>
            {
                var r = FakeHandler.Html(SignedInHtml, "_otwarchive_session=signed_in; path=/; secure");
                r.Headers.Add("Set-Cookie", "remember_user_token=remember; path=/; secure");
                return r;
            },
            // The poller's request, still waiting on AO3 when the reader signs out.
            _ =>
            {
                started.Release();
                release.Wait(TimeSpan.FromSeconds(10));
                return FakeHandler.Html(WorkHtml, "_otwarchive_session=late; path=/; secure");
            },
            _ => FakeHandler.Html(SignedInHtml),
            _ => FakeHandler.Html("<html><body>Signed out</body></html>"),
            _ => FakeHandler.Html(WorkHtml));
        var client = MakeClient();
        var auth = new AuthState(_vault);
        await auth.LoginAsync(client, "reader", "pw");
        Assert.Equal("reader", auth.Username);
        Assert.Equal(["remember", "signed_in"], _vault.LoadCookies().Select(c => c.Value).Order());

        var running = Task.Run(() => client.FetchWorkMetadataAsync(1));
        Assert.True(await started.WaitAsync(TimeSpan.FromSeconds(10)));
        await auth.LogoutAsync(client);
        release.Set();
        await running;
        await client.FetchWorkMetadataAsync(1);

        Assert.Null(_handler.Requests[^1].Header("Cookie"));
        Assert.Empty(_vault.LoadCookies());
        Assert.Null(_vault.StoredUsername());
    }

    [Fact]
    public async Task ARequestSentWhileLogoutWaitsOnAO3DoesNotBringItsCookieBack()
    {
        SignedInVault();
        using var logoutPageAsked = new SemaphoreSlim(0);
        using var answerLogoutPage = new ManualResetEventSlim();
        using var pollSent = new SemaphoreSlim(0);
        using var answerPoll = new ManualResetEventSlim();
        _handler.Respond(
            _ => FakeHandler.Html(WorkHtml),
            // AO3 is slow to answer logout's page...
            _ =>
            {
                logoutPageAsked.Release();
                answerLogoutPage.Wait(TimeSpan.FromSeconds(10));
                return FakeHandler.Html("<html><body>no token</body></html>");
            },
            // ...the poller sends a request meanwhile, with the old cookies, and its
            // answer only arrives once logout is done.
            _ =>
            {
                pollSent.Release();
                answerPoll.Wait(TimeSpan.FromSeconds(10));
                return FakeHandler.Html(WorkHtml, "_otwarchive_session=late; path=/; secure");
            },
            _ => FakeHandler.Html(WorkHtml));
        var client = MakeClient();
        await client.FetchWorkMetadataAsync(1);
        var logout = Task.Run(client.LogoutAsync);
        Assert.True(await logoutPageAsked.WaitAsync(TimeSpan.FromSeconds(10)));
        var poll = Task.Run(() => client.FetchWorkMetadataAsync(1));
        Assert.True(await pollSent.WaitAsync(TimeSpan.FromSeconds(10)));
        Assert.Contains("remember_user_token=remember", _handler.Requests[2].Header("Cookie"));
        answerLogoutPage.Set();
        await logout;
        answerPoll.Set();
        await poll;
        await client.FetchWorkMetadataAsync(1);

        Assert.Null(_handler.Requests[^1].Header("Cookie"));
        Assert.Empty(_vault.LoadCookies());
    }

    [Fact]
    public async Task ASecondLogoutWaitsForTheFirstAndASignInWaitsForBoth()
    {
        SignedInVault();
        using var logoutPageAsked = new SemaphoreSlim(0);
        using var answerLogoutPage = new ManualResetEventSlim();
        _handler.Respond(
            _ =>
            {
                logoutPageAsked.Release();
                answerLogoutPage.Wait(TimeSpan.FromSeconds(10));
                return FakeHandler.Html("<html><body>no token</body></html>");
            },
            _ => FakeHandler.Html(LoginFormHtml),
            _ => FakeHandler.Html(SignedInHtml, "remember_user_token=fresh; path=/; secure"));
        var client = MakeClient();
        var auth = new AuthState(_vault);
        var first = Task.Run(() => auth.LogoutAsync(client));
        Assert.True(await logoutPageAsked.WaitAsync(TimeSpan.FromSeconds(10)));
        Assert.True(auth.IsSigningOut);
        var second = auth.LogoutAsync(client);
        var login = auth.LoginAsync(client, "reader", "pw");
        Assert.False(second.IsCompleted);
        Assert.False(login.IsCompleted);
        answerLogoutPage.Set();
        await Task.WhenAll(first, second, login);

        Assert.Equal(["GET /", "GET /users/login", "POST /users/login"],
            _handler.Requests.Select(r => $"{r.Method} {r.Uri.AbsolutePath}"));
        Assert.Equal("reader", auth.Username);
        Assert.Equal("reader", _vault.StoredUsername());
        Assert.Equal(["fresh"], _vault.LoadCookies().Select(c => c.Value));
        Assert.False(auth.IsSigningOut);
    }

    [Fact]
    public async Task CookiesAreNotSavedAfterTheAppSignedOutElsewhere()
    {
        // The background task's client keeps polling while the app signs out.
        _vault.SetUsername("reader");
        _vault.SaveCookies([new SerializableCookie("_otwarchive_session", "saved", "archiveofourown.org", "/", null, true, true)]);
        _handler.Respond(
            _ => FakeHandler.Html(WorkHtml),
            _ => FakeHandler.Html(WorkHtml, "_otwarchive_session=renewed; path=/; secure"));
        var client = MakeClient();
        await client.FetchWorkMetadataAsync(1);
        _vault.SetUsername(null);
        await client.FetchWorkMetadataAsync(1);

        Assert.Empty(_vault.LoadCookies());
    }

    // MARK: - Endpoint flows

    [Fact]
    public async Task AutocompleteAsksForJsonAndDecodesTolerantly()
    {
        _handler.Respond(_ => FakeHandler.Json("""[{"id":"Harry Potter/Draco Malfoy","name":"Harry Potter/Draco Malfoy"},{"id":"Only Id"},{"id":null,"name":null},{"id":5,"name":"Numeric Id"}]"""));
        var names = await MakeClient().AutocompleteAsync(AO3AutocompleteField.Relationship, "  harry/draco ");

        Assert.Equal(["Harry Potter/Draco Malfoy", "Only Id", "Numeric Id"], names);
        var req = Assert.Single(_handler.Requests);
        Assert.Equal("https://archiveofourown.org/autocomplete/relationship?term=harry%2Fdraco", req.Uri.AbsoluteUri);
        Assert.Equal("application/json, text/javascript, */*; q=0.01", req.Header("Accept"));
        Assert.Equal("XMLHttpRequest", req.Header("X-Requested-With"));
    }

    [Fact]
    public async Task AutocompleteUnreadableAnswerThrowsInsteadOfNoMatch()
    {
        // #196: an HTML challenge or error page served with a 200 must not read
        // as "no match", which TagSuggestionCache and TagResolver would memoize.
        _handler.Respond(_ => FakeHandler.Html("<html>not json</html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().AutocompleteAsync(AO3AutocompleteField.Tag, "x"));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
        Assert.Throws<AO3Exception>(() => AO3Client.DecodeAutocomplete("""{"error":"x"}"""u8.ToArray()));
        Assert.Empty(AO3Client.DecodeAutocomplete("[]"u8.ToArray()));
    }

    [Fact]
    public async Task AutocompleteBlankTermSendsNothing()
    {
        Assert.Empty(await MakeClient().AutocompleteAsync(AO3AutocompleteField.Tag, "   "));
        Assert.Empty(_handler.Requests);
    }

    private static string SubscriptionsPage(int page, int total, params int[] workIds) => $"""
        <html><body><dl class="subscription index group">
        {string.Join("\n", workIds.Select(id => $"<dt><a href=\"/works/{id}\">Work {id}</a></dt>"))}
        </dl><ol class="pagination actions"><li><span class="current">{page}</span></li><li><a href="?page={total}">{total}</a></li></ol></body></html>
        """;

    [Fact]
    public async Task FetchSubscriptionsWalksEveryPageAndDedupes()
    {
        _handler.Respond(
            _ => FakeHandler.Html(SubscriptionsPage(1, 3, 1, 2)),
            _ => FakeHandler.Html(SubscriptionsPage(2, 3, 2, 3)),
            _ => FakeHandler.Html(SubscriptionsPage(3, 3, 4)));
        var subs = await MakeClient().FetchSubscriptionsAsync("reader");

        Assert.Equal(["1", "2", "3", "4"], subs.Subscriptions.Select(s => s.ResourceId));
        Assert.True(subs.IsComplete);
        Assert.Equal(
            ["https://archiveofourown.org/users/reader/subscriptions",
             "https://archiveofourown.org/users/reader/subscriptions?page=2",
             "https://archiveofourown.org/users/reader/subscriptions?page=3"],
            _handler.Requests.Select(r => r.Uri.AbsoluteUri));
    }

    [Fact]
    public async Task FetchSubscriptionsFailsWholeWhenAnyPageFails()
    {
        // A partial list must never reach the poller's delete pass.
        _handler.Respond(
            _ => FakeHandler.Html(SubscriptionsPage(1, 2, 1)),
            _ => FakeHandler.Html("<html><body>Something went wrong</body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchSubscriptionsAsync("reader"));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
    }

    [Fact]
    public async Task FetchSubscriptionsStopsAtFiftyPages()
    {
        _handler.Respond(_ => FakeHandler.Html(SubscriptionsPage(1, 999, 1)));
        var subs = await MakeClient().FetchSubscriptionsAsync("reader");
        Assert.Equal(50, _handler.Requests.Count);
        // Cut short, so the poller won't prune what it didn't reach (#150).
        Assert.False(subs.IsComplete);
    }

    [Fact]
    public async Task FetchCommentsRequestsTheChapterPageAndReadsItsPagination()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="comments_placeholder">
              <ol class="pagination actions" role="navigation" title="pagination">
                <li class="previous" title="previous"><a rel="prev" href="/works/12/chapters/34?page=1&amp;show_comments=true#comments">← Previous</a></li>
                <li><a href="/works/12/chapters/34?page=1&amp;show_comments=true#comments">1</a></li>
                <li><span class="current">2</span></li>
                <li><a href="/works/12/chapters/34?page=3&amp;show_comments=true#comments">3</a></li>
                <li class="next" title="next"><a rel="next" href="/works/12/chapters/34?page=3&amp;show_comments=true#comments">Next →</a></li>
              </ol>
              <ol class="thread"><li class="comment group" id="comment_5"><blockquote class="userstuff"><p>Hi</p></blockquote></li></ol>
            </div></body></html>
            """));

        var page = await MakeClient().FetchCommentsAsync(12, 34, 2);

        Assert.Equal("https://archiveofourown.org/works/12/chapters/34?view_adult=true&show_comments=true&page=2#comments",
            Assert.Single(_handler.Requests).Uri.AbsoluteUri);
        Assert.Equal("5", Assert.Single(page.Comments).Id);
        Assert.Equal(2, page.CurrentPage);
        Assert.Equal(3, page.TotalPages);
        Assert.True(page.HasMore);
    }

    [Fact]
    public async Task PostCommentReplaysThePagesOwnForm()
    {
        _handler.Respond(
            _ => FakeHandler.Html("""
                <html><body><form action="/works/12/chapters/34/comments" method="post">
                  <input type="hidden" name="authenticity_token" value="CSRF">
                  <input type="hidden" name="comment[commentable_id]" value="34">
                  <select name="comment[pseud_id]"><option value="77" selected>me</option></select>
                  <textarea name="comment[comment_content]"></textarea>
                </form></body></html>
                """),
            _ => FakeHandler.Redirect("/works/12/chapters/34#comment_1"),
            _ => FakeHandler.Html("""<html><body><div class="flash comment_notice">Comment created!</div></body></html>"""));

        await MakeClient().PostCommentAsync(12, 34, "  Loved it!  ");

        Assert.Equal("https://archiveofourown.org/works/12/chapters/34?view_adult=true&show_comments=true#comments",
            _handler.Requests[0].Uri.AbsoluteUri);
        var post = _handler.Requests[1];
        Assert.Equal("POST", post.Method);
        Assert.Equal("https://archiveofourown.org/works/12/chapters/34/comments", post.Uri.AbsoluteUri);
        Assert.Equal("CSRF", post.Header("X-CSRF-Token"));
        Assert.Equal(_handler.Requests[0].Uri.AbsoluteUri, post.Header("Referer"));
        var form = post.Body!.Split('&').ToHashSet();
        Assert.Contains("authenticity_token=CSRF", form);
        Assert.Contains("comment%5Bcommentable_id%5D=34", form);
        Assert.Contains("comment%5Bpseud_id%5D=77", form);
        Assert.Contains("comment%5Bcomment_content%5D=Loved%20it%21", form);
        Assert.Contains("commit=Comment", form);
    }

    private const string CommentFormHtml = """
        <html><body><form action="/works/12/comments" method="post">
          <input type="hidden" name="authenticity_token" value="CSRF">
          <textarea name="comment[comment_content]"></textarea>
        </form></body></html>
        """;

    [Fact]
    public async Task ARefusedCommentIsNotPosted()
    {
        // AO3 re-renders the form with a 200 when it won't save a comment.
        _handler.Respond(
            _ => FakeHandler.Html(CommentFormHtml),
            _ => FakeHandler.Html("""<html><body><div class="flash error">Couldn't save comment!</div></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Contains("Couldn't save comment!", e.Message);
    }

    [Fact]
    public async Task ACommentThatEndsAtLoginNeedsASignIn()
    {
        _handler.Respond(
            _ => FakeHandler.Html(CommentFormHtml),
            _ => FakeHandler.Redirect("/users/login"),
            _ => FakeHandler.Html(LoginFormHtml));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task ACommentRefusedBeforeSavingIsNotPosted()
    {
        // A check before saving (here a block) redirects to the work with an error flash.
        _handler.Respond(
            _ => FakeHandler.Html(CommentFormHtml),
            _ => FakeHandler.Redirect("/works/12?show_comments=true"),
            _ => FakeHandler.Html("""<html><body><div class="flash comment_error">Sorry, you have been blocked by one or more of this work's creators.</div></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Contains("blocked", e.Message);
    }

    [Fact]
    public async Task ACommentAO3DoesNotConfirmIsNotPosted()
    {
        _handler.Respond(
            _ => FakeHandler.Html(CommentFormHtml),
            _ => FakeHandler.Redirect("/works/12"),
            _ => FakeHandler.Html("<html><body><div id=\"main\">Work text</div></body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal(CommentPostOutcome.Unconfirmed, e.Reason);
    }

    [Fact]
    public async Task AModeratedCommentCountsAsPosted()
    {
        _handler.Respond(
            _ => FakeHandler.Html(CommentFormHtml),
            _ => FakeHandler.Redirect("/comments/987"),
            _ => FakeHandler.Html("<html><body><div id=\"main\"></div></body></html>"));
        await MakeClient().PostCommentAsync(12, null, "hi");
        Assert.Equal(3, _handler.Requests.Count);
    }

    [Fact]
    public async Task TheGuestFormNeedsASignInAndPostsNothing()
    {
        // AO3 shows its guest form once the session has ended.
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><form action="/works/12/comments" method="post">
              <input type="hidden" name="authenticity_token" value="CSRF">
              <input type="text" name="comment[name]"><input type="text" name="comment[email]">
              <textarea name="comment[comment_content]"></textarea>
            </form></body></html>
            """));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task APostThatFailsAfterSendingMayHaveBeenPosted()
    {
        // #204: a 5xx (or a timeout) once the POST went out may hide a saved comment.
        _handler.Respond(
            _ => FakeHandler.Html(CommentFormHtml),
            _ => new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));
        var e = await Assert.ThrowsAsync<CommentPostUncertainException>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Http, Assert.IsType<AO3Exception>(e.InnerException).Kind);
        Assert.Equal(["GET", "POST"], _handler.Requests.Select(r => r.Method));
    }

    [Fact]
    public async Task APostThatDropsMayHaveBeenPosted()
    {
        _handler.Respond(
            _ => FakeHandler.Html(CommentFormHtml),
            _ => throw new HttpRequestException(HttpRequestError.ResponseEnded, "The response ended prematurely."));
        await Assert.ThrowsAsync<CommentPostUncertainException>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(2, _handler.Requests.Count);
    }

    [Fact]
    public async Task AFailedCommentPageIsNotUncertain()
    {
        _handler.Respond(_ => new HttpResponseMessage(HttpStatusCode.NotFound));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Http, e.Kind);
        Assert.DoesNotContain(_handler.Requests, r => r.Method == "POST");
    }

    [Fact]
    public async Task PostCommentRefusesBlankText()
    {
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, " \n "));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Empty(_handler.Requests);
    }

    [Fact]
    public async Task PostCommentWithoutAComposerWhileSignedOutNeedsASignIn()
    {
        _handler.Respond(_ => FakeHandler.Html("<html><body>Log in to comment</body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task PostCommentWithoutAComposerWhileSignedInFails()
    {
        _handler.Respond(_ => FakeHandler.Html("""<html><body><nav id="greeting"><a href="/users/me">Hi, me!</a></nav></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().PostCommentAsync(12, null, "hi"));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
        Assert.Single(_handler.Requests);
    }

    // MARK: - Subscribe

    /// <summary>A signed-in work page with AO3's subscribe form, which posts to the
    /// reader's own subscriptions (or deletes one, once subscribed).</summary>
    internal static string SubscribablePage(bool subscribed = false) => $$"""
        <html><head><meta name="csrf-token" content="T0K"/></head><body>
        <ul id="greeting"><li><a href="/users/reader">Hi, reader!</a></li></ul>
        <ul class="work navigation actions"><li class="subscribe">
        <form action="/users/reader/subscriptions{{(subscribed ? "/77" : "")}}" method="post">
        <input type="hidden" name="authenticity_token" value="FORMTOK"/>
        {{(subscribed ? """<input type="hidden" name="_method" value="delete"/>""" : "")}}
        <input type="hidden" name="subscription[subscribable_id]" value="42"/>
        <input type="hidden" name="subscription[subscribable_type]" value="Work"/>
        <input type="submit" value="{{(subscribed ? "Unsubscribe" : "Subscribe")}}"/>
        </form></li></ul></body></html>
        """;

    private const string FollowingNotice =
        """<html><body><div class="flash notice">You are now following Of Maps and Mistakes. If you'd like to stop receiving email updates, you can unsubscribe from <a href="/users/reader/subscriptions">your Subscriptions page</a>.</div></body></html>""";

    [Fact]
    public async Task SubscribePostsTheWorksFormToTheReadersSubscriptions()
    {
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => FakeHandler.Redirect("/works/42"),
            _ => FakeHandler.Html(FollowingNotice));
        await MakeClient().SubscribeToWorkAsync(42);

        Assert.Equal(["https://archiveofourown.org/works/42?view_adult=true", "https://archiveofourown.org/users/reader/subscriptions",
                      "https://archiveofourown.org/works/42"],
                     _handler.Requests.Select(r => r.Uri.AbsoluteUri));
        var post = _handler.Requests[1];
        Assert.Equal("POST", post.Method);
        Assert.Equal("T0K", post.Header("X-CSRF-Token"));
        Assert.Equal("https://archiveofourown.org/works/42?view_adult=true", post.Header("Referer"));
        var body = post.Body!.Split('&').ToHashSet();
        Assert.Contains("authenticity_token=T0K", body);
        Assert.Contains("subscription%5Bsubscribable_id%5D=42", body);
        Assert.Contains("subscription%5Bsubscribable_type%5D=Work", body);
        Assert.DoesNotContain(body, f => f.StartsWith("_method", StringComparison.Ordinal));
    }

    [Fact]
    public async Task AnUnsubscribeButtonAfterThePostConfirmsIt()
    {
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => FakeHandler.Html(SubscribablePage(subscribed: true)));
        await MakeClient().SubscribeToWorkAsync(42);
        Assert.Equal(2, _handler.Requests.Count);
    }

    [Fact]
    public async Task AlreadySubscribedDoesNotPostAgain()
    {
        // AO3 has no uniqueness check: a second POST would add a duplicate.
        _handler.Respond(_ => FakeHandler.Html(SubscribablePage(subscribed: true)));
        await MakeClient().SubscribeToWorkAsync(42);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task AWorkWithoutASubscribeButtonIsNotPosted()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><head><meta name="csrf-token" content="T0K"/></head><body>
            <ul id="greeting"><li><a href="/users/reader">Hi, reader!</a></li></ul></body></html>
            """));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task ASignedOutWorkPageIsNotPosted()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><head><meta name="csrf-token" content="T0K"/></head><body>
            <div id="login"><form action="/users/login" method="post"><input name="user[login]"/></form></div></body></html>
            """));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task ARefusedTokenIsNotSubscribed()
    {
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => new HttpResponseMessage(HttpStatusCode.UnprocessableEntity));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Http, e.Kind);
    }

    [Fact]
    public async Task AStaleTokenRedirectingToAuthErrorIsUnauthorized()
    {
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => FakeHandler.Redirect("/auth_error"),
            _ => FakeHandler.Html("<html><body><p>Your current session has expired.</p></body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task ASubscriptionAO3TurnsDownIsNotSubscribed()
    {
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => FakeHandler.Redirect("/works/42"),
            _ => FakeHandler.Html("""<html><body><div class="flash error">You can't subscribe to that.</div></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal("You can't subscribe to that.", e.Reason);
    }

    [Fact]
    public async Task ALoginRedirectBeforeThePostIsUnauthorized()
    {
        _handler.Respond(
            _ => FakeHandler.Redirect("/users/login?return_to=%2Fworks%2F42"),
            _ => FakeHandler.Html("<html><body></body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
        Assert.DoesNotContain(_handler.Requests, r => r.Method == "POST");
    }

    [Fact]
    public async Task ALoginRedirectAfterThePostIsUnauthorizedEvenWithAnErrorFlash()
    {
        // The login page carries "Sorry, you don't have permission…": that's an
        // ended session, not AO3 turning the subscription down.
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => FakeHandler.Redirect("/users/login"),
            _ => FakeHandler.Html("""<html><body><div class="flash error">Sorry, you don't have permission to access the page you were trying to reach. Please log in.</div></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task TheWorkPageStillOfferingSubscribeIsNotSubscribed()
    {
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => FakeHandler.Redirect("/works/42"),
            _ => FakeHandler.Html(SubscribablePage()));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
    }

    [Fact]
    public void AnUnsubscribeButtonWithoutMethodDeleteReadsAsSubscribed()
    {
        var form = SubscribeParser.FormOn("""
            <ul><li class="subscribe"><form action="/users/reader/subscriptions/77" method="post">
            <button type="submit">Unsubscribe</button></form></li></ul>
            """, new Uri("https://archiveofourown.org"));
        Assert.NotNull(form);
        Assert.True(form.IsSubscribed);
        Assert.Equal("https://archiveofourown.org/users/reader/subscriptions/77", form.Action.AbsoluteUri);
        Assert.False(SubscribeParser.FormOn(SubscribablePage(), new Uri("https://archiveofourown.org"))!.IsSubscribed);
    }

    [Fact]
    public async Task AnAnswerWithoutAConfirmationIsNotSubscribed()
    {
        // A maintenance page or a proxy isn't AO3 saying yes.
        _handler.Respond(
            _ => FakeHandler.Html(SubscribablePage()),
            _ => FakeHandler.Html("<html><body><p>Down for maintenance.</p></body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SubscribeToWorkAsync(42));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
    }

    // MARK: - Bookmarks

    private static AO3BookmarkForm NewBookmarkForm() =>
        BookmarkFormParser.Parse(BookmarkFormParserTests.NewForm, new Uri("https://archiveofourown.org"))!;

    [Fact]
    public async Task FetchBookmarkFormReadsTheWorkPage()
    {
        _handler.Respond(_ => FakeHandler.Html(BookmarkFormParserTests.ExistingForm));
        var form = await MakeClient().FetchBookmarkFormAsync(12345);

        // The work's own page: the whole work isn't needed for the form.
        Assert.Equal("https://archiveofourown.org/works/12345?view_adult=true",
            Assert.Single(_handler.Requests).Uri.AbsoluteUri);
        Assert.True(form.IsExisting);
        Assert.Equal("https://archiveofourown.org/bookmarks/999", form.Action.AbsoluteUri);
    }

    [Fact]
    public async Task FetchBookmarkFormSignedOutNeedsASignIn()
    {
        _handler.Respond(_ => FakeHandler.Html("<html><body><div id=\"workskin\"></div></body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchBookmarkFormAsync(12345));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task ASignedInPageWithoutTheFormIsNotAnExpiredSession()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><ul id="greeting"><li><a href="/users/reader">Hi, reader!</a></li></ul>
            <div id="main"><p>Something went wrong.</p></div></body></html>
            """));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchBookmarkFormAsync(12345));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
    }

    [Fact]
    public async Task SaveBookmarkPostsTheFormToItsAction()
    {
        _handler.Respond(
            _ => FakeHandler.Redirect("/bookmarks/1000"),
            _ => FakeHandler.Html("""<html><body><div class="flash notice">Bookmark was successfully created.</div></body></html>"""));
        var form = NewBookmarkForm();
        form.Notes = "So good";
        form.Tags = "comfort read";
        form.IsRec = true;
        await MakeClient().SaveBookmarkAsync(form);

        var post = _handler.Requests[0];
        Assert.Equal("POST", post.Method);
        Assert.Equal("https://archiveofourown.org/works/12345/bookmarks", post.Uri.AbsoluteUri);
        Assert.Equal("TOK123", post.Header("X-CSRF-Token"));
        Assert.Equal("https://archiveofourown.org", post.Header("Origin"));
        Assert.Equal("https://archiveofourown.org/works/12345/bookmarks", post.Header("Referer"));
        var fields = post.Body!.Split('&');
        Assert.Contains("authenticity_token=TOK123", fields);
        Assert.Contains("bookmark%5Bpseud_id%5D=20", fields);
        Assert.Contains("bookmark%5Bbookmarker_notes%5D=So%20good", fields);
        Assert.Contains("bookmark%5Btag_string%5D=comfort%20read", fields);
        Assert.Contains("bookmark%5Bprivate%5D=0", fields);
        Assert.Contains("commit=Create", fields);
        // Each checkbox once: Rails' hidden "0" isn't sent alongside the value.
        Assert.Equal("bookmark%5Brec%5D=1", Assert.Single(fields, f => f.StartsWith("bookmark%5Brec%5D=", StringComparison.Ordinal)));
    }

    [Fact]
    public async Task ABookmarkThatEndsAtLoginNeedsASignIn()
    {
        _handler.Respond(_ => FakeHandler.Redirect("/users/login"), _ => FakeHandler.Html(LoginFormHtml));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SaveBookmarkAsync(NewBookmarkForm()));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task ABookmarkAO3RefusesThrowsItsErrors()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="error" class="error"><h4>Sorry! We couldn't save this bookmark because:</h4>
            <ul><li>Notes must be less than 5000 characters long.</li><li>Tag is too long</li></ul></div></body></html>
            """));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SaveBookmarkAsync(NewBookmarkForm()));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal("Notes must be less than 5000 characters long. Tag is too long", e.Reason);
    }

    [Fact]
    public async Task ARefusedPseudRedirectsWithAFlash()
    {
        // A refused pseud or a suspended account redirects away with an error flash.
        _handler.Respond(
            _ => FakeHandler.Redirect("/"),
            _ => FakeHandler.Html("""<html><body><div class="flash error">You can't bookmark with that pseud.</div></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SaveBookmarkAsync(NewBookmarkForm()));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal("You can't bookmark with that pseud.", e.Reason);
    }

    [Fact]
    public async Task AFlashOnTheSavedBookmarksPageIsStillASave()
    {
        // Say, a collection it couldn't join: the bookmark itself was saved.
        _handler.Respond(
            _ => FakeHandler.Redirect("/bookmarks/1000"),
            _ => FakeHandler.Html("""<html><body><div class="flash error">Couldn't add to my_collection.</div></body></html>"""));
        await MakeClient().SaveBookmarkAsync(NewBookmarkForm());
    }

    [Fact]
    public async Task AFailedUpdateOnItsOwnPageThrowsTheFormErrors()
    {
        // A failed update re-renders at /bookmarks/<id>, so form errors decide first.
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="error" class="error"><ul><li>Tag is too long</li></ul></div></body></html>
            """));
        var form = BookmarkFormParser.Parse(BookmarkFormParserTests.ExistingForm, new Uri("https://archiveofourown.org"))!;
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SaveBookmarkAsync(form));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal("Tag is too long", e.Reason);
    }

    [Fact]
    public async Task ABookmarkEndingAnywhereButItsPageWasNotSaved()
    {
        _handler.Respond(_ => FakeHandler.Redirect("/works/12345"), _ => FakeHandler.Html("<html><body></body></html>"));
        var form = BookmarkFormParser.Parse(BookmarkFormParserTests.ExistingForm, new Uri("https://archiveofourown.org"))!;
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SaveBookmarkAsync(form));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal("AO3 didn't save the bookmark.", e.Reason);
    }

    [Fact]
    public async Task ANewBookmarkStillOnTheFormWasNotSaved()
    {
        // A create that stays on the create URL was re-rendered, not saved.
        _handler.Respond(_ => FakeHandler.Html(BookmarkFormParserTests.NewForm));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SaveBookmarkAsync(NewBookmarkForm()));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal("AO3 didn't save the bookmark.", e.Reason);
    }

    [Fact]
    public async Task AnUpdatedBookmarkLandsOnItsPage()
    {
        _handler.Respond(_ => FakeHandler.Html("""<html><body><div class="flash notice">Bookmark was successfully updated.</div></body></html>"""));
        var form = BookmarkFormParser.Parse(BookmarkFormParserTests.ExistingForm, new Uri("https://archiveofourown.org"))!;
        await MakeClient().SaveBookmarkAsync(form);

        var post = Assert.Single(_handler.Requests);
        Assert.Equal("https://archiveofourown.org/bookmarks/999", post.Uri.AbsoluteUri);
        Assert.Contains("_method=put", post.Body!.Split('&'));
        Assert.Contains("commit=Update", post.Body!.Split('&'));
    }

    [Fact]
    public async Task ABookmarkPostIsNeverRetried()
    {
        _handler.Respond(_ => throw new HttpRequestException(HttpRequestError.ConnectionError, "refused"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().SaveBookmarkAsync(NewBookmarkForm()));
        Assert.Equal(AO3ErrorKind.Network, e.Kind);
        Assert.Equal(["POST"], _handler.Requests.Select(r => r.Method));
    }

    [Fact]
    public async Task ARestrictedWorkSignedOutIsNotReadAsOneChapter()
    {
        // The poller would otherwise reset its new-chapter baseline to 1.
        _handler.Respond(_ => FakeHandler.Redirect("/users/login?restricted=true"), _ => FakeHandler.Html(LoginFormHtml));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(7));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task AWorkPageWithoutAChapterCountFails()
    {
        _handler.Respond(_ => FakeHandler.Html("<html><body>Something went wrong</body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkMetadataAsync(7));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
    }

    [Fact]
    public async Task AWorkPageWithoutChaptersFails()
    {
        // Saving it would replace the stored chapters with none.
        _handler.Respond(_ => FakeHandler.Html("<html><body>Something went wrong</body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchWorkAsync(7));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
    }

    [Fact]
    public async Task AnEpubThatEndsAtLoginIsNotSaved()
    {
        _handler.Respond(_ => FakeHandler.Redirect("/users/login?restricted=true"), _ => FakeHandler.Html(LoginFormHtml));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().DownloadEpubAsync(55));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
        Assert.False(File.Exists(Path.Combine(_dir, "library", "55.epub")));
    }

    [Theory]
    [InlineData("<!DOCTYPE html><html><body>Retry later</body></html>")]
    [InlineData("\uFEFF  \n<html></html>")]
    [InlineData("")]
    public async Task AWebPageIsNotSavedAsTheBook(string body)
    {
        _handler.Respond(_ => FakeHandler.Html(body));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().DownloadEpubAsync(55));
        Assert.Equal(AO3ErrorKind.ParseFailed, e.Kind);
        Assert.False(File.Exists(Path.Combine(_dir, "library", "55.epub")));
        await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().ExportWorkAsync(55, WorkExportFormat.Pdf, "x"));
    }

    [Fact]
    public async Task AnHtmlExportIsAWebPage()
    {
        _handler.Respond(_ => FakeHandler.Html("<html><body>The story</body></html>"));
        var path = await MakeClient().ExportWorkAsync(55, WorkExportFormat.Html, "x");
        Assert.True(File.Exists(path));
    }

    [Fact]
    public async Task BookmarksSignedOutAskForASignIn()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="login"><form id="new_user" action="/users/login"></form></div>
            <ol class="bookmark index group"></ol></body></html>
            """));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchBookmarksAsync("reader", 1));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task MarkedForLaterReadsTheReadingsPage()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="main" class="readings-index dashboard region">
            <ol class="reading work index group">
              <li id="work_4242" class="reading work blurb group"><div class="header module">
                <h4 class="heading"><a href="/works/4242">Saved</a></h4></div></li>
            </ol></div></body></html>
            """));
        var result = await MakeClient().FetchMarkedForLaterAsync("reader", 2);
        Assert.Equal([4242], result.Works.Select(w => w.Id));
        Assert.Equal("https://archiveofourown.org/users/reader/readings?show=to-read&page=2", _handler.Requests[0].Uri.AbsoluteUri);
    }

    [Fact]
    public async Task ReadingHistoryReadsTheUnfilteredReadingsPage()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="main" class="readings-index dashboard region">
            <ol class="reading work index group">
              <li id="work_11" class="reading work blurb group"><div class="header module">
                <h4 class="heading"><a href="/works/11">Visited</a></h4></div></li>
            </ol></div></body></html>
            """));
        var result = await MakeClient().FetchReadingHistoryAsync("reader", 1);
        Assert.Equal([11], result.Works.Select(w => w.Id));
        Assert.Equal("https://archiveofourown.org/users/reader/readings", _handler.Requests[0].Uri.AbsoluteUri);
    }

    [Fact]
    public async Task MarkedForLaterSignedOutAsksForASignIn()
    {
        _handler.Respond(_ => FakeHandler.Html("""
            <html><body><div id="login"><form id="new_user" action="/users/login"></form></div></body></html>
            """));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchMarkedForLaterAsync("reader", 1));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task DownloadEpubWritesIntoTheLibrary()
    {
        _handler.Respond(_ => new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent([1, 2, 3]) });
        var path = await MakeClient().DownloadEpubAsync(55);

        Assert.Equal(Path.Combine(_dir, "library", "55.epub"), path);
        Assert.Equal([1, 2, 3], await File.ReadAllBytesAsync(path));
        Assert.Equal("https://archiveofourown.org/downloads/55/work.epub", _handler.Requests[0].Uri.AbsoluteUri);
    }

    [Fact]
    public async Task ExportWorkSanitizesTheFilename()
    {
        _handler.Respond(_ => new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent([9]) });
        var client = MakeClient();
        var path = await client.ExportWorkAsync(55, WorkExportFormat.Pdf, "What? A/B: \"Story\"");
        Assert.Equal(Path.Combine(_dir, "exports", "What- A-B- -Story-.pdf"), path);
        Assert.True(File.Exists(path));

        var fallback = await client.ExportWorkAsync(55, WorkExportFormat.Epub, "");
        Assert.Equal(Path.Combine(_dir, "exports", "work-55.epub"), fallback);
    }

    [Fact]
    public void SanitizeFilenameKeepsEightyCharacters()
    {
        Assert.Equal(new string('a', 80), AO3Client.SanitizeFilename(new string('a', 100)));
        Assert.Equal("x", AO3Client.SanitizeFilename("  x  "));
    }

    /// <summary>#196: a snapshot with nothing live in it throws, so
    /// <see cref="PopularStore"/> keeps its last good one instead of caching the
    /// curated seed as fresh for a day.</summary>
    [Fact]
    public async Task PopularSnapshotThrowsWhenAO3Fails()
    {
        _handler.Respond(_ => new HttpResponseMessage(HttpStatusCode.InternalServerError));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchPopularSnapshotAsync());
        Assert.Equal(AO3ErrorKind.Http, e.Kind);
        Assert.Equal(FandomCatalog.All.Count, _handler.Requests.Count);
    }

    [Theory]
    [InlineData(HttpStatusCode.TooManyRequests, AO3ErrorKind.RateLimited)]
    [InlineData(HttpStatusCode.Unauthorized, AO3ErrorKind.Unauthorized)]
    public async Task PopularSnapshotStopsAtARateLimitOrSignIn(HttpStatusCode status, AO3ErrorKind expected)
    {
        _handler.Respond(_ => new HttpResponseMessage(status));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchPopularSnapshotAsync());
        Assert.Equal(expected, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task PopularSnapshotStopsWhenRateLimitedPartWay()
    {
        _handler.Respond(req => req.RequestUri!.AbsolutePath.StartsWith("/media/", StringComparison.Ordinal)
            ? FakeHandler.Html("""<ol><li><a href="/tags/Big/works">Big</a> (900)</li></ol>""")
            : new HttpResponseMessage(HttpStatusCode.TooManyRequests));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchPopularSnapshotAsync());
        Assert.Equal(AO3ErrorKind.RateLimited, e.Kind);
        Assert.Equal(FandomCatalog.All.Count + 1, _handler.Requests.Count);
    }

    [Fact]
    public async Task PopularSnapshotThrowsWhenEveryFacetRequestFails()
    {
        _handler.Respond(req => req.RequestUri!.AbsolutePath.StartsWith("/media/", StringComparison.Ordinal)
            ? FakeHandler.Html("""<ol><li><a href="/tags/Big/works">Big</a> (900)</li></ol>""")
            : new HttpResponseMessage(HttpStatusCode.NotFound));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().FetchPopularSnapshotAsync());
        Assert.Equal(AO3ErrorKind.Http, e.Kind);
    }

    /// <summary>A list AO3 answered but left empty (markup drift) still falls
    /// back to the curated seed; only failed requests make the snapshot throw.</summary>
    [Fact]
    public async Task PopularSnapshotFallsBackPerListWhenAO3AnswersEmpty()
    {
        _handler.Respond(req => req.RequestUri!.AbsolutePath.StartsWith("/media/", StringComparison.Ordinal)
            ? FakeHandler.Html("""<ol><li><a href="/tags/Big/works">Big</a> (900)</li></ol>""")
            : FakeHandler.Html("""<label for="include_work_search_relationship_ids_1"><span>A/B (5)</span></label>"""));
        var snapshot = await MakeClient().FetchPopularSnapshotAsync();
        Assert.Equal(["Big"], snapshot.Fandoms);
        Assert.Equal(["A/B"], snapshot.Ships);
        Assert.Equal(PopularTags.Characters, snapshot.Characters);
    }

    [Fact]
    public void StopsPopularCrawlOnlyForErrorsEveryLaterRequestWouldHitToo()
    {
        Assert.True(AO3Client.StopsPopularCrawl(AO3Exception.RateLimited()));
        Assert.True(AO3Client.StopsPopularCrawl(AO3Exception.Unauthorized()));
        Assert.True(AO3Client.StopsPopularCrawl(AO3Exception.BlockedByProtection()));
        Assert.False(AO3Client.StopsPopularCrawl(AO3Exception.Http(404)));
        Assert.False(AO3Client.StopsPopularCrawl(AO3Exception.ParseFailed("x")));
        Assert.False(AO3Client.StopsPopularCrawl(new HttpRequestException("offline")));
    }

    [Fact]
    public async Task PopularSnapshotRanksLiveCounts()
    {
        _handler.Respond(req =>
        {
            var path = req.RequestUri!.AbsolutePath;
            if (path.StartsWith("/media/", StringComparison.Ordinal))
                return FakeHandler.Html("""<ol><li><a href="/tags/Small/works">Small</a> (10)</li><li><a href="/tags/Big/works">Big</a> (900)</li></ol>""");
            return FakeHandler.Html("""
                <label for="include_work_search_relationship_ids_1"><span>A/B (5)</span></label>
                <label for="include_work_search_character_ids_2"><span>Cee (7)</span></label>
                """);
        });
        var snapshot = await MakeClient().FetchPopularSnapshotAsync();
        Assert.Equal(["Big", "Small"], snapshot.Fandoms);
        Assert.Equal(["A/B"], snapshot.Ships);
        Assert.Equal(["Cee"], snapshot.Characters);
    }

    // MARK: - Kudos

    /// <summary>A signed-in work page with AO3's kudos form.</summary>
    private const string KudosPageHtml = """
        <html><head><meta name="csrf-token" content="META"/></head><body>
        <div id="greeting"><a href="/users/reader">Hi, reader!</a></div>
        <form id="new_kudo" action="/kudos" accept-charset="UTF-8" method="post">
          <input type="hidden" name="authenticity_token" value="FORM" autocomplete="off" />
          <input value="42" autocomplete="off" type="hidden" name="kudo[commentable_id]" id="kudo_commentable_id" />
          <input value="Work" autocomplete="off" type="hidden" name="kudo[commentable_type]" id="kudo_commentable_type" />
          <input type="submit" name="commit" value="Kudos ♥" id="kudo_submit" />
        </form></body></html>
        """;

    private static HttpResponseMessage KudosRefused(string message) =>
        new(HttpStatusCode.UnprocessableEntity)
        {
            Content = new StringContent($$"""{"error_message":"{{message}}"}""", Encoding.UTF8, "application/json"),
        };

    [Fact]
    public async Task LeaveKudosPostsTheWorkPagesFormToKudosJs()
    {
        _handler.Respond(
            _ => FakeHandler.Html(KudosPageHtml),
            _ => new HttpResponseMessage(HttpStatusCode.Created) { Content = new StringContent("// js", Encoding.UTF8, "text/javascript") });

        Assert.Equal(KudosOutcome.Left, await MakeClient().LeaveKudosAsync(42));

        Assert.Equal("https://archiveofourown.org/works/42?view_adult=true", _handler.Requests[0].Uri.AbsoluteUri);
        var post = _handler.Requests[1];
        Assert.Equal("POST", post.Method);
        Assert.Equal("https://archiveofourown.org/kudos.js", post.Uri.AbsoluteUri);
        // The page-wide meta token, not the form's per-form one (valid only for /kudos).
        Assert.Equal("META", post.Header("X-CSRF-Token"));
        Assert.Equal("XMLHttpRequest", post.Header("X-Requested-With"));
        Assert.Equal(_handler.Requests[0].Uri.AbsoluteUri, post.Header("Referer"));
        var form = post.Body!.Split('&').ToHashSet();
        Assert.Equal(["authenticity_token=META", "kudo%5Bcommentable_id%5D=42", "kudo%5Bcommentable_type%5D=Work"], form.Order());
    }

    [Fact]
    public async Task KudosAlreadyLeftCountAsLeft()
    {
        _handler.Respond(
            _ => FakeHandler.Html(KudosPageHtml),
            _ => KudosRefused("You have already left kudos here. :)"));
        Assert.Equal(KudosOutcome.AlreadyLeft, await MakeClient().LeaveKudosAsync(42));
    }

    [Fact]
    public async Task RefusedKudosCarryAO3sReason()
    {
        _handler.Respond(
            _ => FakeHandler.Html(KudosPageHtml),
            _ => KudosRefused("Sorry, you have been blocked by one or more of this work's creators."));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Equal("Sorry, you have been blocked by one or more of this work's creators.", e.Reason);
    }

    [Fact]
    public async Task KudosNeedASignedInPage()
    {
        // AO3 takes guest kudos, so a page without the signed-in greeting must
        // stop before the POST rather than leave one as a guest.
        _handler.Respond(_ => FakeHandler.Html(KudosPageHtml.Replace("""<div id="greeting"><a href="/users/reader">Hi, reader!</a></div>""", "")));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task KudosStopOnAO3sSignedOutHeader()
    {
        // The header's /users/login?return_to=… link once read as a signed-in name.
        _handler.Respond(_ => FakeHandler.Html(KudosParserTests.SignedOutHeader.Replace("</header>",
            """</header><form id="new_kudo" action="/kudos"><input type="hidden" name="kudo[commentable_id]" value="42"></form>""")));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task NoKudosButtonMeansNoPost()
    {
        // Your own work, or a creator who blocked you: AO3 leaves the form out.
        _handler.Respond(_ => FakeHandler.Html("""<html><body><div id="greeting"><a href="/users/reader">reader</a></div></body></html>"""));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
        Assert.Single(_handler.Requests);
    }

    [Fact]
    public async Task ARefusedTokenNeedsASignIn()
    {
        _handler.Respond(
            _ => FakeHandler.Html(KudosPageHtml),
            _ => new HttpResponseMessage(HttpStatusCode.UnprocessableEntity)
            {
                Content = new StringContent("""{"errors":{"auth_error":"Your current session has expired."}}""", Encoding.UTF8, "application/json"),
            });
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Unauthorized, e.Kind);
    }

    [Fact]
    public async Task OnlyA201CountsAsLeft()
    {
        // A 200 maintenance or proxy page isn't AO3's kudos answer.
        _handler.Respond(
            _ => FakeHandler.Html(KudosPageHtml),
            _ => FakeHandler.Html("<html><body>Down for maintenance</body></html>"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Rejected, e.Kind);
    }

    [Fact]
    public async Task AKudosPostIsNeverRetried()
    {
        _handler.Respond(
            _ => FakeHandler.Html(KudosPageHtml),
            _ => throw new HttpRequestException(HttpRequestError.ConnectionError, "refused"));
        var e = await Assert.ThrowsAsync<AO3Exception>(() => MakeClient().LeaveKudosAsync(42));
        Assert.Equal(AO3ErrorKind.Network, e.Kind);
        Assert.Equal(["GET", "POST"], _handler.Requests.Select(r => r.Method));
    }
}

/// <summary>A scripted <see cref="HttpMessageHandler"/>: each request gets the next
/// responder (the last one repeats) and is recorded.</summary>
internal sealed class FakeHandler : HttpMessageHandler
{
    private readonly List<Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>>> _responders = [];
    private readonly Lock _gate = new();
    private int _next;

    public List<RecordedRequest> Requests { get; } = [];

    public void Respond(params Func<HttpRequestMessage, HttpResponseMessage>[] responders) =>
        _responders.AddRange(responders.Select(r => (Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>>)((req, _) => Task.FromResult(r(req)))));

    /// <summary>Responders that take their time, honouring the request's cancellation.</summary>
    public void RespondAsync(params Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>>[] responders) =>
        _responders.AddRange(responders);

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        var body = request.Content is null ? null : await request.Content.ReadAsStringAsync(ct);
        Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> responder;
        lock (_gate)
        {
            Requests.Add(new RecordedRequest(Stopwatch.GetTimestamp(), request.Method.Method, request.RequestUri!, request.Version, request.VersionPolicy,
                // The raw values, as written (reading the parsed ones re-formats them).
                request.Headers.NonValidated.Select(h => (h.Key, Value: string.Join(", ", h.Value)))
                    .Concat(request.Content is null ? [] : request.Content.Headers.NonValidated.Select(h => (h.Key, Value: string.Join(", ", h.Value))))
                    .ToDictionary(h => h.Key, h => h.Value, StringComparer.OrdinalIgnoreCase),
                body));
            responder = _responders[Math.Min(_next++, _responders.Count - 1)];
        }
        return await responder(request, ct);
    }

    public static HttpResponseMessage Html(string html, string? setCookie = null)
    {
        var r = new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(html, Encoding.UTF8, "text/html") };
        if (setCookie is not null) r.Headers.Add("Set-Cookie", setCookie);
        return r;
    }

    public static HttpResponseMessage Redirect(string location)
    {
        var r = new HttpResponseMessage(HttpStatusCode.Found);
        r.Headers.Location = new Uri(location, UriKind.Relative);
        return r;
    }

    public static HttpResponseMessage Json(string json) =>
        new(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") };

    public static HttpResponseMessage TooManyRequests(string? retryAfter)
    {
        var r = new HttpResponseMessage(HttpStatusCode.TooManyRequests);
        if (retryAfter is not null) r.Headers.TryAddWithoutValidation("Retry-After", retryAfter);
        return r;
    }
}

internal sealed record RecordedRequest(long SentAt, string Method, Uri Uri, Version Version, HttpVersionPolicy VersionPolicy, IReadOnlyDictionary<string, string> Headers, string? Body)
{
    public string? Header(string name) => Headers.TryGetValue(name, out var v) ? v : null;
}
