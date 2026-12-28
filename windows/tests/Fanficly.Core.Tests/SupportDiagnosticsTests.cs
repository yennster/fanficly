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
        StoryImages = false, Errors = errors, Crashes = CrashHistory.Empty,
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
        Crashes in the last 30 days: none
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
    public void PublicTextDropsCloudPlusAndTheMatureFilterAndRoundsCounts()
    {
        Assert.Equal("""
            — Diagnostics —
            Fanficly 1.0.3 (1.0.3.0)
            PC (x64) · Windows 10.0.26100
            Language: en-US · Text size: 100%
            AO3: Signed in
            Fanficly Cloud: On
            Library backup: On
            Library: 100–499 works · 50–99 downloaded · 1–9 folders
            Following: 10–49 works · 1–9 authors · 10–49 AO3 subscriptions
            Content: 1–9 hidden works · 1–9 blocked tags or authors
            Reader: Page-by-page · 18 pt · story images off
            AO3 errors since launch: none
            Crashes in the last 30 days: none
            """.ReplaceLineEndings("\n"), Sample().Text(Now, forPublic: true));
        Assert.Equal(["0", "1–9", "1–9", "10–49", "10–49", "50–99", "50–99", "100–499", "100–499", "500–999", "500–999", "1000+", "1000+"],
            new[] { 0, 1, 9, 10, 49, 50, 99, 100, 499, 500, 999, 1000, 50_000 }.Select(SupportDiagnostics.Range));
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
        Assert.Contains("```text\n" + Sample().Text(Now, forPublic: true) + "\n```", query["body"]);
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

    [Fact]
    public void CrashLineCountsTheLast30Days()
    {
        var history = CrashHistory.Empty.Adding([
            new(Now.AddDays(-40), "build 1.0.2.0", "InvalidOperationException"),
            new(Now.AddDays(-10), "build 1.0.3.0", "NullReferenceException"),
            new(Now.AddDays(-3), "build 1.0.3.0", "COMException"),
        ]);
        Assert.Equal("Crashes in the last 30 days: 2 · last: COMException, build 1.0.3.0, 3 days ago", history.Line(Now));
        Assert.Contains("Crashes in the last 30 days: 2", (Sample() with { Crashes = history }).Text(Now));
        Assert.Equal("Crashes in the last 30 days: none", CrashHistory.Empty.Adding([new(Now.AddDays(-31), "b", "k")]).Line(Now));
    }

    [Fact]
    public void CrashAgesReadAsWords()
    {
        Assert.Equal("just now", CrashHistory.Ago(Now, Now));
        Assert.Equal("90 min ago", CrashHistory.Ago(Now.AddMinutes(-90), Now));
        Assert.Equal("30 hr ago", CrashHistory.Ago(Now.AddHours(-30), Now));
        Assert.Equal("2 days ago", CrashHistory.Ago(Now.AddHours(-49), Now));
    }

    [Fact]
    public void CrashHistoryKeepsTheNewestTenOnce()
    {
        var entries = Enumerable.Range(0, 12).Select(i => new CrashHistory.Entry(Now.AddHours(-i), "build 1", "Crash")).ToList();
        var history = CrashHistory.Empty.Adding(entries).Adding([entries[0]]);
        Assert.Equal(CrashHistory.Keep, history.Entries.Count);
        Assert.Equal(Now, history.Entries[^1].At);
        Assert.Equal(Now.AddHours(-9), history.Entries[0].At);
    }

    [Fact]
    public void CrashHistoryRoundTripsThroughItsFile()
    {
        var path = Path.Combine(Path.GetTempPath(), $"fanficly-crashes-{Guid.NewGuid():N}.txt");
        try
        {
            Assert.Equal(CrashHistory.Empty, CrashHistory.Load(path));
            CrashHistory.Record(path, new(Now.AddDays(-1), "build 1.0.3.0", "NullReferenceException"));
            CrashHistory.Record(path, new(Now, "build 1.0.3.0", "Access\tViolation\nForged"));
            var loaded = CrashHistory.Load(path);
            Assert.Equal(2, loaded.Entries.Count);
            Assert.Equal(Now, loaded.Entries[1].At);
            Assert.Equal("AccessViolationForged", loaded.Entries[1].Kind);
            File.AppendAllText(path, "not a crash\n\t\t\n");
            Assert.Equal(loaded, CrashHistory.Load(path));
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void CrashKindIsTheExceptionTypeOnly()
    {
        Assert.Equal("NullReferenceException", CrashHistory.KindOf(new NullReferenceException("work 12345 by someone")));
        Assert.Equal("InvalidOperationException", CrashHistory.KindOf(new AggregateException(new InvalidOperationException("x"))));
        Assert.Equal("AggregateException", CrashHistory.KindOf(new AggregateException(new Exception(), new Exception())));
        Assert.Equal("Crash", CrashHistory.KindOf("not an exception"));
        Assert.Equal("Crash", CrashHistory.KindOf(null));
    }
}
