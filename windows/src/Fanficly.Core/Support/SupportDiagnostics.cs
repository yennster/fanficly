using System.Net.Http;
using System.Net.Sockets;
using System.Text;

namespace Fanficly.Core;

public enum AO3SessionState { SignedIn, SessionExpired, SignedOut }

/// <summary>The app's state, put at the end of a support email or GitHub discussion
/// so a report says which app, device and setup it came from (Swift's
/// <c>SupportDiagnostics</c>, the same text line for line). GitHub Discussions are
/// public, so it holds no username, email, work, tag, link or error text: only
/// versions, on/off states, counts and kinds of error and crash.</summary>
public sealed record SupportDiagnostics
{
    public const string Header = "— Diagnostics —";

    public required string AppVersion { get; init; }
    public required string Build { get; init; }
    public required string Device { get; init; }
    public required string Model { get; init; }
    public required string OsName { get; init; }
    public required string OsVersion { get; init; }
    public required string Language { get; init; }
    public required string TextSize { get; init; }
    public required AO3SessionState AO3 { get; init; }
    public required bool CloudSignedIn { get; init; }
    public required bool CloudPlus { get; init; }
    public required bool LibraryBackup { get; init; }
    public required bool BackupProblem { get; init; }
    public required int Works { get; init; }
    public required int Downloaded { get; init; }
    public required int Folders { get; init; }
    public required int FollowedWorks { get; init; }
    public required int FollowedAuthors { get; init; }
    public required int Subscriptions { get; init; }
    public required bool FilterMature { get; init; }
    public required int HiddenWorks { get; init; }
    public required int BlockedTerms { get; init; }
    public required string ReadingMode { get; init; }
    public required int FontSize { get; init; }
    public required bool StoryImages { get; init; }
    public required AO3ErrorSummary Errors { get; init; }
    public required CrashHistory Crashes { get; init; }

    /// <summary>The text. <paramref name="forPublic"/> is the GitHub Discussions
    /// version: no Cloud+ or mature filter line, and counts as ranges, so a public post
    /// can't be matched to an AO3 account or a subscription.</summary>
    public string Text(DateTimeOffset now, bool forPublic = false)
    {
        string N(int value) => forPublic ? Range(value) : value.ToString(System.Globalization.CultureInfo.InvariantCulture);
        var ao3 = AO3 switch
        {
            AO3SessionState.SignedIn => "Signed in",
            AO3SessionState.SessionExpired => "Session expired",
            _ => "Signed out",
        };
        var backup = LibraryBackup ? (BackupProblem ? "On, last backup failed" : "On") : "Off";
        return string.Join("\n",
            Header,
            $"Fanficly {AppVersion} ({Build})",
            $"{Device} ({Model}) · {OsName} {OsVersion}",
            $"Language: {Language} · Text size: {TextSize}",
            $"AO3: {ao3}",
            forPublic
                ? $"Fanficly Cloud: {(CloudSignedIn ? "On" : "Off")}"
                : $"Fanficly Cloud: {(CloudSignedIn ? "On" : "Off")} · Cloud+: {(CloudPlus ? "Yes" : "No")}",
            $"Library backup: {backup}",
            $"Library: {N(Works)} works · {N(Downloaded)} downloaded · {N(Folders)} folders",
            $"Following: {N(FollowedWorks)} works · {N(FollowedAuthors)} authors · {N(Subscriptions)} AO3 subscriptions",
            forPublic
                ? $"Content: {N(HiddenWorks)} hidden works · {N(BlockedTerms)} blocked tags or authors"
                : $"Content: mature filter {(FilterMature ? "on" : "off")} · {HiddenWorks} hidden works · {BlockedTerms} blocked tags or authors",
            $"Reader: {ReadingMode} · {FontSize} pt · story images {(StoryImages ? "on" : "off")}",
            Errors.Line(now),
            Crashes.Line(now));
    }

    /// <summary>A count as the range it falls in: 0, 1–9, 10–49, 50–99, 100–499, 500–999, 1000+.</summary>
    public static string Range(int value) => value switch
    {
        < 1 => "0",
        < 10 => "1–9",
        < 50 => "10–49",
        < 100 => "50–99",
        < 500 => "100–499",
        < 1000 => "500–999",
        _ => "1000+",
    };
}

/// <summary>The two places a reader asks for help, both opened with the diagnostics
/// already written in, so the reader sees (and can edit) every word before sending
/// it (Swift's <c>SupportLinks</c>).</summary>
public static class SupportLinks
{
    public const string EmailAddress = "jenny+fanficly@jennyplunkett.me";
    public const string DiscussionsUrl = "https://github.com/yennster/fanficly/discussions";

