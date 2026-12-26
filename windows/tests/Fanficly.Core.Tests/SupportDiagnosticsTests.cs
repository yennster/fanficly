using System.Net.Http;
using System.Net.Sockets;
using Fanficly.Core;

namespace Fanficly.Core.Tests;

/// <summary>The diagnostics a support email or GitHub discussion opens with (Swift's
/// <c>SupportDiagnosticsTests</c>): the text, the links that carry it, and the AO3
/// error kinds behind its last line.</summary>
public sealed class SupportDiagnosticsTests
{
    private static readonly DateTimeOffset Now = new(2027, 1, 15, 12, 0, 0, TimeSpan.Zero);

    private static SupportDiagnostics Sample(AO3ErrorSummary errors = default) => new()
    {
        AppVersion = "1.0.3", Build = "1.0.3.0", Device = "PC", Model = "x64", OsName = "Windows",
        OsVersion = "10.0.26100", Language = "en-US", TextSize = "100%", AO3 = AO3SessionState.SignedIn,
        CloudSignedIn = true, CloudPlus = false, LibraryBackup = true, BackupProblem = false,
        Works = 214, Downloaded = 88, Folders = 6, FollowedWorks = 31, FollowedAuthors = 9, Subscriptions = 40,
        FilterMature = true, HiddenWorks = 5, BlockedTerms = 3, ReadingMode = "Page-by-page", FontSize = 18,
        StoryImages = false, Errors = errors,
    };

    [Fact]
    public void TextListsEveryLine() => Assert.Equal("""
        — Diagnostics —
        Fanficly 1.0.3 (1.0.3.0)
        PC (x64) · Windows 10.0.26100
        Language: en-US · Text size: 100%
        AO3: Signed in
        Fanficly Cloud: On · Cloud+: No
        Library backup: On
        Library: 214 works · 88 downloaded · 6 folders
        Following: 31 works · 9 authors · 40 AO3 subscriptions
        Content: mature filter on · 5 hidden works · 3 blocked tags or authors
        Reader: Page-by-page · 18 pt · story images off
        AO3 errors since launch: none
        """.ReplaceLineEndings("\n"), Sample().Text(Now));

    [Fact]
    public void StatesReadAsWords()
    {
        var text = (Sample() with { AO3 = AO3SessionState.SessionExpired, BackupProblem = true }).Text(Now);
        Assert.Contains("AO3: Session expired", text);
        Assert.Contains("Library backup: On, last backup failed", text);
        text = (Sample() with { AO3 = AO3SessionState.SignedOut, LibraryBackup = false }).Text(Now);
        Assert.Contains("AO3: Signed out", text);
        Assert.Contains("Library backup: Off", text);
    }

    [Fact]
    public void ErrorLineGivesCountKindAndAge()
    {
        Assert.Equal("AO3 errors since launch: 3 · last: Timed out, 5 min ago",
            new AO3ErrorSummary(3, "Timed out", Now.AddMinutes(-5)).Line(Now));
        Assert.Equal("AO3 errors since launch: 1 · last: HTTP 503, just now",
            new AO3ErrorSummary(1, "HTTP 503", Now).Line(Now));
        Assert.Equal("AO3 errors since launch: 1 · last: Offline, 3 hr ago",
            new AO3ErrorSummary(1, "Offline", Now.AddHours(-3)).Line(Now));
    }

    [Fact]
    public void EmailOpensTheMailAppWithSubjectAndDiagnostics()
    {
        var url = SupportLinks.Email(Sample(), Now);
        Assert.Equal("mailto", url.Scheme);
        Assert.StartsWith("mailto:" + SupportLinks.EmailAddress + "?subject=", url.OriginalString);
        var query = Query(url);
        Assert.Equal("Fanficly feedback 1.0.3 (1.0.3.0)", query["subject"]);
        Assert.Equal("\n\n\n" + Sample().Text(Now), query["body"]);
    }

    [Fact]
    public void DiscussionIsANewQAndAWithFoldedDiagnostics()
    {
        var url = SupportLinks.Discussion(Sample(), Now);
        Assert.Equal("github.com", url.Host);
        Assert.Equal("/yennster/fanficly/discussions/new", url.AbsolutePath);
        var query = Query(url);
        Assert.Equal("q-a", query["category"]);
        Assert.Contains("<details>\n<summary>Diagnostics</summary>", query["body"]);
        Assert.Contains("```text\n" + Sample().Text(Now) + "\n```", query["body"]);
    }

    [Fact]
    public void EncodeEscapesEverythingButUnreserved() =>
        Assert.Equal("a%2Bb%26c%3Dd%20%23e%C2%B7", SupportLinks.Encode("a+b&c=d #e·"));

    [Fact]
    public void ErrorKindsNeverCarryAO3sText()
    {
        Assert.Equal("Sign-in failed", AO3ErrorLog.KindOf(AO3Exception.LoginFailed("Incorrect password for reader")));
        Assert.Equal("Unreadable page", AO3ErrorLog.KindOf(AO3Exception.ParseFailed("Some Work Title")));
        Assert.Equal("Refused", AO3ErrorLog.KindOf(AO3Exception.Rejected("secret")));
        Assert.Equal("HTTP 503", AO3ErrorLog.KindOf(AO3Exception.Http(503)));
        Assert.Equal("Timed out", AO3ErrorLog.KindOf(AO3Exception.Network("x", new TaskCanceledException("t", new TimeoutException()))));
        Assert.Equal("Host not found", AO3ErrorLog.KindOf(AO3Exception.Network("x",
            new HttpRequestException(HttpRequestError.NameResolutionError, "dns"))));
        Assert.Equal("Offline", AO3ErrorLog.KindOf(AO3Exception.Network("x", new SocketException((int)SocketError.NetworkUnreachable))));
        Assert.Equal("Network", AO3ErrorLog.KindOf(AO3Exception.Network("Some message")));
    }

    [Fact]
    public void LogCountsAndResets()
    {
        var log = new AO3ErrorLog();
        log.Record("HTTP 502", Now);
        log.Record("Timed out", Now.AddMinutes(1));
        Assert.Equal(new AO3ErrorSummary(2, "Timed out", Now.AddMinutes(1)), log.Summary);
        log.Reset();
        Assert.Equal(0, log.Summary.Count);
    }

    private static Dictionary<string, string> Query(Uri url) =>
        url.OriginalString[(url.OriginalString.IndexOf('?') + 1)..].Split('&')
            .Select(p => p.Split('=', 2))
            .ToDictionary(p => p[0], p => Uri.UnescapeDataString(p[1]));
}
