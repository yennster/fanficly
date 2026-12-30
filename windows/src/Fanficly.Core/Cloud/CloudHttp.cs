using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;

namespace Fanficly.Core;

/// <summary>What the sync needs from Fanficly Cloud, so tests can stand in for it.</summary>
public interface ICloudService
{
    Task<CloudTokens> TokensAsync(string code, CloudSignInRequest request, CancellationToken ct);
    /// <summary>A fresh access token from the refresh token; <see cref="CloudErrorKind.SignedOut"/>
    /// when the server no longer honours it.</summary>
    Task<CloudTokens> RefreshedAsync(CloudTokens tokens, CancellationToken ct);
    Task<CloudSyncResponse> SyncAsync(CloudSyncRequest body, string token, CancellationToken ct);
    /// <summary>Ends the connection on Fanficly Cloud (RFC 7009), so a copy of the
    /// refresh token stops working. Best effort: never throws, never retried.</summary>
    Task RevokeAsync(CloudTokens tokens);
}

/// <summary>
/// The OAuth token endpoint and the API (Swift: <c>CloudHTTP</c>), over an
/// <see cref="HttpClient"/> of its own: never the AO3 client's, which carries
/// AO3's throttle and cookies. It's the app's only connection to anything but
/// AO3, and nothing creates it until the reader signs in to Fanficly Cloud.
/// </summary>
public sealed class CloudHttp : ICloudService, IDisposable
{
    private readonly HttpClient _http;

    public CloudHttp(string appVersion, HttpMessageHandler? handler = null)
    {
        _http = handler is null ? new HttpClient() : new HttpClient(handler);
        _http.Timeout = TimeSpan.FromSeconds(60);
        _http.DefaultRequestHeaders.UserAgent.ParseAdd($"Fanficly/{appVersion} (Windows; https://github.com/yennster/fanficly)");
        _http.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
    }

    public void Dispose() => _http.Dispose();

    public Task<CloudTokens> TokensAsync(string code, CloudSignInRequest request, CancellationToken ct) => TokenAsync(new()
    {
        ["grant_type"] = "authorization_code",
        ["code"] = code,
        ["redirect_uri"] = request.RedirectUri,
        ["client_id"] = FanficlyCloud.ClientId,
        ["code_verifier"] = request.Verifier,
        ["resource"] = FanficlyCloud.ApiResource,
    }, keeping: null, ct);

    public Task<CloudTokens> RefreshedAsync(CloudTokens tokens, CancellationToken ct)
    {
        if (tokens.RefreshToken is not { } refresh) throw new CloudException(CloudErrorKind.SignedOut, null);
        return TokenAsync(new()
        {
            ["grant_type"] = "refresh_token",
            ["refresh_token"] = refresh,
            ["client_id"] = FanficlyCloud.ClientId,
            ["resource"] = FanficlyCloud.ApiResource,
        }, keeping: refresh, ct);
    }

