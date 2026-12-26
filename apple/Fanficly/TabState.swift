import Observation
import SwiftUI

/// What a tab keeps while you're on another one (#170). `RootView` builds the
/// detail column's root with a `switch` over the selected tab, so a tab's view
/// and its `@State` go whenever you leave it. The state worth keeping lives
/// here instead, owned by `RootView` (one per window) and handed down in the
/// environment: a search and its results, and the AO3 account lists, which
/// would otherwise cost another throttled AO3 request on every return.
///
/// Like the Windows app (its `MainWindow` keeps each tab's root screen): a
/// list stays until Refresh (or ⌘R) or a change of account, and a screen
/// pushed on a tab, such as an opened story, still closes when you switch tabs.
@MainActor @Observable
final class TabState {
    let search = SearchSession()
    let bookmarks = AccountListState()
    let markedForLater = AccountListState()
    let history = AccountListState()

    @ObservationIgnored nonisolated(unsafe) private var bookmarkObserver: (any NSObjectProtocol)?

    init() {
        // A bookmark saved anywhere (a work opened from another tab included)
        // reaches the kept Bookmarks list, which no longer reloads on return.
        bookmarkObserver = NotificationCenter.default.addObserver(forName: .ao3BookmarkSaved, object: nil, queue: .main) { [weak self] note in
            guard let saved = note.object as? AO3BookmarkSaved else { return }
            MainActor.assumeIsolated { self?.bookmarks.noteBookmarkSaved(saved) }
        }
    }

    deinit {
        if let bookmarkObserver { NotificationCenter.default.removeObserver(bookmarkObserver) }
    }

    /// Signed out, or in as someone else: nothing kept belongs to the new
    /// account. Search keeps the box and chips but drops results, which may
    /// hold restricted works only the old account could open.
    func accountChanged() {
        search.clearResults()
        bookmarks.forget()
        markedForLater.forget()
        history.forget()
    }

    func list(_ list: AO3ReadingList) -> AccountListState {
        switch list {
        case .markedForLater: markedForLater
        case .history: history
        }
    }
}

/// The Search tab's search: the box, the chips, and the results with their
/// paging. `SearchView` reads and writes these as if they were its own state.
@MainActor @Observable
final class SearchSession {
    /// The keywords in the search box.
    var text = ""
    /// A saved search's widget or shortcut route (`fanficly://search?query=`)
    /// waiting for this window's Search tab to run it.
    var pendingQuery = ""
    /// Everything else, shown as chips: tapped suggestions, the Filters
    /// sheet, and `key:value` tokens typed into the box (moved here when the
    /// search runs). Also carries the sort.
    var active = AO3SearchFilters()
    /// The filters the current results came from (for loading more pages).
    var searched: AO3SearchFilters?
    var results: [AO3WorkSummary] = []
    var totalFound: Int?
    var currentPage = 1
    var totalPages = 1
    var isSearching = false
    var hasSearched = false
    var isLoadingMore = false
    var errorMessage: String?
    /// A failed next page: shown under the results, which stay (#154).
    var paging = LoadMoreState()
    /// The error is an expired AO3 session (#131): offer Sign In Again.
    var sessionExpired = false
    /// Not cancelled when the tab goes: a search already sent lands here and
    /// is waiting when you come back.
    var searchTask: Task<Void, Never>?
    var searchStartedAt: Date?
    /// Set once a sort is chosen deliberately (sort bar, Filters sheet, a
    /// saved search); until then the sort follows `SearchSyntax.automaticSort`.
    var userPickedSort = false

    /// Back to the start view: no search, no results. The sort goes back to
    /// following `SearchSyntax.automaticSort` too, as a fresh tab's would.
    func clearResults() {
        searchTask?.cancel()
        searchTask = nil
        searchStartedAt = nil
        paging.restart()
        results = []
        totalFound = nil
        currentPage = 1
        totalPages = 1
        searched = nil
        errorMessage = nil
        sessionExpired = false
        hasSearched = false
        isLoadingMore = false
        userPickedSort = false
        withAnimation { isSearching = false }
    }

