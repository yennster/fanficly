import Foundation
import KeychainAccess
import Observation
import OSLog
import SwiftData

/// What the sync needs from Fanficly Cloud, so tests can stand in for it.
protocol CloudService: Sendable {
    func tokens(code: String, request: CloudSignInRequest) async throws -> CloudTokens
    func refreshed(_ tokens: CloudTokens) async throws -> CloudTokens
    func revoke(_ tokens: CloudTokens) async
    func sync(_ body: CloudSyncRequest, token: String) async throws -> CloudSyncResponse
    func linkPurchase(originalTransactionID: String, signedTransaction: String, token: String) async throws
}

extension CloudHTTP: CloudService {
    func sync(_ body: CloudSyncRequest, token: String) async throws -> CloudSyncResponse {
        let data = try await call("sync", method: "POST", body: try Self.encoder.encode(body), token: token)
        do {
            return try Self.decoder.decode(CloudSyncResponse.self, from: data)
        } catch {
            throw CloudError.server(String(localized: "Fanficly Cloud sent an answer the app couldn't read."))
        }
    }

    func linkPurchase(originalTransactionID: String, signedTransaction: String, token: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["originalTransactionId": originalTransactionID,
                                                               "signedTransaction": signedTransaction])
        _ = try await call("appstore/link", method: "POST", body: body, token: token)
    }
}

/// Where the sign-in's tokens are kept: the Keychain, like the AO3 login.
protocol CloudTokenStore: Sendable {
    func load() -> CloudTokens?
    func save(_ tokens: CloudTokens?)
}

struct KeychainCloudTokenStore: CloudTokenStore {
    static let key = "cloud.session"

    private var keychain: Keychain {
        // CredentialStore clears a reinstalled app's Keychain first (#145),
        // so a deleted app's Fanficly Cloud sign-in doesn't come back either.
        _ = CredentialStore.shared
        return Keychain(service: "io.github.yennster.fanficly")
    }

    func load() -> CloudTokens? {
        guard let data = try? keychain.getData(Self.key) else { return nil }
        return try? CloudHTTP.decoder.decode(CloudTokens.self, from: data)
    }

    func save(_ tokens: CloudTokens?) {
        if let tokens, let data = try? CloudHTTP.encoder.encode(tokens) {
            try? keychain.set(data, key: Self.key)
        } else {
            try? keychain.remove(Self.key)
        }
    }
}

/// What this device last agreed with Fanficly Cloud, kept in Application
/// Support: the cursor and a digest of each synced record.
struct CloudSyncState: Codable, Equatable, Sendable {
    var cursor: String?
    var works: [Int: CloudWorkHashes] = [:]
    var positions: [Int: String] = [:]
    var stats: [Int: String] = [:]
    var lastSyncedAt: Date?
    var email: String?
    var plan: String?
}

/// The library as the sync sees it, taken on the main actor.
struct CloudSnapshot: Sendable {
    var works: [Int: CloudWork] = [:]
    var positions: [Int: CloudPosition] = [:]
    var stats: [Int: CloudStat] = [:]

    struct Hashes: Sendable {
        var works: [Int: CloudWorkHashes] = [:]
        var positions: [Int: String] = [:]
        var stats: [Int: String] = [:]
    }

    /// Digests of every record; run off the main actor.
    func hashes() -> Hashes {
        Hashes(
            works: works.mapValues(CloudHash.work),
            positions: positions.mapValues(CloudHash.position),
            stats: stats.mapValues(CloudHash.stat)
        )
    }
}