    /// <summary>A mailto the default mail app opens with the subject and the
    /// diagnostics filled in, under room for the reader's own words.</summary>
    public static Uri Email(SupportDiagnostics diagnostics, DateTimeOffset now)
    {
        var subject = $"Fanficly feedback {diagnostics.AppVersion} ({diagnostics.Build})";
        var body = "\n\n\n" + diagnostics.Text(now);
        return new Uri($"mailto:{EmailAddress}?subject={Encode(subject)}&body={Encode(body)}");
    }

    /// <summary>A new Q&amp;A discussion with the public diagnostics folded under a summary.</summary>
    public static Uri Discussion(SupportDiagnostics diagnostics, DateTimeOffset now)
    {
        var body = "\n\n<details>\n<summary>Diagnostics</summary>\n\n```text\n"
            + diagnostics.Text(now, forPublic: true) + "\n```\n\n</details>\n";
        return new Uri($"{DiscussionsUrl}/new?category=q-a&body={Encode(body)}");
    }

    /// <summary>Everything but RFC 3986's unreserved characters, so <c>+</c>, <c>&amp;</c>,
    /// <c>=</c> and <c>#</c> in the text reach the mail app or GitHub as themselves.</summary>
    public static string Encode(string text)
    {
        var sb = new StringBuilder();
        foreach (var b in Encoding.UTF8.GetBytes(text))
        {
            var c = (char)b;
            if (c is >= 'A' and <= 'Z' or >= 'a' and <= 'z' or >= '0' and <= '9' or '-' or '.' or '_' or '~') sb.Append(c);
            else sb.Append('%').Append(b.ToString("X2"));
        }
        return sb.ToString();
    }
}

public readonly record struct AO3ErrorSummary(int Count, string? LastKind = null, DateTimeOffset? LastAt = null)
{
    public string Line(DateTimeOffset now)
    {
        if (Count <= 0 || LastKind is null || LastAt is not { } at) return "AO3 errors since launch: none";
        var minutes = Math.Max(0, (int)((now - at).TotalSeconds / 60));
        var ago = minutes == 0 ? "just now" : minutes < 120 ? $"{minutes} min ago" : $"{minutes / 60} hr ago";
        return $"AO3 errors since launch: {Count} · last: {LastKind}, {ago}";
    }
}

/// <summary>The kinds of AO3 request error since launch, for the diagnostics (Swift's
/// <c>AO3ErrorLog</c>). Memory only, never a URL, a page or a message:
/// <c>AO3Client.PerformRequestAsync</c> records each request that finally fails.</summary>
public sealed class AO3ErrorLog
{
    public static AO3ErrorLog Shared { get; } = new();

    private readonly Lock _lock = new();
    private AO3ErrorSummary _summary;

    public AO3ErrorSummary Summary { get { lock (_lock) return _summary; } }

    public void Record(string kind, DateTimeOffset? at = null)
    {
        lock (_lock) _summary = new AO3ErrorSummary(_summary.Count + 1, kind, at ?? DateTimeOffset.Now);
    }

    public void Reset() { lock (_lock) _summary = default; }

    public static string KindOf(AO3Exception error) => error.Kind switch
    {
        AO3ErrorKind.LoginFailed => "Sign-in failed",
        AO3ErrorKind.RateLimited => "Rate limited",
        AO3ErrorKind.Unauthorized => "Sign-in required",
        AO3ErrorKind.ParseFailed => "Unreadable page",
        AO3ErrorKind.Http => $"HTTP {error.Status}",
        AO3ErrorKind.Rejected => "Refused",
        AO3ErrorKind.Forbidden => "Forbidden",
        AO3ErrorKind.BlockedByProtection => "Cloudflare block",
        _ => NetworkKind(error.InnerException),
    };

    /// <summary>Swift's <c>URLError</c> kinds, from the exception the request failed with.</summary>
    internal static string NetworkKind(Exception? e)
    {
        for (var x = e; x is not null; x = x.InnerException)
        {
            switch (x)
            {
                case TimeoutException or TaskCanceledException: return "Timed out";
                case HttpRequestException { HttpRequestError: HttpRequestError.NameResolutionError }: return "Host not found";
                case HttpRequestException { HttpRequestError: HttpRequestError.SecureConnectionError }: return "TLS failed";
                case HttpRequestException { HttpRequestError: HttpRequestError.ConnectionError }: return "Can't connect";
                case SocketException { SocketErrorCode: SocketError.NetworkUnreachable or SocketError.NetworkDown }: return "Offline";
            }
        }
        return "Network";
    }
}