    /// Runs a search started by `SearchView` (its `searchTask`). It writes to
    /// the session, never to the view, so it lands even after you switch tabs.
    func perform(_ requested: AO3SearchFilters, client: any AO3ClientProtocol, auth: AuthState) async {
        errorMessage = nil
        sessionExpired = false
        searchStartedAt = .now
        withAnimation { isSearching = true }
        var filters = requested

        // Tags typed into the Filters sheet's fields get AO3's canonical names
        // first (suggestions already are canonical, so they skip this).
        if !(filters.fandomNames + filters.relationshipNames + filters.characterNames + filters.freeformNames).isEmpty {
            filters = await TagResolver.resolve(filters, using: client)
            guard !Task.isCancelled else { return }
            active.fandomNames = filters.fandomNames
            active.relationshipNames = filters.relationshipNames
            active.characterNames = filters.characterNames
            active.freeformNames = filters.freeformNames
        }

        do {
            let result = try await client.search(filters: filters, page: 1)
            guard !Task.isCancelled else { return }
            _ = try auth.check(result)
            // Restarting only now, not when the search starts, lets a next
            // page already in flight still land if this search is cancelled.
            paging.restart()
            results = result.works
            totalFound = result.totalFound
            totalPages = result.totalPages
            currentPage = result.currentPage
            searched = filters
            hasSearched = true
            // VoiceOver gets no cue from the list swap alone.
            UIAccessibility.post(notification: .announcement, argument: result.totalFound.map {
                "Search finished. \($0) works found."
            } ?? "Search finished. \(results.count) works on this page.")
        } catch {
            guard !Task.isCancelled else { return }
            paging.restart()
            sessionExpired = auth.explains(error)
            errorMessage = sessionExpired ? AuthState.message(for: error) : Self.message(for: error)
        }
        searchStartedAt = nil
        withAnimation { isSearching = false }
    }

    static func message(for error: Error) -> String {
        switch error {
        case AO3Error.unauthorized: "AO3 sent its login page instead of results. Sign in again, then try again."
        // Every other AO3Error reads as a sentence (AO3Error: LocalizedError).
        default: error.localizedDescription
        }
    }

    /// Loads the next page, and the ones after it while the content filter
    /// hides them entirely, since those add no row to scroll to (#155).
    /// `visibleCount` counts the results the content filter leaves showing.
    func loadMore(client: any AO3ClientProtocol, auth: AuthState,
                  visibleCount: @escaping @MainActor (SearchSession) -> Int) async {
        guard !isLoadingMore else { return }
        paging.resume()
        while await loadNextPage(client: client, auth: auth, visibleCount: visibleCount), !Task.isCancelled {}
    }

    /// Returns true when the page landed fully hidden and the next one should load.
    private func loadNextPage(client: any AO3ClientProtocol, auth: AuthState,
                              visibleCount: @MainActor (SearchSession) -> Int) async -> Bool {
        // onAppear can fire repeatedly, and there's no page past totalPages.
        guard !isLoadingMore, !isSearching, currentPage < totalPages, let searched else { return false }
        let generation = paging.begin()
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let result = try await client.search(filters: searched, page: currentPage + 1)
            guard paging.isCurrent(generation) else { return false }  // a new search started meanwhile
            _ = try auth.check(result)
            let shown = visibleCount(self)
            let existing = Set(results.map(\.id))
            results.append(contentsOf: result.works.filter { !existing.contains($0.id) })
            currentPage = result.currentPage
            totalPages = result.totalPages
            return paging.landed(newRows: visibleCount(self) - shown, hasMore: currentPage < totalPages)
        } catch {
            guard paging.isCurrent(generation), !Task.isCancelled else { return false }
            // The results so far stay; the footer says why and offers Try
            // Again, which picks up at the page that failed (#154).
            let expired = auth.explains(error)
            sessionExpired = expired
            let message = expired ? AuthState.message(for: error) : "Couldn't load more: \(Self.message(for: error))"
            paging.fail(message, generation: generation)
            UIAccessibility.post(notification: .announcement, argument: message)
            return false
        }
    }
}

/// Where an `AccountListState` gets its pages, and how it words a failure.
struct AccountListSource {
    /// Fetches one page of the signed-in account's list.
    var fetch: @MainActor (_ username: String, _ page: Int) async throws -> AO3SearchResults
    /// Pass pages through `AuthState.check` (a listing AO3 served as a guest).
    var checksGuestPage: Bool
    /// A failed first page.
    var message: @MainActor (Error) -> String
    /// A failed next page, shown under the works that stay.
    var moreMessage: @MainActor (Error) -> String
}

/// Bookmarks, Marked for Later or AO3 History: the works loaded so far and
/// their paging. Kept across tab switches; dropped when the account changes.
/// The loads run here rather than in the view, so a page still on its way
/// when you switch tabs lands in the list you come back to.
@MainActor @Observable
final class AccountListState {
    var works: [AO3WorkSummary] = []
    var currentPage = 1
    var totalPages = 1
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    /// A failed next page: shown under the works, which stay (#154).
    var paging = LoadMoreState()
    /// The last load failed because the AO3 session expired (#131).
    var sessionExpired = false
    /// The account `works` (or `errorMessage`) came from. A change of account
    /// while the tab was off screen, which no `onChange` saw, is caught by
    /// `isStale(for:)` when the tab shows again.
    private(set) var owner: String?
    /// Something changed on AO3 that the kept list can't show by itself (a
    /// new bookmark): the next `loadFirst` fetches page 1 again.
    private(set) var isOutdated = false

