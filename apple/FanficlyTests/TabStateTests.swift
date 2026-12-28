import XCTest
@testable import Fanficly

@MainActor
private final class FetchLog {
    var pages: [(username: String, page: Int)] = []
}

/// What a tab keeps while another tab shows (#170): coming back to Search,
/// Bookmarks, Marked for Later or AO3 History shows what was there without
/// asking AO3 again; Refresh and a change of account still do.
@MainActor
final class TabStateTests: XCTestCase {
    private func page(_ ids: [Int], page: Int = 1, of total: Int = 1) -> AO3SearchResults {
        AO3SearchResults(works: ids.map { AO3WorkSummary.stub(id: $0, title: "Work \($0)") },
                         totalPages: total, currentPage: page)
    }

    private func source(_ log: FetchLog, pages: [Int: [Int]] = [1: [1, 2]], total: Int = 1,
                        failing: Error? = nil) -> AccountListSource {
        AccountListSource(
            fetch: { username, number in
                log.pages.append((username, number))
                if let failing { throw failing }
                return self.page(pages[number] ?? [], page: number, of: total)
            },
            checksGuestPage: true,
            message: { $0.localizedDescription },
            moreMessage: { "Couldn't load more: \($0.localizedDescription)" })
    }

    func test_comingBackToTheList_asksAO3Nothing() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()

        await list.loadFirst(auth: auth, source: source(log))
        XCTAssertEqual(list.works.map(\.id), [1, 2])
        // The tab shows again: its view is new, the list is not.
        XCTAssertFalse(list.isStale(for: auth.username))
        await list.loadFirst(auth: auth, source: source(log))

