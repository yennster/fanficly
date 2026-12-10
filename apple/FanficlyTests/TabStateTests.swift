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
}