    /// The list on hand belongs to someone else (or to nobody signed in now).
    func isStale(for username: String?) -> Bool {
        owner != nil && owner != username
    }

    /// Drops the list, and makes any next page still on its way to it stale.
    func forget() {
        works = []
        currentPage = 1
        totalPages = 1
        errorMessage = nil
        sessionExpired = false
        owner = nil
        isOutdated = false
        paging.restart()
    }

    /// A bookmark saved from a work page or a Bookmarks row: show its note and
    /// privacy now, without refetching; one the list doesn't hold yet comes
    /// in with the next load.
    func noteBookmarkSaved(_ saved: AO3BookmarkSaved) {
        guard owner != nil else { return }
        if let index = works.firstIndex(where: { $0.id == saved.workId }) {
            works[index].bookmarkNotes = saved.notes
            works[index].isPrivateBookmark = saved.isPrivate
        } else {
            isOutdated = true
        }
    }

    /// This account's list (or its error) is already here and current.
    private func isLoaded(for username: String) -> Bool {
        owner == username && !isOutdated && errorMessage == nil
    }

    /// Loads page 1 unless this account's list is already here (coming back
    /// to the tab, #170; an empty list too) or a load is running. An outdated
    /// list stays on screen until the new page 1 replaces it.
    func loadFirst(auth: AuthState, source: AccountListSource) async {
        guard let username = auth.username, !isLoaded(for: username), !isLoading else { return }
        isLoading = true
        errorMessage = nil
        sessionExpired = false
        // A next page of the list being replaced must not land in this one.
        paging.restart()
        defer {
            isLoading = false
            // Someone else signed in while this loaded; their list loads now.
            if let name = auth.username, name != username {
                forget()
                Task { await loadFirst(auth: auth, source: source) }
            }
        }
        do {
            let page = try await source.fetch(username, 1)
            // Signed out or in as someone else meanwhile (#159).
            guard auth.username == username else { return }
            let result = source.checksGuestPage ? try auth.check(page) : page
            works = result.works
            currentPage = result.currentPage
            totalPages = result.totalPages
            owner = username
            isOutdated = false
        } catch {
            guard !Task.isCancelled, auth.username == username else { return }
            sessionExpired = auth.explains(error)
            errorMessage = sessionExpired ? AuthState.message(for: error) : source.message(error)
            owner = username
        }
    }

    /// Refresh (the toolbar button, ⌘R, Try Again): drops the list and loads page 1.
    func refresh(auth: AuthState, source: AccountListSource) async {
        works = []
        currentPage = 1
        totalPages = 1
        owner = nil
        await loadFirst(auth: auth, source: source)
    }

    /// Loads the next page, and the ones after it while the content filter
    /// hides them entirely, since those add no row to scroll to (#155).
    /// `visibleCount` counts the works the content filter leaves showing.
    func loadMore(auth: AuthState, source: AccountListSource,
                  visibleCount: @escaping @MainActor ([AO3WorkSummary]) -> Int) async {
        guard !isLoadingMore else { return }
        paging.resume()
        while await loadNextPage(auth: auth, source: source, visibleCount: visibleCount), !Task.isCancelled {}
    }

    /// Returns true when the page landed fully hidden and the next one should load.
    private func loadNextPage(auth: AuthState, source: AccountListSource,
                              visibleCount: @MainActor ([AO3WorkSummary]) -> Int) async -> Bool {
        // Not past a change of account: this list is the old account's.
        guard let username = auth.username, username == owner, !isLoadingMore, !isLoading,
              currentPage < totalPages else { return false }
        let generation = paging.begin()
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await source.fetch(username, currentPage + 1)
            guard paging.isCurrent(generation) else { return false }  // refreshed or signed out meanwhile
            let result = source.checksGuestPage ? try auth.check(page) : page
            let shown = visibleCount(works)
            let existing = Set(works.map(\.id))
            works.append(contentsOf: result.works.filter { !existing.contains($0.id) })
            currentPage = result.currentPage
            totalPages = result.totalPages
            return paging.landed(newRows: visibleCount(works) - shown, hasMore: currentPage < totalPages)
        } catch {
            guard !Task.isCancelled, paging.isCurrent(generation) else { return false }
            // The works so far stay; the footer says why and offers Try Again (#154).
            sessionExpired = auth.explains(error)
            let message = sessionExpired ? AuthState.message(for: error) : source.moreMessage(error)
            paging.fail(message, generation: generation)
            UIAccessibility.post(notification: .announcement, argument: message)
            return false
        }
    }
}