        XCTAssertEqual(log.pages.count, 1)
        XCTAssertEqual(list.works.map(\.id), [1, 2])
    }

    func test_refresh_asksAO3Again() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()

        await list.loadFirst(auth: auth, source: source(log))
        await list.refresh(auth: auth, source: source(log, pages: [1: [3]]))

        XCTAssertEqual(log.pages.count, 2)
        XCTAssertEqual(list.works.map(\.id), [3])
    }

    // Signed in as someone else while the tab was off screen: no onChange saw it.
    func test_anotherAccount_makesTheKeptListStale() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()
        await list.loadFirst(auth: auth, source: source(log))

        auth.username = "bob"
        XCTAssertTrue(list.isStale(for: "bob"))
        XCTAssertTrue(list.isStale(for: nil))
        list.forget()
        XCTAssertFalse(list.isStale(for: "bob"))
        await list.loadFirst(auth: auth, source: source(log, pages: [1: [9]]))

        XCTAssertEqual(log.pages.last?.username, "bob")
        XCTAssertEqual(list.works.map(\.id), [9])
    }

    func test_aFailedLoad_belongsToItsAccount() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        await list.loadFirst(auth: auth, source: source(FetchLog(), failing: AO3Error.network(underlying: "offline")))

        XCTAssertNotNil(list.errorMessage)
        XCTAssertFalse(list.isStale(for: "alice"))
        XCTAssertTrue(list.isStale(for: "bob"))
    }

    func test_nothingLoaded_isNeverStale() {
        XCTAssertFalse(AccountListState().isStale(for: "alice"))
        XCTAssertFalse(AccountListState().isStale(for: nil))
    }

    func test_loadMore_addsTheNextPage() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()
        let pages = source(log, pages: [1: [1, 2], 2: [2, 3]], total: 2)
        await list.loadFirst(auth: auth, source: pages)
        await list.loadMore(auth: auth, source: pages) { $0.count }

        XCTAssertEqual(log.pages.map(\.page), [1, 2])
        XCTAssertEqual(list.works.map(\.id), [1, 2, 3])
        XCTAssertEqual(list.currentPage, 2)
    }

    // Nothing marked for later is an answer too: coming back doesn't ask again.
    func test_anEmptyList_isKeptToo() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()
        await list.loadFirst(auth: auth, source: source(log, pages: [1: []]))
        await list.loadFirst(auth: auth, source: source(log, pages: [1: []]))
        XCTAssertEqual(log.pages.count, 1)
    }

    // A failed first page is tried again when the tab shows again.
    func test_aFailedList_isTriedAgain() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()
        await list.loadFirst(auth: auth, source: source(log, failing: AO3Error.network(underlying: "offline")))
        await list.loadFirst(auth: auth, source: source(log))
        XCTAssertEqual(log.pages.count, 2)
        XCTAssertNil(list.errorMessage)
        XCTAssertEqual(list.works.map(\.id), [1, 2])
    }

    // A note saved from a work opened on another tab reaches the kept list.
    func test_aSavedBookmark_updatesItsRow() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()
        await list.loadFirst(auth: auth, source: source(log))

        list.noteBookmarkSaved(AO3BookmarkSaved(workId: 2, notes: "reread!", isPrivate: true))
        XCTAssertEqual(list.works[1].bookmarkNotes, "reread!")
        XCTAssertTrue(list.works[1].isPrivateBookmark)
        await list.loadFirst(auth: auth, source: source(log))
        XCTAssertEqual(log.pages.count, 1)
    }

    // A new bookmark isn't in the kept list: the next showing fetches it,
    // keeping the old rows on screen meanwhile.
    func test_aNewBookmark_reloadsTheListNextTime() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()
        await list.loadFirst(auth: auth, source: source(log))

        list.noteBookmarkSaved(AO3BookmarkSaved(workId: 3, notes: "", isPrivate: false))
        XCTAssertEqual(list.works.map(\.id), [1, 2])
        await list.loadFirst(auth: auth, source: source(log, pages: [1: [3, 1, 2]]))
        XCTAssertEqual(log.pages.count, 2)
        XCTAssertEqual(list.works.map(\.id), [3, 1, 2])
    }

    // Load More never adds another account's page to this account's list.
    func test_loadMore_stopsAtAChangeOfAccount() async {
        let auth = AuthState(store: MemoryLoginNameStore("alice"))
        let list = AccountListState()
        let log = FetchLog()
        let pages = source(log, pages: [1: [1], 2: [2]], total: 2)
        await list.loadFirst(auth: auth, source: pages)
        auth.username = "bob"
        await list.loadMore(auth: auth, source: pages) { $0.count }
        XCTAssertEqual(log.pages.count, 1)
        XCTAssertEqual(list.works.map(\.id), [1])
    }

    func test_accountChange_dropsResultsButKeepsTheSearchBox() async {
        let tabs = TabState()
        let client = StubAO3Client()
        client.searchResponse = AO3SearchResults(works: [.stub(id: 7, title: "Seven")], totalPages: 1, currentPage: 1)
        var filters = AO3SearchFilters()
        filters.query = "slow burn"
        tabs.search.text = "slow burn"
        tabs.search.userPickedSort = true
        await tabs.search.perform(filters, client: client, auth: AuthState(store: MemoryLoginNameStore("alice")))

        tabs.accountChanged()

        XCTAssertTrue(tabs.search.results.isEmpty)
        XCTAssertFalse(tabs.search.hasSearched)
        XCTAssertFalse(tabs.search.userPickedSort)
        XCTAssertEqual(tabs.search.text, "slow burn")
    }

    func test_eachReadingListKeepsItsOwnState() {
        let tabs = TabState()
        XCTAssertTrue(tabs.list(.markedForLater) === tabs.markedForLater)
        XCTAssertTrue(tabs.list(.history) === tabs.history)
        XCTAssertFalse(tabs.markedForLater === tabs.history)
        XCTAssertFalse(tabs.bookmarks === tabs.history)
    }

    func test_search_landsInTheSession() async {
        let client = StubAO3Client()
        client.searchResponse = AO3SearchResults(works: [.stub(id: 7, title: "Seven")],
                                                 totalPages: 3, currentPage: 1, totalFound: 55)
        let session = SearchSession()
        var filters = AO3SearchFilters()
        filters.query = "slow burn"

        await session.perform(filters, client: client, auth: AuthState(store: MemoryLoginNameStore(nil)))

        XCTAssertEqual(session.results.map(\.id), [7])
        XCTAssertEqual(session.totalFound, 55)
        XCTAssertEqual(session.totalPages, 3)
        XCTAssertEqual(session.searched?.query, "slow burn")
        XCTAssertTrue(session.hasSearched)
        XCTAssertFalse(session.isSearching)
    }

    /// iPad, the Mac and the unfolded iPhone Duo offer a second window only
    /// when the app declares it. The target writes its own Info.plist, so
    /// the build setting that would add this key does nothing there.
    func test_appSupportsMoreThanOneWindow() {
        let manifest = Bundle.main.object(forInfoDictionaryKey: "UIApplicationSceneManifest") as? [String: Any]
        XCTAssertEqual(manifest?["UIApplicationSupportsMultipleScenes"] as? Bool, true)
    }

    /// A saved search's link runs in the window it opened, not in whichever
    /// window's Search tab saw it first.
    func test_aSavedSearchRouteWaitsInItsOwnWindow() {
        let opened = TabState()
        let other = TabState()
        opened.search.pendingQuery = "slow burn"
        XCTAssertEqual(opened.search.pendingQuery, "slow burn")
        XCTAssertEqual(other.search.pendingQuery, "")
    }
}