enum CloudSyncPlan {
    /// Everything this device has to tell the server: each record that isn't
    /// what was last agreed, and the deletions of works synced before.
    /// Changed parts of a known work carry a fresh stamp (`now`, or the
    /// note's own edit time); a work the server hasn't agreed on yet goes
    /// without stamps, so the server joins the two copies.
    static func request(snapshot: CloudSnapshot, hashes: CloudSnapshot.Hashes, state: CloudSyncState,
                        deletions: [Int: Date], now: Date) -> CloudSyncRequest {
        var req = CloudSyncRequest(cursor: state.cursor)
        for (id, work) in snapshot.works.sorted(by: { $0.key < $1.key }) {
            guard let h = hashes.works[id] else { continue }
            let base = state.works[id]
            if base == h { continue }
            var out = work.sanitized()
            let stamp = CloudLimits.second(now)
            if let base {
                let changed = CloudMerge.Changed(from: base, to: h)
                out.notesAt = changed.contains(.notes) ? (out.notesAt ?? stamp) : nil
                out.starredAt = changed.contains(.star) ? stamp : nil
                out.flagsAt = changed.contains(.flags) ? stamp : nil
                out.foldersAt = changed.contains(.folders) ? stamp : nil
            } else {
                out.starredAt = nil
                out.flagsAt = nil
                out.foldersAt = nil
            }
            req.works.append(out)
        }
        // A library that's suddenly empty is more likely a store that didn't
        // load than a reader who deleted everything: never send that.
        let missing = state.works.keys.filter { snapshot.works[$0] == nil }.sorted()
        if !(snapshot.works.isEmpty && missing.count > 20) {
            req.deleted = missing.map { CloudDeletion(ao3Id: $0, deletedAt: CloudLimits.second(deletions[$0] ?? now)) }
        }
        for (id, p) in snapshot.positions.sorted(by: { $0.key < $1.key }) where state.positions[id] != hashes.positions[id] {
            req.positions.append(p.sanitized())
        }
        for (id, s) in snapshot.stats.sorted(by: { $0.key < $1.key }) where state.stats[id] != hashes.stats[id] {
            req.stats.append(s.sanitized())
        }
        return req
    }

    /// The next request's share of what's left to send, within the server's limits.
    static func take(_ pending: inout CloudSyncRequest) -> CloudSyncRequest {
        var next = CloudSyncRequest(cursor: pending.cursor)
        let l = CloudSyncRequest.limits
        next.works = Array(pending.works.prefix(l.works))
        pending.works.removeFirst(next.works.count)
        next.deleted = Array(pending.deleted.prefix(l.deleted))
        pending.deleted.removeFirst(next.deleted.count)
        next.positions = Array(pending.positions.prefix(l.positions))
        pending.positions.removeFirst(next.positions.count)
        next.stats = Array(pending.stats.prefix(l.stats))
        pending.stats.removeFirst(next.stats.count)
        return next
    }

    /// The digests to keep for a record after taking the server's copy in:
    /// a part the device now holds as the server does is agreed; any other
    /// part is left out of agreement, so it goes back to the server.
    static func agreed(device: CloudWork, server: CloudWork) -> CloudWorkHashes {
        let d = CloudHash.work(device)
        let s = CloudHash.work(server)
        return CloudWorkHashes(
            all: d.all == s.all ? d.all : "",
            notes: d.notes == s.notes ? d.notes : "",
            star: d.star == s.star ? d.star : "",
            flags: d.flags == s.flags ? d.flags : "",
            folders: d.folders == s.folders ? d.folders : ""
        )
    }
}

// MARK: - The account and the sync

/// Fanficly Cloud on this device: the optional sign-in (Settings → Fanficly
/// Cloud) and the automatic two-way sync of the library, reading places,
/// reading time and the Cloud+ pass. Signed out, nothing here talks to any
/// server.
///
/// The sync runs a few seconds after any library change (every caller of
/// `iCloudSyncManager.queueBackup`), at launch, when the app comes back,
/// every ten minutes while it's open and when it goes to the background.
@MainActor
@Observable
final class CloudSync {
    static let shared = CloudSync(enabled: !FanficlyApp.isDemoMode && !FanficlyApp.isTestMode)

    private(set) var isSignedIn: Bool
    private(set) var email: String?
    private(set) var plan: String?
    private(set) var isSyncing = false
    private(set) var isSigningIn = false
    private(set) var lastSyncedAt: Date?
    /// Why the last sync or sign-in didn't work, for Settings.
    private(set) var lastError: String?

