import CryptoKit
import Foundation

/// Fanficly Cloud (cloud.fanficly.app), the optional account that keeps this
/// app, the reader's other devices, the web library and their AI assistant
/// alike. Nothing here runs until the reader signs in under Settings →
/// Fanficly Cloud; signed out, the app talks to no server but AO3.
///
/// Signing in is OAuth 2.1 with PKCE. The app is a public client whose id is
/// its Client ID Metadata Document on fanficly.app, and the code comes back
/// to a private-use scheme (RFC 8252) through `WebAuthenticationSession`.
/// The Windows app uses the same server with its own document
/// (`windows.json`) and a loopback callback.
enum FanficlyCloud {
    static let origin = URL(string: "https://cloud.fanficly.app")!
    /// The protected resource the app's tokens are for.
    static let apiResource = "https://cloud.fanficly.app/api/v1"
    static let clientID = "https://fanficly.app/oauth/apple.json"
    static let callbackScheme = "io.github.yennster.fanficly"
    static let redirectURI = "io.github.yennster.fanficly:/oauth/callback"
    static let scopes = "library:read library:write offline_access"

    /// The Cloud+ pass's public key (Ed25519, base64url) and claims, as
    /// `/.well-known/fanficly-pass-keys.json` publishes them.
    static let passPublicKey = "nKE0s77LtZtW0a-TnF_fZqs0ooMk4xQEuea4uBpH8GE"
    static let passIssuer = "https://cloud.fanficly.app"
    static let passAudience = "fanficly-apps"

    static let privacyURL = URL(string: "https://cloud.fanficly.app/privacy")!
    /// Setting up an AI assistant (Claude, ChatGPT) with Fanficly Cloud.
    static let connectURL = URL(string: "https://cloud.fanficly.app/connect")!

    static func api(_ path: String) -> URL {
        URL(string: "\(apiResource)/\(path)")!
    }
}

// MARK: - PKCE and the authorize link

/// One sign-in attempt: the PKCE verifier and the state that must come back.
struct CloudSignInRequest: Sendable, Equatable {
    let verifier: String
    let state: String

    init(verifier: String = CloudSignInRequest.random(), state: String = CloudSignInRequest.random(bytes: 16)) {
        self.verifier = verifier
        self.state = state
    }

    static func random(bytes: Int = 32) -> String {
        var data = Data(count: bytes)
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, bytes, $0.baseAddress!) }
        return base64URL(data)
    }

    /// S256: the verifier's SHA-256, base64url without padding.
    var challenge: String {
        Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    var authorizeURL: URL {
        var c = URLComponents(url: FanficlyCloud.origin.appending(path: "authorize"), resolvingAgainstBaseURL: false)!
        c.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: FanficlyCloud.clientID),
            URLQueryItem(name: "redirect_uri", value: FanficlyCloud.redirectURI),
            URLQueryItem(name: "scope", value: FanficlyCloud.scopes),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "resource", value: FanficlyCloud.apiResource),
        ]
        return c.url!
    }

    /// The code from the callback, if it answers this request.
    func code(from callback: URL) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let value = { (name: String) in items.first { $0.name == name }?.value }
        if let error = value("error") {
            throw CloudError.signInRefused(error == "access_denied" ? nil : value("error_description") ?? error)
        }
        guard value("state") == state, let code = value("code"), !code.isEmpty else {
            throw CloudError.signInRefused(nil)
        }
        return code
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

// MARK: - Tokens

/// What the token endpoint returns, kept in the Keychain while signed in.
struct CloudTokens: Codable, Sendable, Equatable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date

    /// Refresh a minute early, so a request never carries a token that runs out on the way.
    func isFresh(now: Date = .now) -> Bool {
        expiresAt.timeIntervalSince(now) > 60
    }
}

enum CloudError: Error, Equatable, LocalizedError {
    /// The reader cancelled, or the server said no (its reason, when it gave one).
    case signInRefused(String?)
    /// The sign-in ended (revoked, expired or the account deleted): sign in again.
    case signedOut
    /// The server couldn't be reached or answered with an error.
    case server(String)

    var errorDescription: String? {
        switch self {
        case .signInRefused(let reason):
            reason ?? String(localized: "Signing in to Fanficly Cloud didn't finish.")
        case .signedOut:
            String(localized: "You were signed out of Fanficly Cloud. Sign in again to keep syncing.")
        case .server(let message):
            message
        }
    }
}

