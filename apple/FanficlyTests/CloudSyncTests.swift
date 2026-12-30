import CryptoKit
import SwiftData
import XCTest
@testable import Fanficly

/// Fanficly Cloud: the sign-in request, the Cloud+ pass, the wire format and
/// its limits, the merge rules, and the sync against a stand-in server.
@MainActor
final class CloudSyncTests: XCTestCase {
    // MARK: Sign-in

    func test_signInRequest_usesPKCEAndTheAppsClient() throws {
        let request = CloudSignInRequest(verifier: "dBjftJeZ4CVP-mJ92K1xJbpVvFXfXn3H8dkm1aVb5S8", state: "s1")
        XCTAssertEqual(request.challenge, "6cUS_5jRkCNQFM0YXERFsSScWhBYDdfPARhkIrYjpZQ")
        let items = try XCTUnwrap(URLComponents(url: request.authorizeURL, resolvingAgainstBaseURL: false)?.queryItems)
        let value = { (name: String) in items.first { $0.name == name }?.value }
        XCTAssertEqual(request.authorizeURL.host, "cloud.fanficly.app")
        XCTAssertEqual(request.authorizeURL.path, "/authorize")
        XCTAssertEqual(value("client_id"), "https://fanficly.app/oauth/apple.json")
        XCTAssertEqual(value("redirect_uri"), "io.github.yennster.fanficly:/oauth/callback")
        XCTAssertEqual(value("code_challenge_method"), "S256")
        XCTAssertEqual(value("code_challenge"), request.challenge)
        XCTAssertEqual(value("state"), "s1")
        XCTAssertEqual(value("resource"), "https://cloud.fanficly.app/api/v1")
        XCTAssertTrue(value("scope")?.contains("offline_access") == true)
    }

    func test_signInCallback_needsItsOwnState() throws {
        let request = CloudSignInRequest(verifier: "v", state: "right")
        XCTAssertEqual(try request.code(from: URL(string: "io.github.yennster.fanficly:/oauth/callback?code=abc&state=right")!), "abc")
        XCTAssertThrowsError(try request.code(from: URL(string: "io.github.yennster.fanficly:/oauth/callback?code=abc&state=wrong")!))
        XCTAssertThrowsError(try request.code(from: URL(string: "io.github.yennster.fanficly:/oauth/callback?error=access_denied&state=right")!)) {
            XCTAssertEqual($0 as? CloudError, .signInRefused(nil))
        }
    }

    func test_eachSignInRequestIsNew() {
        let a = CloudSignInRequest()
        let b = CloudSignInRequest()
        XCTAssertNotEqual(a.verifier, b.verifier)
        XCTAssertNotEqual(a.state, b.state)
        XCTAssertGreaterThanOrEqual(a.verifier.count, 43)
    }

    // MARK: The Cloud+ pass

    private func token(_ key: Curve25519.Signing.PrivateKey, claims: [String: Any], alg: String = "EdDSA") throws -> String {
        let header = try JSONSerialization.data(withJSONObject: ["alg": alg, "typ": "JWT", "kid": "test"])
        let body = try JSONSerialization.data(withJSONObject: claims)
        let input = "\(CloudSignInRequest.base64URL(header)).\(CloudSignInRequest.base64URL(body))"
        let signature = try key.signature(for: Data(input.utf8))
        return "\(input).\(CloudSignInRequest.base64URL(signature))"
    }

    private func claims(ent: [String] = ["cloud_plus"], exp: Date = .now.addingTimeInterval(86400),
                        aud: String = "fanficly-apps", iss: String = "https://cloud.fanficly.app") -> [String: Any] {
        ["iss": iss, "aud": aud, "sub": "0f8fad5b-d9cb-469f-a165-70867728950e", "ent": ent,
         "iat": Int(Date.now.timeIntervalSince1970), "exp": Int(exp.timeIntervalSince1970)]
    }