    @ObservationIgnored private let enabled: Bool
    @ObservationIgnored private let service: any CloudService
    @ObservationIgnored private let tokenStore: any CloudTokenStore
    @ObservationIgnored private let stateURL: URL?
    @ObservationIgnored private var state: CloudSyncState
    @ObservationIgnored private var tokens: CloudTokens?
    @ObservationIgnored private var queued: Task<Void, Never>?
    @ObservationIgnored private var periodic: Task<Void, Never>?
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var runAgain = false
    /// Which loop `running` is, so a loop a sign-out cancelled leaves the next one alone.
    @ObservationIgnored private var runningID = 0
    /// Ending the last connection on Fanficly Cloud after a sign-out.
    @ObservationIgnored private(set) var revoking: Task<Void, Never>?
    /// True while the sync writes the server's changes into the library, so
    /// the backup those changes queue doesn't start another sync.
    @ObservationIgnored private var isApplying = false
    /// Summaries as text, by work, so a sync doesn't convert every one each time.
    @ObservationIgnored private var summaryText: [Int: (html: String, text: String)] = [:]
    @ObservationIgnored var now: () -> Date = { .now }

    private static let logger = Logger(subsystem: "io.github.yennster.fanficly", category: "FanficlyCloud")
    static let interval: Duration = .seconds(600)
    static let debounce: Duration = .seconds(3)

    init(enabled: Bool, service: any CloudService = CloudHTTP(),
         tokenStore: any CloudTokenStore = KeychainCloudTokenStore(),
         stateURL: URL? = CloudSync.defaultStateURL) {
        self.enabled = enabled
        self.service = service
        self.tokenStore = tokenStore
        self.stateURL = stateURL
        let tokens = enabled ? tokenStore.load() : nil
        self.tokens = tokens
        let state = (tokens == nil ? nil : stateURL.flatMap(Self.readState)) ?? CloudSyncState()
        self.state = state
        isSignedIn = tokens != nil
        email = state.email
        plan = state.plan
        lastSyncedAt = state.lastSyncedAt
    }