/// The OAuth token endpoint and the API, over the app's own `URLSession`
/// (never AO3's, which carries the AO3 throttle and cookies).
struct CloudHTTP: Sendable {
    var session: URLSession = .shared

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private struct TokenResponse: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Double?
    }

    private struct ErrorResponse: Decodable {
        let error: String?
        let error_description: String?
        let message: String?
    }

    /// Exchanges an authorization code for tokens.
    func tokens(code: String, request: CloudSignInRequest) async throws -> CloudTokens {
        try await token([
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": FanficlyCloud.redirectURI,
            "client_id": FanficlyCloud.clientID,
            "code_verifier": request.verifier,
            "resource": FanficlyCloud.apiResource,
        ], keeping: nil)
    }

    /// A fresh access token from the refresh token. `.signedOut` when the
    /// server no longer honours it.
    func refreshed(_ tokens: CloudTokens) async throws -> CloudTokens {
        guard let refresh = tokens.refreshToken else { throw CloudError.signedOut }
        return try await token([
            "grant_type": "refresh_token",
            "refresh_token": refresh,
            "client_id": FanficlyCloud.clientID,
            "resource": FanficlyCloud.apiResource,
        ], keeping: refresh)
    }

    /// Ends the connection on Fanficly Cloud (RFC 7009), so a copy of the
    /// refresh token stops working. Best effort: sign-out never waits on it.
    func revoke(_ tokens: CloudTokens) async {
        var req = Self.tokenRequest([
            "token": tokens.refreshToken ?? tokens.accessToken,
            "token_type_hint": tokens.refreshToken == nil ? "access_token" : "refresh_token",
            "client_id": FanficlyCloud.clientID,
        ])
        req.timeoutInterval = 10
        _ = try? await send(req)
    }

    private static func tokenRequest(_ form: [String: String]) -> URLRequest {
        var req = URLRequest(url: FanficlyCloud.origin.appending(path: "oauth/token"))
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = form
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
            .data(using: .utf8)
        return req
    }

    private func token(_ form: [String: String], keeping refresh: String?) async throws -> CloudTokens {
        let (data, response) = try await send(Self.tokenRequest(form))
        if response.statusCode == 400 || response.statusCode == 401 {
            let error = try? Self.decoder.decode(ErrorResponse.self, from: data)
            if error?.error == "invalid_grant" || form["grant_type"] == "refresh_token" { throw CloudError.signedOut }
            throw CloudError.signInRefused(error?.error_description)
        }
        guard (200..<300).contains(response.statusCode) else { throw Self.failure(response.statusCode, data) }
        let t = try Self.decoder.decode(TokenResponse.self, from: data)
        return CloudTokens(
            accessToken: t.access_token,
            refreshToken: t.refresh_token ?? refresh,
            expiresAt: Date.now.addingTimeInterval(t.expires_in ?? 3600)
        )
    }

    /// Calls the API. A 401 is `.signedOut`, so the caller can refresh and try once more.
    func call(_ path: String, method: String = "GET", body: Data? = nil, token: String) async throws -> Data {
        var req = URLRequest(url: FanficlyCloud.api(path))
        req.httpMethod = method
        req.timeoutInterval = 60
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        let (data, response) = try await send(req)
        if response.statusCode == 401 { throw CloudError.signedOut }
        guard (200..<300).contains(response.statusCode) else { throw Self.failure(response.statusCode, data) }
        return data
    }

    private func send(_ req: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { throw CloudError.server(String(localized: "Fanficly Cloud sent an answer the app couldn't read.")) }
            return (data, http)
        } catch let error as CloudError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            // Signed out (or the app gave up) while it was out: not a connection problem.
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw CloudError.server(String(localized: "Couldn't reach Fanficly Cloud. Check your connection; the app syncs again when it's back."))
        }
    }

    static func failure(_ status: Int, _ data: Data) -> CloudError {
        let body = try? decoder.decode(ErrorResponse.self, from: data)
        if let message = body?.message ?? body?.error_description, !message.isEmpty { return .server(message) }
        return .server(String(localized: "Fanficly Cloud had a problem (\(status)). The app tries again later."))
    }
}