    func test_pass_checksSignatureAndClaims() throws {
        let key = Curve25519.Signing.PrivateKey()
        let publicKey = CloudSignInRequest.base64URL(key.publicKey.rawRepresentation)

        let pass = try XCTUnwrap(CloudPass.verify(try token(key, claims: claims()), publicKey: publicKey))
        XCTAssertTrue(pass.unlocks())
        XCTAssertEqual(pass.account, UUID(uuidString: "0f8fad5b-d9cb-469f-a165-70867728950e"))

        // No Cloud+, or run out: checks out, but doesn't unlock.
        XCTAssertEqual(CloudPass.verify(try token(key, claims: claims(ent: [])), publicKey: publicKey)?.unlocks(), false)
        XCTAssertEqual(CloudPass.verify(try token(key, claims: claims(exp: .now.addingTimeInterval(-60))), publicKey: publicKey)?.unlocks(), false)

        // Another audience, issuer, algorithm or key, or a changed claim: not a pass.
        XCTAssertNil(CloudPass.verify(try token(key, claims: claims(aud: "someone-else")), publicKey: publicKey))
        XCTAssertNil(CloudPass.verify(try token(key, claims: claims(iss: "https://evil.example")), publicKey: publicKey))
        XCTAssertNil(CloudPass.verify(try token(key, claims: claims(), alg: "none"), publicKey: publicKey))
        XCTAssertNil(CloudPass.verify(try token(Curve25519.Signing.PrivateKey(), claims: claims()), publicKey: publicKey))
        let parts = try token(key, claims: claims(ent: [])).split(separator: ".")
        let forged = "\(parts[0]).\(CloudSignInRequest.base64URL(try JSONSerialization.data(withJSONObject: claims()))).\(parts[2])"
        XCTAssertNil(CloudPass.verify(forged, publicKey: publicKey))
        XCTAssertNil(CloudPass.verify("not.a.pass", publicKey: publicKey))
    }

    func test_passKey_isFanficlyClouds() throws {
        // The production key as /.well-known/fanficly-pass-keys.json publishes it.
        let raw = try XCTUnwrap(CloudPass.base64URLDecode(Substring(FanficlyCloud.passPublicKey)))
        XCTAssertNoThrow(try Curve25519.Signing.PublicKey(rawRepresentation: raw))
        XCTAssertEqual(FanficlyCloud.passIssuer, "https://cloud.fanficly.app")
        XCTAssertEqual(FanficlyCloud.passAudience, "fanficly-apps")
    }

    func test_aPassThatDoesntCheckOut_unlocksNothing() {
        let suite = "CloudSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let store = CloudPlusStore(defaults: defaults, arguments: [], passStore: TestPassStore(), signedIn: true)
        store.applyPass("not.a.pass")
        XCTAssertNil(store.pass)
        XCTAssertFalse(store.isUnlocked)
        XCTAssertNil(defaults.string(forKey: CloudPlus.passKey))
    }

    // MARK: The wire format

