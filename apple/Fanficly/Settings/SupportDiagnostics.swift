import Foundation
import SwiftData
import os
#if canImport(UIKit)
import UIKit
#endif

/// The app's state, put at the end of a support email or GitHub discussion so
/// a report says which app, device and setup it came from. GitHub Discussions
/// are public, so it holds no username, email, work, tag, link or error text:
/// only versions, on/off states, counts and kinds of error and crash. Windows builds the
/// same text in `SupportDiagnostics.cs`.
struct SupportDiagnostics: Equatable, Sendable {
    enum AO3Session: Equatable, Sendable {
        case signedIn, sessionExpired, signedOut
    }

    var appVersion: String
    var build: String
    var device: String
    var model: String
    var osName: String
    var osVersion: String
    var language: String
    var textSize: String
    var ao3: AO3Session
    var cloudSignedIn: Bool
    var cloudPlus: Bool
    var libraryBackup: Bool
    var backupProblem: Bool
    var works: Int
    var downloaded: Int
    var folders: Int
    var followedWorks: Int
    var followedAuthors: Int
    var subscriptions: Int
    var filterMature: Bool
    var hiddenWorks: Int
    var blockedTerms: Int
    var readingMode: String
    var fontSize: Int
    var storyImages: Bool
    var errors: AO3ErrorLog.Summary
    var crashes: CrashHistory

    static let header = "— Diagnostics —"

    /// The text. `forPublic` is the GitHub Discussions version: no Cloud+
    /// or mature filter line, and counts as ranges, so a public post can't be
    /// matched to an AO3 account or a subscription.
    func text(now: Date = Date(), forPublic: Bool = false) -> String {
        func n(_ value: Int) -> String { forPublic ? Self.range(value) : "\(value)" }
        let ao3Line: String = switch ao3 {
        case .signedIn: "Signed in"
        case .sessionExpired: "Session expired"
        case .signedOut: "Signed out"
        }
        let backup = libraryBackup ? (backupProblem ? "On, last backup failed" : "On") : "Off"
        return [
            Self.header,
            "Fanficly \(appVersion) (\(build))",
            "\(device) (\(model)) · \(osName) \(osVersion)",
            "Language: \(language) · Text size: \(textSize)",
            "AO3: \(ao3Line)",
            forPublic
                ? "Fanficly Cloud: \(cloudSignedIn ? "On" : "Off")"
                : "Fanficly Cloud: \(cloudSignedIn ? "On" : "Off") · Cloud+: \(cloudPlus ? "Yes" : "No")",
            "Library backup: \(backup)",
            "Library: \(n(works)) works · \(n(downloaded)) downloaded · \(n(folders)) folders",
            "Following: \(n(followedWorks)) works · \(n(followedAuthors)) authors · \(n(subscriptions)) AO3 subscriptions",
            forPublic
                ? "Content: \(n(hiddenWorks)) hidden works · \(n(blockedTerms)) blocked tags or authors"
                : "Content: mature filter \(filterMature ? "on" : "off") · \(hiddenWorks) hidden works · \(blockedTerms) blocked tags or authors",
            "Reader: \(readingMode) · \(fontSize) pt · story images \(storyImages ? "on" : "off")",
            errors.line(now: now),
            crashes.line(now: now),
        ].joined(separator: "\n")
    }

    /// A count as the range it falls in: 0, 1–9, 10–49, 50–99, 100–499, 500–999, 1000+.
    static func range(_ value: Int) -> String {
        switch value {
        case ..<1: "0"
        case 1..<10: "1–9"
        case 10..<50: "10–49"
        case 50..<100: "50–99"
        case 100..<500: "100–499"
        case 500..<1000: "500–999"
        default: "1000+"
        }
    }
}

/// The two places a reader asks for help, both opened with the diagnostics
/// already written in, so the reader sees (and can edit) every word before
/// sending it.
enum SupportLinks {
    static let emailAddress = "jenny+fanficly@jennyplunkett.me"
    static let discussionsURL = URL(string: "https://github.com/yennster/fanficly/discussions")!

