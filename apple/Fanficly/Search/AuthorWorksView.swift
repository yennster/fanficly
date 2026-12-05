import SwiftData
import SwiftUI

/// Navigation value for "more by this author" — pushed when the reader's
/// byline is tapped. `displayName` is the byline text; `username` is the AO3
/// login used to fetch the works page.
struct AuthorRef: Hashable {
    let username: String
    let displayName: String
}

/// Lists an author's works (paginated, infinite-scroll), reusing the search
/// blurb parser. Tapping a work opens the reader via the shared destination.
struct AuthorWorksView: View {
    @Environment(\.ao3Client) private var client
    @Environment(\.modelContext) private var context
    @Environment(AuthState.self) private var auth
    @Query private var hiddenWorks: [HiddenWork]
    @Query private var blockedTerms: [BlockedTerm]
    @AppStorage(ContentControl.filterMatureKey) private var filterMature: Bool = true
    let author: AuthorRef

    @State private var works: [AO3WorkSummary] = []
    @State private var badges: [Int: ResultBadge] = [:]
    @State private var currentPage = 1
    @State private var totalPages = 1
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    /// A failed next page: shown under the works, which stay (#154).
    @State private var paging = LoadMoreState()
    /// The last load failed because the AO3 session expired (#131).
    @State private var sessionExpired = false
    @State private var isFollowingAuthor = false

    /// Opening a blocked author's page is asking for them, so only blocked
    /// tags apply here.
    private var visibleWorks: [AO3WorkSummary] {
        ContentFilter.apply(works, hiddenIds: HiddenWorkStore.ids(hiddenWorks), filterMature: filterMature,
                            blocklist: Blocklist(blockedTerms).lifting(tags: [String](), authors: [author.username, author.displayName]))
    }

    var body: some View {
        Group {
            if isLoading && works.isEmpty {
                VStack { Spacer(); ProgressView("Loading…"); Spacer() }
            } else if let errorMessage, works.isEmpty, sessionExpired, !auth.hasSession {
                SessionExpiredView(message: errorMessage)
            } else if let errorMessage, works.isEmpty {
                ContentUnavailableView {
                    Label("Couldn't load works", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again") { Task { await loadFirst() } }
                }
            } else if works.isEmpty {
                ContentUnavailableView("No works to show", systemImage: "person.slash",
                    description: Text("This author has no works published."))
            } else if visibleWorks.isEmpty {
                FilteredOutView(message: "Every work by this author so far is filtered out by your content settings.",
                                canLoadMore: currentPage < totalPages, isLoadingMore: isLoadingMore,
                                loadMoreError: paging.error,
                                sessionExpired: sessionExpired && !auth.hasSession, loadMore: loadMore)
            } else {
                List {
                    ForEach(visibleWorks) { work in
                        NavigationLink(value: work) { WorkRow(work: work, badge: badges[work.id]) }
                            // Infinite scroll: pull the next page as the last row
                            // appears (after a failure, the footer's Try Again does).
                            .onAppear {
                                if work.id == visibleWorks.last?.id, paging.error == nil {
                                    Task { await loadMore() }
                                }
                            }
                    }
                    LoadMoreFooter(isLoadingMore: isLoadingMore, error: paging.error,
                                   sessionExpired: sessionExpired && !auth.hasSession,
                                   stoppedOnHiddenPages: paging.stoppedOnHiddenPages, retry: loadMore)
                }
                .listStyle(.plain)
                .resultBadges(for: visibleWorks, into: $badges)
            }
        }
        .navigationTitle(author.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !author.username.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { followButton }
            }
        }
        .task { await loadFirst() }
        .onAppear {
            isFollowingAuthor = WorkPersistence.isAuthorFollowed(username: author.username, in: context)
        }
    }

    private var followButton: some View {
        Button {
            let newState = WorkPersistence.toggleFollowAuthor(
                username: author.username,
                displayName: author.displayName,
                seedWorkIds: works.map(\.id),
                into: context
            )
            withAnimation(.easeInOut(duration: 0.2)) { isFollowingAuthor = newState }
        } label: {
            Label(isFollowingAuthor ? "Following" : "Follow",
                  systemImage: isFollowingAuthor ? "person.fill.checkmark" : "person.badge.plus")
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel(isFollowingAuthor
                            ? "Unfollow \(author.displayName)"
                            : "Follow \(author.displayName)")
        // Voice Control: "Following", as shown, works as well as "Unfollow".
        .accessibilityInputLabels(isFollowingAuthor
                                  ? ["Unfollow \(author.displayName)", "Following", "Unfollow"]
                                  : ["Follow \(author.displayName)", "Follow"])
    }

    private func loadFirst() async {
        guard works.isEmpty else { return }  // don't refetch when returning from a work
        isLoading = true
        errorMessage = nil
        sessionExpired = false
        defer { isLoading = false }
        do {
            // A guest page while signed in leaves out restricted works.
            let result = try auth.check(await client.fetchAuthorWorks(username: author.username, page: 1))
            works = result.works
            currentPage = result.currentPage
            totalPages = result.totalPages
        } catch {
            sessionExpired = auth.explains(error)
            errorMessage = sessionExpired ? AuthState.message(for: error) : error.localizedDescription
        }
    }

    /// Loads the next page, and the ones after it while the content filter
    /// hides them entirely, since those add no row to scroll to (#155).
    private func loadMore() async {
        guard !isLoadingMore else { return }
        paging.resume()
        while await loadNextPage(), !Task.isCancelled {}
    }

    /// Returns true when the page landed fully hidden and the next one should load.
    private func loadNextPage() async -> Bool {
        guard !isLoadingMore, currentPage < totalPages else { return false }
        let generation = paging.begin()
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let result = try auth.check(await client.fetchAuthorWorks(username: author.username, page: currentPage + 1))
            let shown = visibleWorks.count
            let existing = Set(works.map(\.id))
            works.append(contentsOf: result.works.filter { !existing.contains($0.id) })
            currentPage = result.currentPage
            totalPages = result.totalPages
            return paging.landed(newRows: visibleWorks.count - shown, hasMore: currentPage < totalPages)
        } catch {
            sessionExpired = auth.explains(error)
            let message = sessionExpired ? AuthState.message(for: error) : "Couldn't load more works: \(error.localizedDescription)"
            if paging.fail(message, generation: generation) {
                UIAccessibility.post(notification: .announcement, argument: message)
            }
            return false
        }
    }
}

