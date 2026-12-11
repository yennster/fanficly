using System.Text;
using System.Text.Json;

namespace Fanficly.Core;

/// <summary>
/// The Cloud+ pass Fanficly Cloud signs for a signed-in reader (Swift:
/// <c>CloudPass</c>): a compact JWS (EdDSA over Ed25519) whose claims say which
/// account it is for and whether that account has Cloud+. The app checks it
/// offline against the public key it ships with
/// (<see cref="FanficlyCloud.PassPublicKey"/>), so a pass can't be forged or
/// moved to another app, and it stops unlocking when it expires
/// (<see cref="CloudPlusUnlock.PassUnlocks"/>).
/// </summary>
public sealed record CloudPass(string? Account, IReadOnlyList<string> Entitlements, DateTimeOffset ExpiresAt)
{
    public bool Unlocks(DateTimeOffset now) => CloudPlusUnlock.PassUnlocks(Entitlements, ExpiresAt, now);

    /// <summary>The pass in <paramref name="token"/>, if its signature and
    /// claims check out; null for anything else (another issuer or audience, a
    /// bad signature, no expiry).</summary>
    public static CloudPass? Verify(string? token, string publicKey = FanficlyCloud.PassPublicKey)
    {
        if (string.IsNullOrEmpty(token)) return null;
        var parts = token.Split('.');
        if (parts.Length != 3) return null;
        if (FanficlyCloud.Base64UrlDecode(parts[0]) is not { } header
            || FanficlyCloud.Base64UrlDecode(parts[1]) is not { } claims
            || FanficlyCloud.Base64UrlDecode(parts[2]) is not { } signature
            || FanficlyCloud.Base64UrlDecode(publicKey) is not { } key)
            return null;
        if (!Ed25519.Verify(key, Encoding.ASCII.GetBytes($"{parts[0]}.{parts[1]}"), signature)) return null;

        try
        {
            using var h = JsonDocument.Parse(header);
            if (h.RootElement.ValueKind != JsonValueKind.Object
                || !h.RootElement.TryGetProperty("alg", out var alg) || alg.ValueKind != JsonValueKind.String || alg.GetString() != "EdDSA")
                return null;
            using var c = JsonDocument.Parse(claims);
            var root = c.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return null;
            if (Text(root, "iss") != FanficlyCloud.PassIssuer || Text(root, "aud") != FanficlyCloud.PassAudience) return null;
            if (!root.TryGetProperty("exp", out var exp) || exp.ValueKind != JsonValueKind.Number) return null;
            var entitlements = new List<string>();
            if (root.TryGetProperty("ent", out var ent) && ent.ValueKind == JsonValueKind.Array)
                foreach (var e in ent.EnumerateArray())
                    if (e.ValueKind == JsonValueKind.String) entitlements.Add(e.GetString()!);
            var seconds = exp.GetDouble();
            if (!double.IsFinite(seconds) || seconds is < 0 or > 250_000_000_000) return null;
            return new CloudPass(Text(root, "sub"), entitlements,
                DateTimeOffset.UnixEpoch + TimeSpan.FromSeconds(seconds));
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static string? Text(JsonElement e, string name) =>
        e.TryGetProperty(name, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString() : null;
}