    private nonisolated func work(_ id: Int, title: String = "A Work", savedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)) -> CloudWork {
        CloudWork(ao3Id: id, title: title, author: "someone", words: 1000, chaptersWritten: 3, kudos: 5, hits: 50,
                  bookmarks: 1, comments: 2, updated: Date(timeIntervalSince1970: 1_690_000_000), savedAt: savedAt)
    }

    func test_sanitized_keepsWithinTheServersLimits() {
        var w = work(1, title: "")
        w.warnings = Array(repeating: "w", count: 20)
        w.summary = String(repeating: "é", count: 25000)
        w.progress = .nan
        w.savedAt = Date(timeIntervalSince1970: 1_700_000_000.9)
        w.note = "   "
        w.folders = ["b", "a"]
        let s = w.sanitized()
        XCTAssertEqual(s.title, "1", "a title is required")
        XCTAssertEqual(s.warnings.count, 10)
        XCTAssertEqual(s.summary.utf16.count, 20000)
        XCTAssertNil(s.progress)
        XCTAssertEqual(s.savedAt.timeIntervalSince1970, 1_700_000_000)
        XCTAssertNil(s.note)
        XCTAssertEqual(s.folders, ["a", "b"])
        XCTAssertEqual(CloudLimits.clip("👍👍", 3), "👍", "never splits a character")

        let stat = CloudStat(ao3Id: 1, firstReadAt: .now, lastReadAt: .now, totalSeconds: .infinity,
                             daySeconds: ["2026-01-01": 100_000, "nope": 5, "2026-1-1": 3], maxProgress: 2).sanitized()
        XCTAssertEqual(stat.daySeconds, ["2026-01-01": 86400])
        XCTAssertEqual(stat.totalSeconds, 0)
        XCTAssertEqual(stat.maxProgress, 1)
    }

    func test_request_sendsNullCursorAndServerDates() throws {
        let body = CloudSyncRequest(cursor: nil, works: [work(7)])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: CloudHTTP.encoder.encode(body)) as? [String: Any])
        XCTAssertTrue(json.keys.contains("cursor"))
        XCTAssertTrue(json["cursor"] is NSNull)
        let sent = try XCTUnwrap((json["works"] as? [[String: Any]])?.first)
        XCTAssertEqual(sent["savedAt"] as? String, "2023-11-14T22:13:20Z")
        XCTAssertNil(sent["wantToRead"])
    }

    func test_response_decodesTheServersShape() throws {
        let json = """
        {"cursor":"abc","more":false,
         "works":[{"ao3Id":12,"title":"T","author":"A","authorUsername":"","summary":"S","rating":"","warnings":[],"categories":[],
           "fandoms":[],"characters":[],"relationships":[],"freeforms":[],"language":"","words":null,"chaptersWritten":null,
           "chaptersTotal":null,"complete":false,"kudos":null,"hits":null,"bookmarks":null,"comments":null,"published":null,
           "updated":null,"savedAt":"2026-01-02T03:04:05Z","lastReadAt":null,"lastReadChapter":null,"progress":null,
           "starred":true,"starredAt":"2026-01-02T03:04:05Z","pinned":false,"following":false,"flagsAt":null,"folders":["F"],
           "foldersAt":null,"note":null,"personalTags":[],"notesAt":null,"downloaded":false,"wantToRead":true}],
         "deleted":[{"ao3Id":3,"deletedAt":"2026-01-02T03:04:05Z"}],"positions":[],"stats":[],
         "account":{"email":"r@example.com","plan":"free"},"pass":{"token":null,"cloudPlus":false,"expiresAt":"2026-02-01T00:00:00.000Z"}}
        """
        let r = try CloudHTTP.decoder.decode(CloudSyncResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.works.first?.wantToRead, true)
        XCTAssertEqual(r.works.first?.starred, true)
        XCTAssertEqual(r.deleted.first?.ao3Id, 3)
        XCTAssertEqual(r.account?.plan, "free")
        XCTAssertNil(r.pass?.token)
    }

    func test_comparable_ignoresStampsAndTidiesSummaries() {
        var a = work(1)
        a.summary = "One  line\n\n  Two"
        var b = a
        b.summary = "One line\nTwo"
        b.starredAt = .now
        b.downloaded = true
        b.words = nil
        a.words = 0
        XCTAssertEqual(CloudHash.work(a), CloudHash.work(b))
        b.starred = true
        XCTAssertNotEqual(CloudHash.work(a).star, CloudHash.work(b).star)
        XCTAssertEqual(CloudHash.work(a).notes, CloudHash.work(b).notes)
    }

    func test_serverSummary_readsBackAsTheSameText() {
        let text = "Tom & Jerry <3\nPart \"two\""
        let html = CloudText.html(text)
        XCTAssertEqual(CloudText.lines(LibraryCSV.plainText(fromHTML: html)), CloudText.lines(text))
    }

    // MARK: Merging

    func test_merge_knownWork_takesTheServersEditsUnlessChangedHere() {
        var local = work(1)
        local.starred = true
        local.folders = ["A"]
        var server = work(1)
        server.starred = false // un-starred by an assistant
        server.folders = []
        server.note = "from the web"

        let taken = CloudMerge.work(local: local, server: server, changed: [])
        XCTAssertFalse(taken.starred)
        XCTAssertEqual(taken.folders, [])
        XCTAssertEqual(taken.note, "from the web")

        // Starred here again while the request was out: kept for the next sync.
        let kept = CloudMerge.work(local: local, server: server, changed: [.star])
        XCTAssertTrue(kept.starred)
        XCTAssertEqual(kept.folders, [])
    }

    func test_merge_detailsFromTheFresherCopy_placeFromTheLaterRead() {
        var local = work(1, title: "Old title")
        local.lastReadAt = Date(timeIntervalSince1970: 5_000)
        local.lastReadChapter = 4
        local.summary = "Same text"
        var server = work(1, title: "New title")
        server.updated = Date(timeIntervalSince1970: 1_695_000_000)
        server.chaptersWritten = 4
        server.lastReadAt = Date(timeIntervalSince1970: 4_000)
        server.lastReadChapter = 2
        server.summary = "Same  text"
        server.savedAt = Date(timeIntervalSince1970: 1_600_000_000)

        let m = CloudMerge.work(local: local, server: server, changed: [])
        XCTAssertEqual(m.title, "New title")
        XCTAssertEqual(m.chaptersWritten, 4)
        XCTAssertEqual(m.summary, "Same text", "the same summary keeps the app's own copy")
        XCTAssertEqual(m.lastReadChapter, 4, "read later here")
        XCTAssertEqual(m.savedAt, local.savedAt, "the later saved date")

        // Fresher here: the server's older details don't come back.
        let back = CloudMerge.work(local: m, server: local, changed: [])
        XCTAssertEqual(back.title, "New title")
    }

    func test_mergeStat_takesTheMostOfEachDay() {
        let a = CloudStat(ao3Id: 1, firstReadAt: Date(timeIntervalSince1970: 100), lastReadAt: Date(timeIntervalSince1970: 200),
                          totalSeconds: 60, daySeconds: ["2026-01-01": 60])
        let b = CloudStat(ao3Id: 1, title: "T", firstReadAt: Date(timeIntervalSince1970: 50), lastReadAt: Date(timeIntervalSince1970: 300),
                          totalSeconds: 90, daySeconds: ["2026-01-01": 30, "2026-01-02": 90], maxProgress: 0.5)
        let m = CloudMerge.stat(local: a, server: b)
        XCTAssertEqual(m.daySeconds, ["2026-01-01": 60, "2026-01-02": 90])
        XCTAssertEqual(m.totalSeconds, 150)
        XCTAssertEqual(m.title, "T")
        XCTAssertEqual(m.firstReadAt.timeIntervalSince1970, 50)
        XCTAssertEqual(m.lastReadAt.timeIntervalSince1970, 300)
        XCTAssertEqual(m.maxProgress, 0.5)
    }

    // MARK: What goes out

    func test_plan_stampsOnlyWhatChanged() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var base = work(1)
        let agreed = CloudHash.work(base)
        base.starred = true
        var snapshot = CloudSnapshot()
        snapshot.works = [1: base, 2: work(2), 3: work(3)]
        var state = CloudSyncState()
        state.works = [1: agreed, 3: CloudHash.work(work(3)), 4: CloudHash.work(work(4))]

        let req = CloudSyncPlan.request(snapshot: snapshot, hashes: snapshot.hashes(), state: state,
                                        deletions: [4: Date(timeIntervalSince1970: 1_750_000_000)], now: now)
        XCTAssertEqual(req.works.map(\.ao3Id), [1, 2], "3 is unchanged")
        XCTAssertEqual(req.works[0].starredAt, now)
        XCTAssertNil(req.works[0].foldersAt)
        XCTAssertNil(req.works[0].flagsAt)
        XCTAssertNil(req.works[0].notesAt)
        XCTAssertNil(req.works[1].starredAt, "a work the server hasn't agreed on goes without stamps")
        XCTAssertEqual(req.deleted, [CloudDeletion(ao3Id: 4, deletedAt: Date(timeIntervalSince1970: 1_750_000_000))])
    }

    func test_plan_neverDeletesEverythingFromAnEmptyLibrary() {
        var state = CloudSyncState()
        for id in 1...30 { state.works[id] = CloudHash.work(work(id)) }
        let req = CloudSyncPlan.request(snapshot: CloudSnapshot(), hashes: CloudSnapshot().hashes(), state: state, deletions: [:], now: .now)
        XCTAssertTrue(req.deleted.isEmpty)
    }

    func test_take_splitsByTheServersLimits() {
        var pending = CloudSyncRequest(cursor: nil, works: (1...1200).map { work($0) })
        XCTAssertEqual(CloudSyncPlan.take(&pending).works.count, 500)
        XCTAssertEqual(CloudSyncPlan.take(&pending).works.count, 500)
        XCTAssertEqual(CloudSyncPlan.take(&pending).works.count, 200)
        XCTAssertTrue(pending.isEmpty)
    }

    // MARK: The sync, against a stand-in server

    private final class FakeServer: CloudService, @unchecked Sendable {
        var requests: [CloudSyncRequest] = []
        var links: [(id: String, signed: String)] = []
        var revoked: [CloudTokens] = []
        /// The server's answer to each request (on the main actor, like the tests).
        var answer: @MainActor (CloudSyncRequest) -> CloudSyncResponse = { _ in
            CloudSyncResponse(cursor: "c", more: false, works: [], deleted: [], positions: [], stats: [])
        }
        func tokens(code: String, request: CloudSignInRequest) async throws -> CloudTokens {
            CloudTokens(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture)
        }
        func refreshed(_ tokens: CloudTokens) async throws -> CloudTokens { tokens }
        func revoke(_ tokens: CloudTokens) async {
            await MainActor.run { self.revoked.append(tokens) }
        }
        func sync(_ body: CloudSyncRequest, token: String) async throws -> CloudSyncResponse {
            await MainActor.run {
                self.requests.append(body)
                return self.answer(body)
            }
        }
        func linkPurchase(originalTransactionID: String, signedTransaction: String, token: String) async throws {
            await MainActor.run { self.links.append((originalTransactionID, signedTransaction)) }
        }
    }

    private final class MemoryTokens: CloudTokenStore, @unchecked Sendable {
        var tokens: CloudTokens? = CloudTokens(accessToken: "a", refreshToken: "r", expiresAt: .distantFuture)
        func load() -> CloudTokens? { tokens }
        func save(_ tokens: CloudTokens?) { self.tokens = tokens }
    }

    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return ModelContext(try ModelContainer(for: AppSchema.schema, configurations: [config]))
    }

    private func makeSync(_ server: FakeServer) -> CloudSync {
        let url = FileManager.default.temporaryDirectory.appending(path: "cloud-\(UUID().uuidString)/state.json")
        addTeardownBlock { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        // A deletion taken from the server (or made here) records a marker in the
        // real defaults; put them back so later backup tests don't drop that work.
        let key = iCloudSyncManager.deletionsKey
        let markers = UserDefaults.standard.object(forKey: key)
        addTeardownBlock { UserDefaults.standard.set(markers, forKey: key) }
        return CloudSync(enabled: true, service: server, tokenStore: MemoryTokens(), stateURL: url)
    }

    private func savedWork(_ id: Int, in context: ModelContext) -> Work {
        let w = Work(ao3Id: id, title: "Work \(id)", authorName: "someone", savedAt: Date(timeIntervalSince1970: 1_700_000_000))
        context.insert(w)
        return w
    }

    func test_sync_sendsTheLibraryOnce_thenOnlyChanges() async throws {
        let context = try makeContext()
        _ = savedWork(1, in: context)
        _ = savedWork(2, in: context)
        context.insert(Work(ao3Id: -5, title: "Imported book", authorName: "x"))
        try context.save()
        let server = FakeServer()
        let sync = makeSync(server)

        await sync.syncNow(context: context)
        XCTAssertNil(sync.lastError)
        XCTAssertEqual(server.requests.count, 1)
        XCTAssertEqual(Set(server.requests[0].works.map(\.ao3Id)), [1, 2], "imported books stay on the device")
        XCTAssertNil(server.requests[0].cursor)

        await sync.syncNow(context: context)
        XCTAssertEqual(server.requests.count, 2)
        XCTAssertTrue(server.requests[1].works.isEmpty, "nothing changed")
        XCTAssertEqual(server.requests[1].cursor, "c")

        let w = try XCTUnwrap(try context.fetch(FetchDescriptor<Work>(predicate: #Predicate { $0.ao3Id == 2 })).first)
        w.isStarred = true
        try context.save()
        await sync.syncNow(context: context)
        XCTAssertEqual(server.requests[2].works.map(\.ao3Id), [2])
        XCTAssertNotNil(server.requests[2].works.first?.starredAt)
    }

    func test_sync_takesInEditsAndDeletionsFromElsewhere() async throws {
        let context = try makeContext()
        let starred = savedWork(1, in: context)
        starred.isStarred = true
        _ = savedWork(2, in: context)
        try context.save()
        let server = FakeServer()
        let sync = makeSync(server)
        await sync.syncNow(context: context)

        // An assistant un-stars 1 and files it, the web deletes 2, another device saves 3.
        let sync1 = sync.wire(starred)
        server.answer = { [unowned self] _ in
            var unstarred = sync1
            unstarred.starred = false
            unstarred.starredAt = .now
            unstarred.folders = ["To Read"]
            var three = self.work(3, title: "From the phone")
            three.summary = "Line one\nLine two"
            return CloudSyncResponse(cursor: "d", more: false, works: [unstarred, three],
                                     deleted: [CloudDeletion(ao3Id: 2, deletedAt: .now)], positions: [], stats: [])
        }
        await sync.syncNow(context: context)
        XCTAssertNil(sync.lastError)

        let works = Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<Work>()).map { ($0.ao3Id, $0) })
        XCTAssertEqual(Set(works.keys), [1, 3])
        XCTAssertFalse(try XCTUnwrap(works[1]).isStarred)
        XCTAssertEqual(works[1]?.folders.map(\.name), ["To Read"])
        XCTAssertEqual(works[3]?.title, "From the phone")
        XCTAssertEqual(LibraryCSV.plainText(fromHTML: works[3]?.summary ?? ""), "Line one\nLine two")

        // Taken in, nothing goes back.
        server.answer = { _ in CloudSyncResponse(cursor: "e", more: false, works: [], deleted: [], positions: [], stats: []) }
        await sync.syncNow(context: context)
        XCTAssertTrue(server.requests.last?.works.isEmpty == true)
        XCTAssertTrue(server.requests.last?.deleted.isEmpty == true)
    }

    func test_sync_sendsDeletionsMadeHere() async throws {
        let context = try makeContext()
        let doomed = savedWork(1, in: context)
        _ = savedWork(2, in: context)
        try context.save()
        let server = FakeServer()
        let sync = makeSync(server)
        await sync.syncNow(context: context)

        WorkPersistence.delete(doomed, in: context)
        try context.save()
        await sync.syncNow(context: context)
        XCTAssertEqual(server.requests.last?.deleted.map(\.ao3Id), [1])

        await sync.syncNow(context: context)
        XCTAssertTrue(server.requests.last?.deleted.isEmpty == true, "agreed once the server took it")
    }

    func test_sync_firstTime_takesTheServersJoin_keepingRemovalsMadeElsewhere() async throws {
        // An assistant un-starred work 1 and took it out of a folder after this
        // device last saw it; the device, signing in for the first time, still has both.
        let context = try makeContext()
        let local = savedWork(1, in: context)
        local.isStarred = true
        let folder = CustomFolder(name: "Old")
        context.insert(folder)
        local.folders.append(folder)
        try context.save()
        let server = FakeServer()
        let sync = makeSync(server)
        let joined = sync.wire(local)
        server.answer = { _ in
            var copy = joined
            copy.starred = false
            copy.starredAt = Date(timeIntervalSince1970: 1_750_000_000)
            copy.folders = []
            copy.foldersAt = Date(timeIntervalSince1970: 1_750_000_000)
            return CloudSyncResponse(cursor: "c", more: false, works: [copy], deleted: [], positions: [], stats: [])
        }
        await sync.syncNow(context: context)
        XCTAssertNil(server.requests[0].works.first?.starredAt, "a first send carries no stamps")
        XCTAssertFalse(local.isStarred, "the server's stamped un-star wins")
        XCTAssertTrue(local.folders.isEmpty)
        // Agreed: nothing goes back, so the removal stays everywhere.
        server.answer = { _ in CloudSyncResponse(cursor: "d", more: false, works: [], deleted: [], positions: [], stats: []) }
        await sync.syncNow(context: context)
        XCTAssertTrue(server.requests.last?.works.isEmpty == true)
    }

    func test_sync_positionsAndStats() async throws {
        let context = try makeContext()
        context.insert(ReadingProgress(ao3Id: 9, chapterIndex: 2, paragraphIndex: 10, updatedAt: Date(timeIntervalSince1970: 1_000)))
        try context.save()
        let server = FakeServer()
        let sync = makeSync(server)
        server.answer = { _ in
            CloudSyncResponse(cursor: "c", more: false, works: [], deleted: [],
                              positions: [CloudPosition(ao3Id: 9, chapterIndex: 5, paragraphIndex: 1, updatedAt: Date(timeIntervalSince1970: 2_000))],
                              stats: [CloudStat(ao3Id: 9, firstReadAt: Date(timeIntervalSince1970: 500), lastReadAt: Date(timeIntervalSince1970: 2_000),
                                                totalSeconds: 600, daySeconds: ["2026-01-01": 600])])
        }
        await sync.syncNow(context: context)
        XCTAssertEqual(server.requests.first?.positions.map(\.ao3Id), [9])
        let p = try XCTUnwrap(try context.fetch(FetchDescriptor<ReadingProgress>()).first)
        XCTAssertEqual(p.chapterIndex, 5, "read further elsewhere")
        let s = try XCTUnwrap(try context.fetch(FetchDescriptor<ReadingStat>()).first)
        XCTAssertEqual(s.totalSeconds, 600)
        XCTAssertEqual(s.daySeconds, ["2026-01-01": 600])
    }

    func test_signedOutByTheServer_forgetsTheAccount() async throws {
        final class Refusing: CloudService, @unchecked Sendable {
            func tokens(code: String, request: CloudSignInRequest) async throws -> CloudTokens { throw CloudError.signedOut }
            func refreshed(_ tokens: CloudTokens) async throws -> CloudTokens { throw CloudError.signedOut }
            func revoke(_ tokens: CloudTokens) async {}
            func sync(_ body: CloudSyncRequest, token: String) async throws -> CloudSyncResponse { throw CloudError.signedOut }
            func linkPurchase(originalTransactionID: String, signedTransaction: String, token: String) async throws {}
        }
        let tokens = MemoryTokens()
        let sync = CloudSync(enabled: true, service: Refusing(), tokenStore: tokens, stateURL: nil)
        XCTAssertTrue(sync.isSignedIn)
        await sync.syncNow(context: try makeContext())
        XCTAssertFalse(sync.isSignedIn)
        XCTAssertNil(tokens.tokens)
        XCTAssertEqual(sync.lastError, CloudError.signedOut.errorDescription)
    }

    func test_signOut_endsTheConnectionOnTheServer() async throws {
        let server = FakeServer()
        let tokens = MemoryTokens()
        let sync = CloudSync(enabled: true, service: server, tokenStore: tokens, stateURL: nil)
        sync.signOut()
        XCTAssertFalse(sync.isSignedIn)
        XCTAssertNil(tokens.tokens)
        await sync.revoking?.value
        XCTAssertEqual(server.revoked.map(\.refreshToken), ["r"])
    }

    func test_linkPurchase_sendsTheSignedTransaction_thenSyncs() async throws {
        let server = FakeServer()
        let sync = CloudSync(enabled: true, service: server, tokenStore: MemoryTokens(), stateURL: nil)
        await sync.linkPurchase(CloudPlusPurchase(originalID: 2_000_000_123, signedTransaction: "jws"), context: try makeContext())
        XCTAssertEqual(server.links.map { $0.id }, ["2000000123"])
        XCTAssertEqual(server.links.map { $0.signed }, ["jws"])
        XCTAssertFalse(server.requests.isEmpty, "the new pass comes with a sync")
    }

    func test_linkPurchase_signedOut_sendsNothing() async throws {
        let server = FakeServer()
        let tokens = MemoryTokens()
        tokens.tokens = nil
        let sync = CloudSync(enabled: true, service: server, tokenStore: tokens, stateURL: nil)
        await sync.linkPurchase(CloudPlusPurchase(originalID: 1, signedTransaction: "jws"), context: try makeContext())
        XCTAssertTrue(server.links.isEmpty)
    }

    func test_disabled_neverLoadsASignIn() {
        let sync = CloudSync(enabled: false, service: FakeServer(), tokenStore: MemoryTokens(), stateURL: nil)
        XCTAssertFalse(sync.isSignedIn)
    }
}

/// A Cloud+ pass store that stays out of the Keychain.
final class TestPassStore: CloudPassStore, @unchecked Sendable {
    var token: String?
    func load() -> String? { token }
    func save(_ token: String?) { self.token = token }
}