/// The "Authors" tab: the list of authors the user follows. Tapping one opens
/// their works; the background poller notifies when a followed author posts a
/// new work. Follows are added from an author's works page (the Follow button).
struct FollowedAuthorsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.undoToastHost) private var undoHost
    @Query(sort: [SortDescriptor<FollowedAuthor>(\.displayName, order: .forward)])
    private var allAuthors: [FollowedAuthor]
    /// Without an author unfollowed a moment ago, still behind its Undo toast (#169).
    private var authors: [FollowedAuthor] {
        allAuthors.filter { !UndoCenter.shared.isPending(UndoCenter.Key.author($0.username)) }
    }

    var body: some View {
        Group {
            if authors.isEmpty {
                ContentUnavailableView {
                    Label("No followed authors", systemImage: "person.2")
                } description: {
                    Text("Open an author's page — from a work's byline or “More by this author” — and tap Follow. New works they post will notify you here.")
                }
            } else {
                List {
                    ForEach(authors) { author in
                        NavigationLink(value: AuthorRef(username: author.username, displayName: author.displayName)) {
                            FollowedAuthorRow(author: author)
                        }
                        // A mouse can't swipe to delete (#189).
                        .contextMenu {
                            Button(role: .destructive) {
                                unfollow([author])
                            } label: {
                                Label("Unfollow", systemImage: "person.slash")
                            }
                        }
                    }
                    .onDelete(perform: unfollow(at:))
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Followed Authors")
        .navigationBarTitleDisplayMode(.large)
        .workAndAuthorDestinations()
    }

    /// Waits behind the Undo toast (#169): the follow's record holds the
    /// works already seen, which a fresh follow can't get back.
    private func unfollow(at offsets: IndexSet) {
        let shown = authors
        unfollow(offsets.filter { shown.indices.contains($0) }.map { shown[$0] })
    }

    private func unfollow(_ removed: [FollowedAuthor]) {
        guard let first = removed.first else { return }
        let message = removed.count == 1
            ? String(localized: "Unfollowed \(first.displayName)")
            : String(localized: "Unfollowed \(removed.count) authors")
        let context = context
        UndoCenter.shared.schedule(message,
                                   keys: Set(removed.map { UndoCenter.Key.author($0.username) }),
                                   host: undoHost) {
            for author in removed where !author.isDeleted && author.modelContext != nil {
                context.delete(author)
            }
            try? context.save()
            iCloudSyncManager.shared.queueBackup(context: context)
        }
    }
}

struct FollowedAuthorRow: View {
    let author: FollowedAuthor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(author.displayName).font(.headline)
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "person").font(.caption2)
                        .accessibilityHidden(true)
                    Text("Author").font(.caption)
                }
                .foregroundStyle(.secondary)
                if let status = author.checkStatus {
                    CheckStatusText(status: status)
                }
            }
        }
        .padding(.vertical, 4)
        .alignmentGuide(.listRowSeparatorLeading) { d in d[.leading] }
    }
}

extension View {
    /// Push destinations shared by every stack that can reach a work, an
    /// author or a series: a work summary (or a series' next work) opens the
    /// reader; an `AuthorRef` opens that author's works; a `SeriesRef` opens
    /// the series page; a `TagRef` (a work header's tag chip) opens that tag's
    /// works. Apply once per `NavigationStack` root.
    func workAndAuthorDestinations() -> some View {
        self
            .navigationDestination(for: AO3WorkSummary.self) { WorkDetailView(workId: $0.id) }
            .navigationDestination(for: AuthorRef.self) { AuthorWorksView(author: $0) }
            .navigationDestination(for: SeriesRef.self) { SeriesView(series: $0) }
            .navigationDestination(for: TagRef.self) { FandomWorksView(tag: $0) }
            .navigationDestination(for: SeriesWorkRef.self) { WorkDetailView(workId: $0.workId) }
    }
}
