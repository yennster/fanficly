import Foundation
import os
#if canImport(MetricKit)
import MetricKit
#endif

/// The app's recent crashes, for the support diagnostics. MetricKit hands the
/// app its own crash reports on the device; this keeps only when, which build
/// and the kind of crash (a signal or Mach exception name), never a call stack
/// or a message, in this device's defaults. Nothing is sent anywhere: the
/// reader sees the line in Get Help and chooses whether to send it. Windows
/// keeps the same list in `CrashHistory.cs`.
struct CrashHistory: Equatable, Sendable {
    struct Entry: Codable, Equatable, Sendable {
        var at: Date
        var version: String
        var kind: String
        /// Which report it came from (its window and place in it), so two crashes
        /// in one report stay two and a report MetricKit hands over again adds nothing.
        var report: String = ""
    }

    static let storageKey = "support.crashes"
    static let keep = 10
    static let window: TimeInterval = 30 * 24 * 3600

    var entries: [Entry]

    static func load(from defaults: UserDefaults = .standard) -> CrashHistory {
        let data = defaults.data(forKey: storageKey) ?? Data()
        return CrashHistory(entries: (try? JSONDecoder().decode([Entry].self, from: data)) ?? [])
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.storageKey) }
    }

    /// Adds crashes, newest kept, oldest dropped past `keep`; one already
    /// held (MetricKit can hand a report over twice) isn't added again.
    func adding(_ new: [Entry]) -> CrashHistory {
        var all = entries
        for entry in new where !all.contains(entry) { all.append(entry) }
        all.sort { $0.at < $1.at }
        return CrashHistory(entries: Array(all.suffix(Self.keep)))
    }

    func line(now: Date) -> String {
        let recent = entries.filter { now.timeIntervalSince($0.at) <= Self.window }
        guard let last = recent.max(by: { $0.at < $1.at }) else { return "Crashes in the last 30 days: none" }
        return "Crashes in the last 30 days: \(recent.count) · last: \(last.kind), \(last.version), \(Self.ago(last.at, now: now))"
    }

    static func ago(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes == 0 { return "just now" }
        if minutes < 120 { return "\(minutes) min ago" }
        if minutes < 48 * 60 { return "\(minutes / 60) hr ago" }
        return "\(minutes / (24 * 60)) days ago"
    }

    /// A crash's kind from its signal and Mach exception numbers, by name only.
    static func kind(signal: Int?, exceptionType: Int?) -> String {
        let signalName: String? = signal.flatMap { [
            4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL", 10: "SIGBUS", 11: "SIGSEGV", 13: "SIGPIPE",
        ][$0] ?? "signal \($0)" }
        let exceptionName: String? = exceptionType.flatMap { [
            1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC", 5: "EXC_SOFTWARE", 6: "EXC_BREAKPOINT",
            10: "EXC_CRASH", 11: "EXC_RESOURCE", 12: "EXC_GUARD",
        ][$0] ?? "exception \($0)" }
        switch (signalName, exceptionName) {
        case let (s?, e?): return "\(s) (\(e))"
        case let (s?, nil): return s
        case let (nil, e?): return e
        default: return "Crash"
        }
    }
}

#if canImport(MetricKit)
/// Takes the crash reports MetricKit delivers (on the next launch after a
/// crash) into `CrashHistory`. Installed by `FanficlyApp` outside demo mode
/// and tests.
final class CrashReportReceiver: NSObject, MXMetricManagerSubscriber, Sendable {
    static let shared = CrashReportReceiver()

    private let lock = OSAllocatedUnfairLock()

    func install() {
        MXMetricManager.shared.add(self)
        receive(MXMetricManager.shared.pastDiagnosticPayloads)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        receive(payloads)
    }

    private func receive(_ payloads: [MXDiagnosticPayload]) {
        let entries = payloads.flatMap { payload in
            (payload.crashDiagnostics ?? []).enumerated().map { index, crash in
                CrashHistory.Entry(
                    at: payload.timeStampEnd,
                    version: "build \(crash.metaData.applicationBuildVersion)",
                    kind: CrashHistory.kind(signal: crash.signal?.intValue, exceptionType: crash.exceptionType?.intValue),
                    report: "\(payload.timeStampBegin.timeIntervalSince1970)-\(payload.timeStampEnd.timeIntervalSince1970)-\(index)")
            }
        }
        guard !entries.isEmpty else { return }
        lock.withLock { CrashHistory.load().adding(entries).save() }
    }
}
#endif
