using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;

namespace Fanficly.Core;

/// <summary>
/// Fanficly Cloud (cloud.fanficly.app), the optional account that keeps this
/// app, the reader's other devices, the web library and their AI assistant
/// alike (Swift: <c>FanficlyCloud</c>). Nothing here runs until the reader
/// signs in under Settings → Fanficly Cloud; signed out, the app talks to no
/// server but AO3.
///
/// Signing in is OAuth 2.1 with PKCE. The app is a public client whose id is
/// its Client ID Metadata Document on fanficly.app (<c>windows.json</c>), and
/// the code comes back to a loopback address on this PC (RFC 8252 §7.3; the
/// server accepts any port there) that <see cref="CloudLoopback"/> listens on
/// while the reader signs in in their browser.
/// </summary>
public static class FanficlyCloud
{
    public const string Origin = "https://cloud.fanficly.app";
    /// <summary>The protected resource the app's tokens are for.</summary>
    public const string ApiResource = "https://cloud.fanficly.app/api/v1";
    public const string ClientId = "https://fanficly.app/oauth/windows.json";
    public const string Scopes = "library:read library:write offline_access";
    /// <summary>The callback path on the loopback address.</summary>
    public const string CallbackPath = "/oauth/callback";

    /// <summary>The Cloud+ pass's public key (Ed25519, base64url) and claims, as
    /// <c>/.well-known/fanficly-pass-keys.json</c> publishes them.</summary>
    public const string PassPublicKey = "nKE0s77LtZtW0a-TnF_fZqs0ooMk4xQEuea4uBpH8GE";
    public const string PassIssuer = "https://cloud.fanficly.app";
    public const string PassAudience = "fanficly-apps";

    public const string PrivacyUrl = "https://cloud.fanficly.app/privacy";
    /// <summary>Setting up an AI assistant (Claude, ChatGPT) with Fanficly Cloud.</summary>
    public const string ConnectUrl = "https://cloud.fanficly.app/connect";

    public static string Api(string path) => $"{ApiResource}/{path}";

    public static string Base64Url(ReadOnlySpan<byte> data) =>
        Convert.ToBase64String(data).Replace('+', '-').Replace('/', '_').TrimEnd('=');

    public static byte[]? Base64UrlDecode(string text)
    {
        var s = text.Replace('-', '+').Replace('_', '/');
        s += (s.Length % 4) switch { 2 => "==", 3 => "=", _ => "" };
        try { return Convert.FromBase64String(s); }
        catch (FormatException) { return null; }
    }
}

/// <summary>One sign-in attempt: the PKCE verifier, the state that must come
/// back and the loopback address the code comes back to (Swift:
/// <c>CloudSignInRequest</c>).</summary>
public sealed class CloudSignInRequest
{
    public CloudSignInRequest(string redirectUri, string? verifier = null, string? state = null)
    {
        RedirectUri = redirectUri;
        Verifier = verifier ?? Random(32);
        State = state ?? Random(16);
    }

    public string RedirectUri { get; }
    public string Verifier { get; }
    public string State { get; }

    public static string Random(int bytes) => FanficlyCloud.Base64Url(RandomNumberGenerator.GetBytes(bytes));

    /// <summary>S256: the verifier's SHA-256, base64url without padding.</summary>
    public string Challenge => FanficlyCloud.Base64Url(SHA256.HashData(Encoding.ASCII.GetBytes(Verifier)));

    public Uri AuthorizeUrl
    {
        get
        {
            var query = string.Join("&", new (string, string)[]
            {
                ("response_type", "code"),
                ("client_id", FanficlyCloud.ClientId),
                ("redirect_uri", RedirectUri),
                ("scope", FanficlyCloud.Scopes),
                ("state", State),
                ("code_challenge", Challenge),
                ("code_challenge_method", "S256"),
                ("resource", FanficlyCloud.ApiResource),
            }.Select(p => $"{p.Item1}={Uri.EscapeDataString(p.Item2)}"));
            return new Uri($"{FanficlyCloud.Origin}/authorize?{query}");
        }
    }