    nonisolated static var defaultStateURL: URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        return dir.appending(path: "FanficlyCloud/sync-state.json")
    }

    private nonisolated static func readState(_ url: URL) -> CloudSyncState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? CloudHTTP.decoder.decode(CloudSyncState.self, from: data)
    }

    private func saveState() {
        guard let stateURL else { return }
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? CloudHTTP.encoder.encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    /// The plan's name for Settings.
    var planName: String? {
        switch plan {
        case nil: nil
        case "free": String(localized: "Free")
        case "trial": String(localized: "Free trial")
        case "plus": String(localized: "Cloud+")
        default: plan?.capitalized
        }
    }

    // MARK: Signing in and out

    /// Signs in through Fanficly Cloud's own page, shown by `authenticate`
    /// (the system's web authentication sheet), then syncs at once. Nil from
    /// `authenticate` means the reader closed the sheet.
    func signIn(context: ModelContext, authenticate: (URL) async throws -> URL?) async {
        guard enabled, !isSigningIn else { return }
        isSigningIn = true
        defer { isSigningIn = false }
        lastError = nil
        let request = CloudSignInRequest()
        do {
            guard let callback = try await authenticate(request.authorizeURL) else { return }
            let code = try request.code(from: callback)
            let tokens = try await service.tokens(code: code, request: request)
            tokenStore.save(tokens)
            self.tokens = tokens
            state = CloudSyncState()
            saveState()
            isSignedIn = true
        } catch {
            lastError = (error as? CloudError)?.errorDescription ?? error.localizedDescription
            return
        }
        startPeriodic(context: context)
        await syncNow(context: context)
        await CloudPlusStore.shared.linkAfterSignIn()
    }

    /// Signs out on this device. The library stays here and on Fanficly
    /// Cloud; the next sign-in joins them again.
    func signOut() {
        queued?.cancel()
        periodic?.cancel()
        periodic = nil
        running?.cancel()
        if let tokens {
            let service = service
            revoking = Task.detached { await service.revoke(tokens) }
        }
        forgetAccount()
        lastError = nil
    }

    private func forgetAccount() {
        tokenStore.save(nil)
        tokens = nil
        state = CloudSyncState()
        if let stateURL { try? FileManager.default.removeItem(at: stateURL) }
        isSignedIn = false
        email = nil
        plan = nil
        lastSyncedAt = nil
        CloudPlusStore.shared.applyPass(nil)
    }

    /// A token that works now, refreshed when it's about to run out.
    private func accessToken() async throws -> String {
        guard var tokens else { throw CloudError.signedOut }
        if !tokens.isFresh(now: now()) {
            tokens = try await service.refreshed(tokens)
            // Signed out while the refresh was out: don't sign back in.
            guard self.tokens != nil else { throw CloudError.signedOut }
            tokenStore.save(tokens)
            self.tokens = tokens
        }
        return tokens.accessToken
    }

    /// Calls the server with a fresh token, refreshing once if it says the token ran out.
    private func withToken<T>(_ body: (String) async throws -> T) async throws -> T {
        do {
            return try await body(try await accessToken())
        } catch CloudError.signedOut where tokens?.refreshToken != nil {
            tokens?.expiresAt = .distantPast
            return try await body(try await accessToken())
        }
    }

    // MARK: When to sync

    /// A library change: syncs a few seconds later, once the changes settle.
    func queue(context: ModelContext) {
        guard enabled, isSignedIn, !isApplying else { return }
        queued?.cancel()
        queued = Task { [weak self] in
            do { try await Task.sleep(for: Self.debounce) } catch { return }
            await self?.syncNow(context: context)
        }
    }

    /// The app came to the front (or launched): syncs now and every ten minutes after.
    func becameActive(context: ModelContext) {
        guard enabled, isSignedIn else { return }
        Task { await syncNow(context: context) }
        startPeriodic(context: context)
    }

    /// Every ten minutes while the app is in front.
    private func startPeriodic(context: ModelContext) {
        guard periodic == nil else { return }
        periodic = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: Self.interval) } catch { return }
                await self?.syncNow(context: context)
            }
        }
    }

    /// The app went to the background: one last sync, under a background-task assertion.
    func enteredBackground(context: ModelContext) {
        periodic?.cancel()
        periodic = nil
        guard enabled, isSignedIn else { return }
        let assertion = BackgroundAssertion(name: "Fanficly Cloud sync")
        Task {
            await syncNow(context: context)
            assertion.end()
        }
    }

    /// Syncs now (Settings → Sync Now, and every trigger above). A sync
    /// asked for while one runs runs once more after it. A loop that a
    /// sign-out cancelled doesn't count: the next account gets its own.
    func syncNow(context: ModelContext) async {
        guard enabled, isSignedIn else { return }
        if let running, !running.isCancelled {
            runAgain = true
            await running.value
            return
        }
        runningID += 1
        let id = runningID
        runAgain = false
        let task = Task { await self.loop(context: context, id: id) }
        running = task
        await task.value
    }

    private func loop(context: ModelContext, id: Int) async {
        isSyncing = true
        // Clears `running` in the same main-actor turn as the last `runAgain`
        // check, so a sync asked for after it starts a loop of its own.
        defer {
            if runningID == id {
                running = nil
                isSyncing = false
            }
        }
        repeat {
            runAgain = false
            do {
                try await sync(context: context)
                lastError = nil
            } catch where Task.isCancelled || !isSignedIn {
                // Signed out meanwhile: nothing to report.
                return
            } catch is CancellationError {
                return
            } catch CloudError.signedOut {
                Self.logger.info("Fanficly Cloud signed this device out")
                forgetAccount()
                lastError = CloudError.signedOut.errorDescription
                return
            } catch {
                Self.logger.error("Fanficly Cloud sync failed")
                lastError = (error as? CloudError)?.errorDescription ?? error.localizedDescription
                return
            }
        } while runAgain && isSignedIn && !Task.isCancelled
    }

    /// Tells Fanficly Cloud an App Store subscription is this account's (a
    /// purchase here, one made before signing in, or one approved later),
    /// then syncs for the new Cloud+ pass.
    func linkPurchase(_ purchase: CloudPlusPurchase, context: ModelContext) async {
        guard enabled, isSignedIn else { return }
        do {
            try await withToken {
                try await service.linkPurchase(originalTransactionID: String(purchase.originalID),
                                               signedTransaction: purchase.signedTransaction, token: $0)
            }
        } catch {
            Self.logger.error("Linking the purchase to Fanficly Cloud failed")
        }
        await syncNow(context: context)
    }

    // MARK: The sync

    /// One sync: send what changed, take in what changed elsewhere, and once
    /// more for anything the server's answer left to send back.
    private func sync(context: ModelContext) async throws {
        for round in 0..<3 {
            let snapshot = try takeSnapshot(context: context)
            let hashes = await Task.detached(priority: .utility) { snapshot.hashes() }.value
            try Task.checkCancellation()
            let known = state.works
            var pending = CloudSyncPlan.request(snapshot: snapshot, hashes: hashes, state: state,
                                                deletions: Self.workDeletions(), now: now())
            if round > 0 && pending.isEmpty { break }
            fillDownloaded(&pending.works, context: context)
            var pages = 0
            var more = false
            repeat {
                var body = CloudSyncPlan.take(&pending)
                body.cursor = state.cursor
                let response = try await withToken { try await service.sync(body, token: $0) }
                try Task.checkCancellation()
                guard isSignedIn else { return }
                try apply(response, sent: body, snapshot: hashes, known: known, context: context)
                state.cursor = response.cursor
                if let account = response.account {
                    state.email = account.email
                    state.plan = account.plan
                    email = account.email
                    plan = account.plan
                }
                if let pass = response.pass { CloudPlusStore.shared.applyPass(pass.token) }
                state.lastSyncedAt = now()
                lastSyncedAt = state.lastSyncedAt
                saveState()
                more = response.more
                pages += 1
            } while (!pending.isEmpty || more) && pages < 200
        }
    }

    /// This device's deletion markers for works, by id.
    private static func workDeletions() -> [Int: Date] {
        var out: [Int: Date] = [:]
        for d in iCloudSyncManager.localDeletions() where d.kind == DeletionKind.work.rawValue {
            if let id = Int(d.key) { out[id] = max(out[id] ?? d.deletedAt, d.deletedAt) }
        }
        return out
    }

    private func takeSnapshot(context: ModelContext) throws -> CloudSnapshot {
        var snapshot = CloudSnapshot()
        for work in try context.fetch(FetchDescriptor<Work>()) where Self.syncs(work.ao3Id) {
            snapshot.works[work.ao3Id] = wire(work)
        }
        for p in try context.fetch(FetchDescriptor<ReadingProgress>()) where Self.syncs(p.ao3Id) {
            snapshot.positions[p.ao3Id] = Self.wire(p)
        }
        for s in try context.fetch(FetchDescriptor<ReadingStat>()) where Self.syncs(s.ao3Id) {
            snapshot.stats[s.ao3Id] = Self.wire(s)
        }
        return snapshot
    }

    /// Only AO3 works sync; imported books (negative ids) stay on the device.
    static func syncs(_ ao3Id: Int) -> Bool { ao3Id > 0 && ao3Id <= CloudLimits.maxId }

    /// Whether each work going out has its text on this device (shown on the web).
    private func fillDownloaded(_ works: inout [CloudWork], context: ModelContext) {
        guard !works.isEmpty else { return }
        let ids = works.map(\.ao3Id)
        let local = (try? context.fetch(FetchDescriptor<Work>(predicate: #Predicate { ids.contains($0.ao3Id) }))) ?? []
        let downloaded = Set(local.filter { WorkPersistence.isDownloaded($0) }.map(\.ao3Id))
        for i in works.indices { works[i].downloaded = downloaded.contains(works[i].ao3Id) }
    }

    // MARK: Model ⇄ wire

    func wire(_ work: Work) -> CloudWork {
        let text: String
        if let cached = summaryText[work.ao3Id], cached.html == work.summary {
            text = cached.text
        } else {
            text = LibraryCSV.plainText(fromHTML: work.summary)
            summaryText[work.ao3Id] = (work.summary, text)
        }
        return CloudWork(
            ao3Id: work.ao3Id, title: work.title, author: work.authorName, authorUsername: work.authorUsername,
            summary: text, rating: work.rating, warnings: work.warnings, categories: work.categories,
            fandoms: work.fandoms, characters: work.characters, relationships: work.relationships,
            freeforms: work.freeforms, language: work.language, words: work.wordCount,
            chaptersWritten: work.chapterCount, chaptersTotal: work.totalChapters, complete: work.isComplete,
            kudos: work.kudos, hits: work.hits, bookmarks: work.bookmarksCount, comments: work.commentsCount,
            published: work.publishedAt, updated: work.updatedAt, savedAt: work.savedAt,
            lastReadAt: work.lastReadAt, lastReadChapter: work.lastReadChapter, progress: work.lastReadProgress,
            starred: work.isStarred, pinned: work.isPinned, following: work.isFollowed,
            folders: work.folders.map(\.name).sorted(),
            note: work.note, personalTags: work.personalTags, notesAt: work.notesUpdatedAt
        ).sanitized()
    }

    static func wire(_ p: ReadingProgress) -> CloudPosition {
        CloudPosition(ao3Id: p.ao3Id, chapterIndex: p.chapterIndex, paragraphIndex: p.paragraphIndex,
                      title: p.title, author: p.author, updatedAt: p.updatedAt).sanitized()
    }

    static func wire(_ s: ReadingStat) -> CloudStat {
        CloudStat(ao3Id: s.ao3Id, title: s.title, author: s.author, fandoms: s.fandoms, categories: s.categories,
                  relationships: s.relationships, rating: s.rating, wordCount: s.wordCount,
                  firstReadAt: s.firstReadAt, lastReadAt: s.lastReadAt, totalSeconds: s.totalSeconds,
                  daySeconds: s.daySeconds, maxProgress: s.maxProgress, workComplete: s.workIsComplete).sanitized()
    }

    /// Writes a merged work into the model, touching only what differs.
    private func write(_ w: CloudWork, to work: Work, folders: inout [String: CustomFolder], context: ModelContext) {
        func set<T: Equatable>(_ path: ReferenceWritableKeyPath<Work, T>, _ value: T) {
            if work[keyPath: path] != value { work[keyPath: path] = value }
        }
        set(\.title, w.title)
        set(\.authorName, w.author)
        set(\.authorUsername, w.authorUsername)
        if CloudText.lines(wire(work).summary) != CloudText.lines(w.summary) {
            set(\.summary, CloudText.html(w.summary))
        }
        set(\.rating, w.rating)
        set(\.warnings, w.warnings)
        set(\.categories, w.categories)
        set(\.fandoms, w.fandoms)
        set(\.characters, w.characters)
        set(\.relationships, w.relationships)
        set(\.freeforms, w.freeforms)
        set(\.language, w.language)
        set(\.wordCount, w.words ?? 0)
        set(\.chapterCount, w.chaptersWritten ?? work.chapterCount)
        set(\.totalChapters, w.chaptersTotal)
        set(\.isComplete, w.complete)
        set(\.kudos, w.kudos ?? 0)
        set(\.hits, w.hits ?? 0)
        set(\.bookmarksCount, w.bookmarks ?? 0)
        set(\.commentsCount, w.comments ?? 0)
        set(\.publishedAt, w.published)
        set(\.updatedAt, w.updated)
        if CloudLimits.second(work.savedAt) != w.savedAt { work.savedAt = w.savedAt }
        if CloudLimits.second(work.lastReadAt) != w.lastReadAt { work.lastReadAt = w.lastReadAt }
        set(\.lastReadChapter, w.lastReadChapter)
        if CloudLimits.fraction(work.lastReadProgress) != w.progress { work.lastReadProgress = w.progress }
        set(\.isStarred, w.starred)
        set(\.isPinned, w.pinned)
        if w.following && !work.isFollowed {
            // Followed on another device: alerts start from the chapters it has now.
            work.followedAt = work.followedAt ?? now()
            if work.lastSeenChapterCount == nil { work.lastSeenChapterCount = work.chapterCount }
        }
        set(\.isFollowed, w.following)
        let notes = WorkNotes(note: w.note, personalTags: w.personalTags, updatedAt: w.notesAt)
        if notes.note != work.note || notes.personalTags != work.personalTags {
            work.note = notes.note
            work.personalTags = notes.personalTags
            work.notesUpdatedAt = notes.updatedAt
        } else if let stamp = notes.updatedAt, CloudLimits.second(work.notesUpdatedAt) != stamp {
            work.notesUpdatedAt = stamp
        }
        if Set(work.folders.map(\.name)) != Set(w.folders) {
            work.folders = w.folders.map { name in
                if let folder = folders[name] { return folder }
                let folder = CustomFolder(name: name)
                context.insert(folder)
                folders[name] = folder
                return folder
            }
        }
    }

    // MARK: Taking the server's answer in

    private func apply(_ response: CloudSyncResponse, sent: CloudSyncRequest, snapshot: CloudSnapshot.Hashes,
                       known: [Int: CloudWorkHashes], context: ModelContext) throws {
        isApplying = true
        defer { isApplying = false }
        var works = Dictionary(try context.fetch(FetchDescriptor<Work>()).map { ($0.ao3Id, $0) }, uniquingKeysWith: { a, _ in a })
        var folders = Dictionary(try context.fetch(FetchDescriptor<CustomFolder>()).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let deletions = Self.workDeletions()
        var changedWorks: [Work] = []
        let returned = Set(response.works.map(\.ao3Id))
        let removed = Set(response.deleted.map(\.ao3Id))
        let sentIDs = Set(sent.works.map(\.ao3Id))

        for server in response.works where Self.syncs(server.ao3Id) {
            let id = server.ao3Id
            if let work = works[id] {
                // Never synced and not in this request: it goes out unstamped
                // later in this sync, the server joins the two copies and its
                // answer is taken in then. Joining here would stamp the join as
                // this device's edit and undo a removal made elsewhere.
                guard known[id] != nil || sentIDs.contains(id) else { continue }
                let device = wire(work)
                let before = snapshot.works[id]
                let changed = before.map { CloudMerge.Changed(from: $0, to: CloudHash.work(device)) } ?? .all
                let merged = CloudMerge.work(local: device, server: server, changed: changed)
                if merged != device {
                    write(merged, to: work, folders: &folders, context: context)
                    changedWorks.append(work)
                }
                state.works[id] = CloudSyncPlan.agreed(device: wire(work), server: server)
            } else {
                // Deleted here since it was saved there: the deletion goes out instead.
                if let deletedAt = deletions[id], CloudLimits.second(deletedAt) >= CloudLimits.second(server.savedAt) {
                    state.works[id] = .dirty
                    continue
                }
                let work = Work(ao3Id: id, title: server.title, authorName: server.author)
                context.insert(work)
                works[id] = work
                write(server.sanitized(), to: work, folders: &folders, context: context)
                changedWorks.append(work)
                state.works[id] = CloudSyncPlan.agreed(device: wire(work), server: server)
            }
        }

        for deletion in response.deleted {
            let id = deletion.ao3Id
            state.works[id] = nil
            guard let work = works[id] else { continue }
            // Saved again here since: it stays, and goes back to the server.
            if CloudLimits.second(work.savedAt) <= CloudLimits.second(deletion.deletedAt) {
                // Marked like a delete made here, so the iCloud backup carries
                // it too instead of bringing the work back.
                iCloudSyncManager.recordDeletion(.work, key: String(id), at: deletion.deletedAt)
                WorkPersistence.delete(work, in: context)
                works[id] = nil
                changedWorks.removeAll { $0.ao3Id == id }
            }
        }

        // What went out and came back unchanged is agreed as sent.
        for w in sent.works where !returned.contains(w.ao3Id) && !removed.contains(w.ao3Id) {
            state.works[w.ao3Id] = snapshot.works[w.ao3Id]
        }
        for d in sent.deleted where !returned.contains(d.ao3Id) {
            state.works[d.ao3Id] = nil
        }

        var positions = Dictionary(try context.fetch(FetchDescriptor<ReadingProgress>()).map { ($0.ao3Id, $0) }, uniquingKeysWith: { a, _ in a })
        let returnedPositions = Set(response.positions.map(\.ao3Id))
        for server in response.positions where Self.syncs(server.ao3Id) {
            let s = server.sanitized()
            if let local = positions[s.ao3Id] {
                let device = Self.wire(local)
                if CloudMerge.position(local: device, server: s) == s && device != s {
                    local.chapterIndex = s.chapterIndex
                    local.paragraphIndex = s.paragraphIndex
                    if !s.title.isEmpty { local.title = s.title }
                    if !s.author.isEmpty { local.author = s.author }
                    local.updatedAt = s.updatedAt
                }
            } else {
                let p = ReadingProgress(ao3Id: s.ao3Id, chapterIndex: s.chapterIndex, paragraphIndex: s.paragraphIndex,
                                        title: s.title, author: s.author, updatedAt: s.updatedAt)
                context.insert(p)
                positions[s.ao3Id] = p
            }
            let after = CloudHash.position(Self.wire(positions[s.ao3Id]!))
            state.positions[s.ao3Id] = after == CloudHash.position(s) ? after : ""
        }
        for p in sent.positions where !returnedPositions.contains(p.ao3Id) {
            state.positions[p.ao3Id] = snapshot.positions[p.ao3Id]
        }

        var stats = Dictionary(try context.fetch(FetchDescriptor<ReadingStat>()).map { ($0.ao3Id, $0) }, uniquingKeysWith: { a, _ in a })
        let returnedStats = Set(response.stats.map(\.ao3Id))
        for server in response.stats where Self.syncs(server.ao3Id) {
            let s = server.sanitized()
            let stat: ReadingStat
            if let local = stats[s.ao3Id] {
                stat = local
            } else {
                stat = ReadingStat(ao3Id: s.ao3Id, firstReadAt: s.firstReadAt, lastReadAt: s.lastReadAt)
                context.insert(stat)
                stats[s.ao3Id] = stat
            }
            let m = CloudMerge.stat(local: Self.wire(stat), server: s)
            if m.title != stat.title { stat.title = m.title }
            if m.author != stat.author { stat.author = m.author }
            if m.fandoms != stat.fandoms { stat.fandoms = m.fandoms }
            if m.categories != stat.categories { stat.categories = m.categories }
            if m.relationships != stat.relationships { stat.relationships = m.relationships }
            if m.rating != stat.rating { stat.rating = m.rating }
            if m.wordCount != stat.wordCount { stat.wordCount = m.wordCount }
            if m.firstReadAt < CloudLimits.second(stat.firstReadAt) { stat.firstReadAt = m.firstReadAt }
            if m.lastReadAt > CloudLimits.second(stat.lastReadAt) { stat.lastReadAt = m.lastReadAt }
            if m.totalSeconds > stat.totalSeconds { stat.totalSeconds = m.totalSeconds }
            if m.daySeconds != stat.daySeconds { stat.daySeconds = m.daySeconds }
            if m.maxProgress > stat.maxProgress { stat.maxProgress = m.maxProgress }
            if m.workComplete && !stat.workIsComplete { stat.workIsComplete = true }
            let after = CloudHash.stat(Self.wire(stat))
            state.stats[s.ao3Id] = after == CloudHash.stat(s) ? after : ""
        }
        for s in sent.stats where !returnedStats.contains(s.ao3Id) {
            state.stats[s.ao3Id] = snapshot.stats[s.ao3Id]
        }

        guard context.hasChanges else { return }
        try context.save()
        for work in changedWorks where !work.isDeleted { WorkPersistence.indexWork(work) }
        // The widgets, and the iCloud backup when it's on, take the changes in.
        iCloudSyncManager.shared.queueBackup(context: context)
    }
}