    public async Task<CloudSyncResponse> SyncAsync(CloudSyncRequest body, string token, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, FanficlyCloud.Api("sync"))
        {
            Content = new ByteArrayContent(CloudJson.Request(body)),
        };
        request.Content.Headers.ContentType = new MediaTypeHeaderValue("application/json");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        var (status, data) = await SendAsync(request, ct).ConfigureAwait(false);
        if (status == 401) throw new CloudException(CloudErrorKind.SignedOut, null);
        if (status is < 200 or >= 300) throw Failure(status, data);
        return CloudJson.Response(data);
    }

    public async Task RevokeAsync(CloudTokens tokens)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, $"{FanficlyCloud.Origin}/oauth/token")
        {
            Content = new FormUrlEncodedContent(new Dictionary<string, string>
            {
                ["token"] = tokens.RefreshToken ?? tokens.AccessToken,
                ["token_type_hint"] = tokens.RefreshToken is null ? "access_token" : "refresh_token",
                ["client_id"] = FanficlyCloud.ClientId,
            }),
        };
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
        try
        {
            await SendAsync(request, timeout.Token).ConfigureAwait(false);
        }
        catch (Exception e) when (e is CloudException or OperationCanceledException)
        {
        }
    }

    private async Task<CloudTokens> TokenAsync(Dictionary<string, string> form, string? keeping, CancellationToken ct)
    {
        using var request = new HttpRequestMessage(HttpMethod.Post, $"{FanficlyCloud.Origin}/oauth/token")
        {
            Content = new FormUrlEncodedContent(form),
        };
        var (status, data) = await SendAsync(request, ct).ConfigureAwait(false);
        if (status is 400 or 401)
        {
            var (error, description, _) = ErrorBody(data);
            if (error == "invalid_grant" || form["grant_type"] == "refresh_token") throw new CloudException(CloudErrorKind.SignedOut, null);
            throw new CloudException(CloudErrorKind.SignInRefused, description);
        }
        if (status is < 200 or >= 300) throw Failure(status, data);
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            if (!root.TryGetProperty("access_token", out var access) || access.ValueKind != JsonValueKind.String)
                throw CloudException.Unreadable();
            var refresh = root.TryGetProperty("refresh_token", out var r) && r.ValueKind == JsonValueKind.String ? r.GetString() : null;
            var expires = root.TryGetProperty("expires_in", out var e) && e.ValueKind == JsonValueKind.Number ? e.GetDouble() : 3600;
            return new CloudTokens(access.GetString()!, refresh ?? keeping, DateTimeOffset.UtcNow.AddSeconds(expires));
        }
        catch (JsonException)
        {
            throw CloudException.Unreadable();
        }
    }

    private async Task<(int Status, byte[] Data)> SendAsync(HttpRequestMessage request, CancellationToken ct)
    {
        try
        {
            using var response = await _http.SendAsync(request, ct).ConfigureAwait(false);
            var data = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
            return ((int)response.StatusCode, data);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException)
        {
            throw CloudException.Unreachable();
        }
    }

    private static (string? Error, string? Description, string? Message) ErrorBody(byte[] data)
    {
        try
        {
            using var doc = JsonDocument.Parse(data);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return (null, null, null);
            string? Get(string name) => root.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
            return (Get("error"), Get("error_description"), Get("message"));
        }
        catch (JsonException)
        {
            return (null, null, null);
        }
    }

    internal static CloudException Failure(int status, byte[] data)
    {
        var (_, description, message) = ErrorBody(data);
        if ((message ?? description) is { Length: > 0 } text) return new CloudException(CloudErrorKind.Server, text);
        return new CloudException(CloudErrorKind.Server, $"Fanficly Cloud had a problem ({status}). The app tries again later.");
    }

    // MARK: Keeping the tokens

    /// <summary>The tokens as the token store keeps them.</summary>
    public static string Encode(CloudTokens tokens)
    {
        using var stream = new MemoryStream();
        using (var w = new Utf8JsonWriter(stream))
        {
            w.WriteStartObject();
            w.WriteString("accessToken", tokens.AccessToken);
            if (tokens.RefreshToken is { } r) w.WriteString("refreshToken", r);
            w.WriteString("expiresAt", CloudJson.Date(tokens.ExpiresAt));
            w.WriteEndObject();
        }
        return Encoding.UTF8.GetString(stream.ToArray());
    }

    public static CloudTokens? Decode(string? json)
    {
        if (string.IsNullOrEmpty(json)) return null;
        try
        {
            using var doc = JsonDocument.Parse(json);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object
                || !root.TryGetProperty("accessToken", out var a) || a.ValueKind != JsonValueKind.String
                || !root.TryGetProperty("expiresAt", out var e) || CloudJson.ParseDate(e.GetString()) is not { } expires)
                return null;
            var refresh = root.TryGetProperty("refreshToken", out var r) && r.ValueKind == JsonValueKind.String ? r.GetString() : null;
            return new CloudTokens(a.GetString()!, refresh, expires);
        }
        catch (Exception x) when (x is JsonException or InvalidOperationException)
        {
            return null;
        }
    }
}