    /// A mailto the default mail app opens with the subject and the
    /// diagnostics filled in, under room for the reader's own words.
    static func email(_ diagnostics: SupportDiagnostics, now: Date = Date()) -> URL {
        let subject = "Fanficly feedback \(diagnostics.appVersion) (\(diagnostics.build))"
        let body = "\n\n\n" + diagnostics.text(now: now)
        return URL(string: "mailto:\(emailAddress)?subject=\(encode(subject))&body=\(encode(body))")!
    }

    /// A new Q&A discussion with the public diagnostics folded under a summary.
    static func discussion(_ diagnostics: SupportDiagnostics, now: Date = Date()) -> URL {
        let body = "\n\n<details>\n<summary>Diagnostics</summary>\n\n```text\n"
            + diagnostics.text(now: now, forPublic: true) + "\n```\n\n</details>\n"
        return URL(string: "\(discussionsURL.absoluteString)/new?category=q-a&body=\(encode(body))")!
    }

    /// Everything but RFC 3986's unreserved characters, so `+`, `&`, `=` and
    /// `#` in the text reach the mail app or GitHub as themselves.
    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }

    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

/// The kinds of AO3 request error since launch, for the diagnostics. Memory
/// only, never a URL, a page or a message: `AO3Client.performRequest` records
/// each request that finally fails.
final class AO3ErrorLog: Sendable {
    static let shared = AO3ErrorLog()

    struct Summary: Equatable, Sendable {
        var count: Int
        var lastKind: String?
        var lastAt: Date?

        func line(now: Date) -> String {
            guard count > 0, let lastKind, let lastAt else { return "AO3 errors since launch: none" }
            let minutes = max(0, Int(now.timeIntervalSince(lastAt) / 60))
            let ago = minutes == 0 ? "just now" : minutes < 120 ? "\(minutes) min ago" : "\(minutes / 60) hr ago"
            return "AO3 errors since launch: \(count) · last: \(lastKind), \(ago)"
        }
    }

    private let state = OSAllocatedUnfairLock(initialState: Summary(count: 0))

    var summary: Summary { state.withLock { $0 } }

    func record(_ kind: String, at date: Date = Date()) {
        state.withLock { $0 = Summary(count: $0.count + 1, lastKind: kind, lastAt: date) }
    }

    func reset() { state.withLock { $0 = Summary(count: 0) } }

    static func kind(of error: AO3Error) -> String {
        switch error {
        case .loginFailed: "Sign-in failed"
        case .rateLimited: "Rate limited"
        case .unauthorized: "Sign-in required"
        case .parseFailed: "Unreadable page"
        case .http(let status): "HTTP \(status)"
        case .network: "Network"
        case .kudosRejected: "Kudos refused"
        case .commentRejected: "Comment refused"
        case .subscribeRejected: "Subscribe refused"
        case .forbidden: "Forbidden"
        case .blockedByProtection: "Cloudflare block"
        }
    }

    static func kind(of error: URLError) -> String {
        switch error.code {
        case .timedOut: "Timed out"
        case .notConnectedToInternet: "Offline"
        case .networkConnectionLost: "Connection lost"
        case .cannotFindHost, .dnsLookupFailed: "Host not found"
        case .cannotConnectToHost: "Can't connect"
        case .secureConnectionFailed: "TLS failed"
        default: "Network (\(error.code.rawValue))"
        }
    }
}