    /// <summary>The code from the callback, if it answers this request.</summary>
    public string Code(Uri callback)
    {
        var items = ParseQuery(callback.Query);
        if (items.TryGetValue("error", out var error))
            throw new CloudException(CloudErrorKind.SignInRefused,
                error == "access_denied" ? null : items.GetValueOrDefault("error_description") ?? error);
        if (items.GetValueOrDefault("state") != State || items.GetValueOrDefault("code") is not { Length: > 0 } code)
            throw new CloudException(CloudErrorKind.SignInRefused, null);
        return code;
    }

    internal static Dictionary<string, string> ParseQuery(string query)
    {
        var items = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var part in query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries))
        {
            var eq = part.IndexOf('=');
            var name = Uri.UnescapeDataString((eq < 0 ? part : part[..eq]).Replace('+', ' '));
            var value = eq < 0 ? "" : Uri.UnescapeDataString(part[(eq + 1)..].Replace('+', ' '));
            items.TryAdd(name, value);
        }
        return items;
    }
}

/// <summary>What the token endpoint returns, kept (encrypted) while signed in.</summary>
public sealed record CloudTokens(string AccessToken, string? RefreshToken, DateTimeOffset ExpiresAt)
{
    /// <summary>Refresh a minute early, so a request never carries a token that runs out on the way.</summary>
    public bool IsFresh(DateTimeOffset now) => ExpiresAt - now > TimeSpan.FromSeconds(60);
}

public enum CloudErrorKind
{
    /// <summary>The reader cancelled, or the server said no (its reason, when it gave one).</summary>
    SignInRefused,
    /// <summary>The sign-in ended (revoked, expired or the account deleted): sign in again.</summary>
    SignedOut,
    /// <summary>The server couldn't be reached or answered with an error.</summary>
    Server,
}

/// <summary>Swift's <c>CloudError</c>; <see cref="Exception.Message"/> is the sentence Settings shows.</summary>
public sealed class CloudException(CloudErrorKind kind, string? reason) : Exception(Describe(kind, reason))
{
    public CloudErrorKind Kind { get; } = kind;

    private static string Describe(CloudErrorKind kind, string? reason) => kind switch
    {
        CloudErrorKind.SignInRefused => reason ?? "Signing in to Fanficly Cloud didn't finish.",
        CloudErrorKind.SignedOut => "You were signed out of Fanficly Cloud. Sign in again to keep syncing.",
        _ => reason ?? "Fanficly Cloud had a problem. The app tries again later.",
    };

    public static CloudException Unreadable() => new(CloudErrorKind.Server, "Fanficly Cloud sent an answer the app couldn't read.");
    public static CloudException Unreachable() => new(CloudErrorKind.Server, "Couldn't reach Fanficly Cloud. Check your connection; the app syncs again when it's back.");
}

/// <summary>
/// The loopback half of signing in (RFC 8252 §7.3): listens on
/// <c>127.0.0.1</c> at a port the system picks, for exactly one request to
/// <see cref="FanficlyCloud.CallbackPath"/>, answers it with a short page
/// telling the reader to go back to the app, and hands back the callback URL.
/// A plain socket rather than <c>HttpListener</c>, which needs a URL
/// reservation (administrator rights) on Windows. Only the browser on this PC
/// can reach it, and the PKCE verifier never leaves the app, so a code caught
/// by anything else is useless.
/// </summary>
public sealed class CloudLoopback : IDisposable
{
    private readonly TcpListener _listener = new(IPAddress.Loopback, 0);

    public CloudLoopback() => _listener.Start();

    public int Port => ((IPEndPoint)_listener.LocalEndpoint).Port;

    public string RedirectUri => $"http://127.0.0.1:{Port}{FanficlyCloud.CallbackPath}";

