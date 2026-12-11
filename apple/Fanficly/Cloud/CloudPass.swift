import CryptoKit
import Foundation

/// The Cloud+ pass Fanficly Cloud signs for a signed-in reader: a compact JWS
/// (EdDSA over Ed25519) whose claims say which account it is for and whether
/// that account has Cloud+. The app checks it offline against the public key
/// it ships with (`FanficlyCloud.passPublicKey`), so a pass can't be forged or
/// moved to another app, and it stops unlocking when it expires. The Windows
/// app checks the same pass the same way (`CloudPlusUnlock.PassUnlocks`).
struct CloudPass: Equatable, Sendable {
    /// The Fanficly Cloud account (`sub`), also the purchase's `appAccountToken`.
    let account: UUID?
    let entitlements: [String]
    let expiresAt: Date

    /// Whether this pass unlocks Cloud+ at `now`.
    func unlocks(now: Date = .now) -> Bool {
        entitlements.contains(CloudPlus.entitlement) && expiresAt > now
    }

    /// The pass in `token`, if its signature and claims check out; nil for
    /// anything else (another issuer or audience, a bad signature, no expiry).
    static func verify(_ token: String, publicKey: String = FanficlyCloud.passPublicKey) -> CloudPass? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let headerData = base64URLDecode(parts[0]),
              let claimsData = base64URLDecode(parts[1]),
              let signature = base64URLDecode(parts[2]),
              let keyData = base64URLDecode(Substring(publicKey)),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData)
        else { return nil }
        let signed = Data("\(parts[0]).\(parts[1])".utf8)
        guard key.isValidSignature(signature, for: signed) else { return nil }

        struct Header: Decodable { let alg: String }
        struct Claims: Decodable {
            let iss: String?
            let aud: String?
            let sub: String?
            let ent: [String]?
            let exp: Double?
        }
        guard let header = try? JSONDecoder().decode(Header.self, from: headerData), header.alg == "EdDSA",
              let claims = try? JSONDecoder().decode(Claims.self, from: claimsData),
              claims.iss == FanficlyCloud.passIssuer,
              claims.aud == FanficlyCloud.passAudience,
              let exp = claims.exp
        else { return nil }
        return CloudPass(
            account: claims.sub.flatMap(UUID.init(uuidString:)),
            entitlements: claims.ent ?? [],
            expiresAt: Date(timeIntervalSince1970: exp)
        )
    }

    static func base64URLDecode(_ text: Substring) -> Data? {
        var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }
}