extension SupportDiagnostics {
    /// Reads the app as it is now. Counts come from the local library;
    /// nothing here asks AO3 or Fanficly Cloud anything.
    @MainActor
    static func current(auth: AuthState, context: ModelContext, defaults: UserDefaults = .standard) -> SupportDiagnostics {
        let info = Bundle.main.infoDictionary ?? [:]
        let platform = Platform.current
        let mode = ReadingMode(rawValue: defaults.string(forKey: ReaderProfile.deviceKey("reader.mode")) ?? "")
            ?? .continuous
        let storedSize = defaults.object(forKey: ReaderProfile.deviceKey("reader.fontSizePt")) as? Double
        let filterMature = defaults.object(forKey: ContentControl.filterMatureKey) as? Bool ?? true
        return SupportDiagnostics(
            appVersion: info["CFBundleShortVersionString"] as? String ?? "?",
            build: info["CFBundleVersion"] as? String ?? "?",
            device: platform.device,
            model: platform.model,
            osName: platform.osName,
            osVersion: platform.osVersion,
            language: Locale.preferredLanguages.first ?? Locale.current.identifier,
            textSize: platform.textSize,
            ao3: auth.username == nil ? .signedOut : auth.isSessionExpired ? .sessionExpired : .signedIn,
            cloudSignedIn: CloudSync.shared.isSignedIn,
            cloudPlus: CloudPlusStore.shared.isUnlocked,
            libraryBackup: defaults.bool(forKey: "settings.iCloudSyncEnabled"),
            backupProblem: iCloudSyncManager.shared.backupProblem != nil,
            works: count(Work.self, in: context),
            downloaded: downloadedCount(in: context),
            folders: count(CustomFolder.self, in: context),
            followedWorks: (try? context.fetchCount(FetchDescriptor<Work>(predicate: #Predicate { $0.isFollowed == true }))) ?? 0,
            followedAuthors: count(FollowedAuthor.self, in: context),
            subscriptions: count(SubscriptionRecord.self, in: context),
            filterMature: filterMature,
            hiddenWorks: count(HiddenWork.self, in: context),
            blockedTerms: count(BlockedTerm.self, in: context),
            readingMode: mode.displayName,
            fontSize: Int((storedSize ?? ReaderMetrics.systemFontSize).rounded()),
            storyImages: defaults.bool(forKey: "reader.showImages"),
            errors: AO3ErrorLog.shared.summary,
            crashes: CrashHistory.load(from: defaults))
    }

    @MainActor
    private static func count<T: PersistentModel>(_ type: T.Type, in context: ModelContext) -> Int {
        (try? context.fetchCount(FetchDescriptor<T>())) ?? 0
    }

    /// Works with saved chapter text, counted in the store so no chapter body
    /// is loaded; the slow walk is only a fallback for a store that can't.
    @MainActor
    private static func downloadedCount(in context: ModelContext) -> Int {
        let descriptor = FetchDescriptor<Work>(predicate: #Predicate { !$0.chapters.isEmpty })
        if let count = try? context.fetchCount(descriptor) { return count }
        return ((try? context.fetch(FetchDescriptor<Work>())) ?? []).filter { WorkPersistence.isDownloaded($0) }.count
    }

    private struct Platform {
        var device: String
        var model: String
        var osName: String
        var osVersion: String
        var textSize: String

        @MainActor
        static var current: Platform {
            let process = ProcessInfo.processInfo
            let version = process.operatingSystemVersion
            let versionText = version.patchVersion == 0
                ? "\(version.majorVersion).\(version.minorVersion)"
                : "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            #if canImport(UIKit)
            let textSize = UIApplication.shared.preferredContentSizeCategory.rawValue
                .replacingOccurrences(of: "UICTContentSizeCategory", with: "")
            #else
            let textSize = "?"
            #endif
            if process.isMacCatalystApp || process.isiOSAppOnMac {
                return Platform(device: "Mac", model: sysctl("hw.model") ?? "Mac",
                                osName: "macOS", osVersion: versionText, textSize: textSize)
            }
            #if canImport(UIKit)
            let device = UIDevice.current
            let model = process.environment["SIMULATOR_MODEL_IDENTIFIER"].map { "\($0), Simulator" }
                ?? machine()
            return Platform(device: device.model, model: model, osName: device.systemName,
                            osVersion: device.systemVersion, textSize: textSize)
            #else
            return Platform(device: "?", model: machine(), osName: "?", osVersion: versionText, textSize: textSize)
            #endif
        }

        private static func machine() -> String {
            var info = utsname()
            uname(&info)
            return withUnsafeBytes(of: &info.machine) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
        }

        private static func sysctl(_ name: String) -> String? {
            var size = 0
            guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
            var bytes = [UInt8](repeating: 0, count: size)
            guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return nil }
            return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