    /// <summary>The page the browser shows once the app has the code.</summary>
    internal const string DonePage =
        "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>Fanficly</title>" +
        "<style>body{font-family:system-ui,sans-serif;max-width:32rem;margin:4rem auto;padding:0 1rem;line-height:1.5}</style>" +
        "</head><body><h1>You're signed in</h1><p>Go back to Fanficly; you can close this tab.</p></body></html>";

    /// <summary>The page the browser shows when the sign-in didn't finish.</summary>
    internal const string FailedPage =
        "<!doctype html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>Fanficly</title>" +
        "<style>body{font-family:system-ui,sans-serif;max-width:32rem;margin:4rem auto;padding:0 1rem;line-height:1.5}</style>" +
        "</head><body><h1>You're not signed in</h1><p>Go back to Fanficly to try again; you can close this tab.</p></body></html>";

    /// <summary>Waits for the browser's callback and returns its full URL.
    /// Other requests (a favicon, say), and a callback for another sign-in
    /// (one whose <c>state</c> isn't <paramref name="state"/>), get an error
    /// page and the wait goes on.</summary>
    public async Task<Uri> WaitForCallbackAsync(string? state, CancellationToken ct)
    {
        while (true)
        {
            using var client = await _listener.AcceptTcpClientAsync(ct).ConfigureAwait(false);
            await using var stream = client.GetStream();
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(10));
            string? target;
            try { target = await ReadRequestTargetAsync(stream, timeout.Token).ConfigureAwait(false); }
            catch (Exception e) when (e is IOException or OperationCanceledException && !ct.IsCancellationRequested) { continue; }
            if (target is not null && target.StartsWith(FanficlyCloud.CallbackPath, StringComparison.Ordinal)
                && (target.Length == FanficlyCloud.CallbackPath.Length || target[FanficlyCloud.CallbackPath.Length] == '?'))
            {
                var query = CloudSignInRequest.ParseQuery(target[FanficlyCloud.CallbackPath.Length..]);
                if (state is not null && query.GetValueOrDefault("state") != state)
                {
                    await RespondAsync(stream, "400 Bad Request", FailedPage, ct).ConfigureAwait(false);
                    continue;
                }
                var signedIn = !query.ContainsKey("error") && query.GetValueOrDefault("code") is { Length: > 0 };
                await RespondAsync(stream, signedIn ? "200 OK" : "400 Bad Request", signedIn ? DonePage : FailedPage, ct).ConfigureAwait(false);
                return new Uri($"http://127.0.0.1:{Port}{target}");
            }
            await RespondAsync(stream, "404 Not Found", "", ct).ConfigureAwait(false);
        }
    }

    /// <summary>The request line's target, from a <c>GET</c>; null for anything else.</summary>
    private static async Task<string?> ReadRequestTargetAsync(Stream stream, CancellationToken ct)
    {
        var buffer = new byte[8192];
        var count = 0;
        while (count < buffer.Length)
        {
            var read = await stream.ReadAsync(buffer.AsMemory(count), ct).ConfigureAwait(false);
            if (read == 0) break;
            count += read;
            if (buffer.AsSpan(0, count).IndexOf("\r\n\r\n"u8) >= 0) break;
        }
        var head = Encoding.ASCII.GetString(buffer, 0, count);
        var line = head.Split("\r\n")[0].Split(' ');
        return line.Length >= 2 && line[0] == "GET" ? line[1] : null;
    }

    private static async Task RespondAsync(Stream stream, string status, string body, CancellationToken ct)
    {
        var bytes = Encoding.UTF8.GetBytes(body);
        var head = $"HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {bytes.Length}\r\n" +
                   "Cache-Control: no-store\r\nConnection: close\r\n\r\n";
        try
        {
            await stream.WriteAsync(Encoding.ASCII.GetBytes(head), ct).ConfigureAwait(false);
            await stream.WriteAsync(bytes, ct).ConfigureAwait(false);
        }
        catch (IOException) { }
    }

    public Task<Uri> WaitForCallbackAsync(CancellationToken ct) => WaitForCallbackAsync(null, ct);

    public void Dispose() => _listener.Stop();
}
