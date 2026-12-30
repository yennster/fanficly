import XCTest
@testable import Fanficly

/// The diagnostics a support email or GitHub discussion opens with: the text,
/// the links that carry it, and the AO3 error kinds behind its last line.
final class SupportDiagnosticsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func sample(errors: AO3ErrorLog.Summary = AO3ErrorLog.Summary(count: 0)) -> SupportDiagnostics {
        SupportDiagnostics(
            appVersion: "1.12", build: "57", device: "iPhone", model: "iPhone19,4",
            osName: "iOS", osVersion: "27.2.1", language: "en-US", textSize: "L",
            ao3: .signedIn, cloudSignedIn: true, cloudPlus: false, libraryBackup: true, backupProblem: false,
            works: 214, downloaded: 88, folders: 6, followedWorks: 31, followedAuthors: 9, subscriptions: 40,
            filterMature: true, hiddenWorks: 5, blockedTerms: 3, readingMode: "Page-by-page", fontSize: 18,
            storyImages: false, errors: errors, crashes: CrashHistory(entries: []))
    }

    override func tearDown() {
        AO3ErrorLog.shared.reset()
        StatusStubProtocol.responder = nil
        super.tearDown()
    }

    func test_text_listsEveryLine() {
        XCTAssertEqual(sample().text(now: now), """
        — Diagnostics —
        Fanficly 1.12 (57)
        iPhone (iPhone19,4) · iOS 27.2.1
        Language: en-US · Text size: L
        AO3: Signed in
        Fanficly Cloud: On · Cloud+: No
        Library backup: On
        Library: 214 works · 88 downloaded · 6 folders
        Following: 31 works · 9 authors · 40 AO3 subscriptions
        Content: mature filter on · 5 hidden works · 3 blocked tags or authors
        Reader: Page-by-page · 18 pt · story images off
        AO3 errors since launch: none
        Crashes in the last 30 days: none
        """)
    }

    func test_states_readAsWords() {
        var diagnostics = sample()
        diagnostics.ao3 = .sessionExpired
        diagnostics.backupProblem = true
        XCTAssertTrue(diagnostics.text(now: now).contains("AO3: Session expired"))
        XCTAssertTrue(diagnostics.text(now: now).contains("Library backup: On, last backup failed"))
        diagnostics.ao3 = .signedOut
        diagnostics.libraryBackup = false
        XCTAssertTrue(diagnostics.text(now: now).contains("AO3: Signed out"))
        XCTAssertTrue(diagnostics.text(now: now).contains("Library backup: Off"))
    }

    func test_errorLine_givesCountKindAndAge() {
        let summary = AO3ErrorLog.Summary(count: 3, lastKind: "Timed out", lastAt: now.addingTimeInterval(-300))
        XCTAssertEqual(summary.line(now: now), "AO3 errors since launch: 3 · last: Timed out, 5 min ago")
        XCTAssertEqual(AO3ErrorLog.Summary(count: 1, lastKind: "HTTP 503", lastAt: now).line(now: now),
                       "AO3 errors since launch: 1 · last: HTTP 503, just now")
        XCTAssertEqual(AO3ErrorLog.Summary(count: 1, lastKind: "Offline", lastAt: now.addingTimeInterval(-3 * 3600))
                        .line(now: now), "AO3 errors since launch: 1 · last: Offline, 3 hr ago")
    }

    func test_email_opensTheMailAppWithSubjectAndDiagnostics() throws {
        let url = SupportLinks.email(sample(), now: now)
        XCTAssertEqual(url.scheme, "mailto")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, SupportLinks.emailAddress)
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["subject"], "Fanficly feedback 1.12 (57)")
        XCTAssertEqual(items["body"], "\n\n\n" + sample().text(now: now))
    }

    func test_publicText_dropsCloudPlusAndTheMatureFilterAndRoundsCounts() {
        XCTAssertEqual(sample().text(now: now, forPublic: true), """
        — Diagnostics —
        Fanficly 1.12 (57)
        iPhone (iPhone19,4) · iOS 27.2.1
        Language: en-US · Text size: L
        AO3: Signed in
        Fanficly Cloud: On
        Library backup: On
        Library: 100–499 works · 50–99 downloaded · 1–9 folders
        Following: 10–49 works · 1–9 authors · 10–49 AO3 subscriptions
        Content: 1–9 hidden works · 1–9 blocked tags or authors
        Reader: Page-by-page · 18 pt · story images off
        AO3 errors since launch: none
        Crashes in the last 30 days: none
        """)
        XCTAssertEqual([0, 1, 9, 10, 49, 50, 99, 100, 499, 500, 999, 1000, 50_000].map(SupportDiagnostics.range),
                       ["0", "1–9", "1–9", "10–49", "10–49", "50–99", "50–99", "100–499", "100–499", "500–999", "500–999", "1000+", "1000+"])
    }

    func test_discussion_isANewQAndAWithFoldedDiagnostics() throws {
        let url = SupportLinks.discussion(sample(), now: now)
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/yennster/fanficly/discussions/new")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(items["category"], "q-a")
        let body = try XCTUnwrap(items["body"])
        XCTAssertTrue(body.contains("<details>\n<summary>Diagnostics</summary>"))
        XCTAssertTrue(body.contains("```text\n" + sample().text(now: now, forPublic: true) + "\n```"))
    }

    func test_encode_escapesEverythingButUnreserved() {
        XCTAssertEqual(SupportLinks.encode("a+b&c=d #e·"), "a%2Bb%26c%3Dd%20%23e%C2%B7")
    }

    func test_errorKinds_neverCarryAO3sText() {
        XCTAssertEqual(AO3ErrorLog.kind(of: .loginFailed(reason: "Incorrect password for reader")), "Sign-in failed")
        XCTAssertEqual(AO3ErrorLog.kind(of: .parseFailed(reason: "Some Work Title")), "Unreadable page")
        XCTAssertEqual(AO3ErrorLog.kind(of: .commentRejected(message: "secret")), "Comment refused")
        XCTAssertEqual(AO3ErrorLog.kind(of: .http(status: 503)), "HTTP 503")
        XCTAssertEqual(AO3ErrorLog.kind(of: URLError(.timedOut)), "Timed out")
        XCTAssertEqual(AO3ErrorLog.kind(of: URLError(.badServerResponse)), "Network (-1011)")
    }

    func test_crashLine_countsTheLast30Days() {
        let history = CrashHistory(entries: [
            .init(at: now.addingTimeInterval(-40 * 86400), version: "build 50", kind: "SIGABRT"),
            .init(at: now.addingTimeInterval(-5 * 86400), version: "build 56", kind: "SIGSEGV (EXC_BAD_ACCESS)"),
            .init(at: now.addingTimeInterval(-3 * 86400), version: "build 57", kind: "SIGTRAP (EXC_BREAKPOINT)"),
        ])
        XCTAssertEqual(history.line(now: now),
                       "Crashes in the last 30 days: 2 · last: SIGTRAP (EXC_BREAKPOINT), build 57, 3 days ago")
        XCTAssertEqual(CrashHistory(entries: [history.entries[0]]).line(now: now), "Crashes in the last 30 days: none")
    }

    func test_crashHistory_keepsTheNewestTenOnce() {
        let entries = (0..<12).map { CrashHistory.Entry(at: now.addingTimeInterval(Double($0) * 60), version: "build 57", kind: "SIGSEGV") }
        let history = CrashHistory(entries: []).adding(entries).adding([entries[11]])
        XCTAssertEqual(history.entries.count, 10)
        XCTAssertEqual(history.entries.first, entries[2])
        XCTAssertEqual(history.entries.last, entries[11])
    }

    func test_crashHistory_keepsTwoCrashesFromOneReport() {
        let first = CrashHistory.Entry(at: now, version: "build 57", kind: "SIGABRT", report: "1-2-0")
        let second = CrashHistory.Entry(at: now, version: "build 57", kind: "SIGABRT", report: "1-2-1")
        let history = CrashHistory(entries: []).adding([first, second]).adding([first, second])
        XCTAssertEqual(history.entries, [first, second])
    }

    func test_crashHistory_roundTripsThroughDefaults() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SupportDiagnosticsTests"))
        defaults.removePersistentDomain(forName: "SupportDiagnosticsTests")
        let history = CrashHistory(entries: [.init(at: now, version: "build 57", kind: "SIGABRT")])
        history.save(to: defaults)
        XCTAssertEqual(CrashHistory.load(from: defaults), history)
        defaults.removePersistentDomain(forName: "SupportDiagnosticsTests")
    }

    func test_crashKind_namesSignalAndException() {
        XCTAssertEqual(CrashHistory.kind(signal: 11, exceptionType: 1), "SIGSEGV (EXC_BAD_ACCESS)")
        XCTAssertEqual(CrashHistory.kind(signal: 6, exceptionType: nil), "SIGABRT")
        XCTAssertEqual(CrashHistory.kind(signal: nil, exceptionType: 12), "EXC_GUARD")
        XCTAssertEqual(CrashHistory.kind(signal: 30, exceptionType: 99), "signal 30 (exception 99)")
        XCTAssertEqual(CrashHistory.kind(signal: nil, exceptionType: nil), "Crash")
    }

    func test_client_recordsAFailedRequestOnce() async {
        AO3ErrorLog.shared.reset()
        StatusStubProtocol.responder = { request in (request.url!, 503, [:], Data()) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StatusStubProtocol.self]
        let client = AO3Client(session: URLSession(configuration: config))
        _ = try? await client.search(filters: AO3SearchFilters(), page: 1)
        let summary = AO3ErrorLog.shared.summary
        XCTAssertEqual(summary.count, 1)
        XCTAssertEqual(summary.lastKind, "HTTP 503")
    }
}
