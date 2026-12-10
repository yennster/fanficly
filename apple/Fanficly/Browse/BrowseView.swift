import SwiftUI
import SwiftData

struct BrowseView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \SavedFilter.savedAt, order: .reverse) private var allSavedFilters: [SavedFilter]
    /// Without a filter deleted a moment ago, still behind its Undo toast (#169).
    private var savedFilters: [SavedFilter] {
        allSavedFilters.filter { !UndoCenter.shared.isPending(UndoCenter.Key.filter($0.name)) }
    }

    var body: some View {
        List {
            if !savedFilters.isEmpty {
                Section("Saved filters") {
                    ForEach(savedFilters) { saved in
                        NavigationLink(value: saved) {
                            Label(saved.name, systemImage: "line.3.horizontal.decrease.circle")
                                .font(.body)
                        }
                        .swipeActions {
                            SavedFilterDeleteButton(saved: saved)
                        }
                        // A mouse can't swipe (#189).
                        .contextMenu {
                            SavedFilterDeleteButton(saved: saved)
                        }
                    }
                }
            }
            Section(savedFilters.isEmpty ? "" : "Categories") {
                ForEach(FandomCatalog.all) { category in
                    NavigationLink(value: category) {
                        Label(category.name, systemImage: category.symbol)
                            .font(.body)
                    }
                }
            }
        }
        .navigationTitle("Browse")
        .navigationDestination(for: FandomCategory.self) { category in
            CategoryFandomsView(category: category)
        }
        .navigationDestination(for: BrowseFandom.self) { fandom in
            FandomWorksView(fandom: fandom)
        }
        .navigationDestination(for: SavedFilter.self) { saved in
            FandomWorksView(savedFilter: saved)
        }
        .workAndAuthorDestinations()
    }
}

/// A saved filter's swipe Delete (Browse and the Filters sheet): deletes it
/// once its Undo toast closes (#169). Its own view so it reads the toast host
/// it sits in, the sheet's inside the Filters sheet. Browse used to skip
/// `queueBackup`, so the delete only reached the widgets and iCloud later.
struct SavedFilterDeleteButton: View {
    let saved: SavedFilter
    @Environment(\.modelContext) private var context
    @Environment(\.undoToastHost) private var undoHost

    var body: some View {
        Button(role: .destructive) {
            let saved = saved
            let context = context
            UndoCenter.shared.schedule(String(localized: "Deleted saved filter “\(saved.name)”"),
                                       keys: [UndoCenter.Key.filter(saved.name)],
                                       host: undoHost) {
                guard !saved.isDeleted, saved.modelContext != nil else { return }
                iCloudSyncManager.recordDeletion(.filter, key: saved.name)
                context.delete(saved)
                try? context.save()
                iCloudSyncManager.shared.queueBackup(context: context)
            }
        } label: { Label("Delete", systemImage: "trash") }
    }
}

/// Navigation value for a popular tag tapped in the Popular tab.
struct PopularTag: Hashable {
    enum Kind: String, CaseIterable, Identifiable, Hashable {
        case fandom, ship, character
        var id: String { rawValue }
        var title: String {
            switch self {
            case .fandom: "Fandoms"
            case .ship: "Ships"
            case .character: "Characters"
            }
        }
        var symbol: String {
            switch self {
            case .fandom: "books.vertical"
            case .ship: "heart"
            case .character: "person"
            }
        }
    }
    let kind: Kind
    let name: String
}

/// On-device cache for the live popular snapshot. Refreshed at most once a day
/// (the data is AO3's cumulative work counts, which barely move day to day), so
/// opening the Popular tab doesn't re-scrape AO3 every time. Falls back to the
/// curated `PopularTags` seed whenever there's no fresh snapshot.
enum PopularStore {
    private static let key = "popular.snapshot.v1"
    private static let maxAge: TimeInterval = 24 * 60 * 60
    /// When the last refresh started, so a failed one isn't retried on every
    /// visit (#196).
    static let attemptKey = "popular.lastAttemptAt"
    /// How long after a failed refresh the next one waits.
    static let retryAfterFailure: TimeInterval = 60 * 60

    static func cached() -> PopularSnapshot? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PopularSnapshot.self, from: data)
    }

    static func isStale(_ snapshot: PopularSnapshot?) -> Bool {
        guard let snapshot else { return true }
        return Date.now.timeIntervalSince(snapshot.fetchedAt) > maxAge
    }

    /// Returns a fresh snapshot, fetching + caching only when the cache is
    /// missing or older than a day. Never throws — keeps the existing cache on
    /// failure so the UI just keeps showing what it had (or the curated seed),
    /// and waits `retryAfterFailure` before the next try, so an AO3 outage
    /// doesn't re-crawl it on every visit (#196).
    @discardableResult
    static func refreshIfStale(client: any AO3ClientProtocol) async -> PopularSnapshot? {
        let current = cached()
        guard isStale(current) else { return current }
        let defaults = UserDefaults.standard
        if let attempted = defaults.object(forKey: attemptKey) as? Date,
           attempted <= .now, Date.now.timeIntervalSince(attempted) < retryAfterFailure {
            return current
        }
        defaults.set(Date.now, forKey: attemptKey)
        guard let fresh = try? await client.fetchPopularSnapshot() else {
            // Leaving the tab mid-crawl isn't a failure: try again next visit.
            if Task.isCancelled { defaults.removeObject(forKey: attemptKey) }
            return current
        }
        if let data = try? JSONEncoder().encode(fresh) {
            UserDefaults.standard.set(data, forKey: key)
        }
        return fresh
    }
}

/// The "Popular" tab: popular fandoms, ships, and characters. Pick a segment,
/// tap a tag, and see its works sorted by kudos. The lists are live — ranked
/// from AO3's work counts (`PopularStore`, cached ~daily) — and fall back to
/// the curated `PopularTags` seed when no snapshot is available yet.
struct PopularView: View {
    @Environment(\.ao3Client) private var client
    @State private var segment: PopularTag.Kind = .fandom
    @State private var snapshot: PopularSnapshot? = PopularStore.cached()

    private var names: [String] {
        let all: [String]
        switch segment {
        case .fandom:    all = live(snapshot?.fandoms, fallback: PopularTags.fandoms)
        case .ship:      all = live(snapshot?.ships, fallback: PopularTags.ships)
        case .character: all = live(snapshot?.characters, fallback: PopularTags.characters)
        }
        return Array(all.prefix(30))   // top 30 per segment
    }

    /// The live list when present and non-empty, otherwise the curated seed.
    private func live(_ list: [String]?, fallback: [String]) -> [String] {
        if let list, !list.isEmpty { return list }
        return fallback
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Category", selection: $segment) {
                ForEach(PopularTag.Kind.allCases) { kind in
                    Text(kind.title).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            List {
                ForEach(names, id: \.self) { name in
                    NavigationLink(value: PopularTag(kind: segment, name: name)) {
                        Label {
                            Text(displayName(name)).font(.body)
                        } icon: {
                            Image(systemName: segment == .fandom ? FandomCatalog.symbol(for: name) : segment.symbol)
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
        .navigationTitle("Popular")
        .navigationDestination(for: PopularTag.self) { tag in
            FandomWorksView(popular: tag)
        }
        .workAndAuthorDestinations()
        // Refresh in the background (≤ once/day); the curated/cached lists show
        // immediately and swap to live data when the fetch lands.
        .task {
            if let fresh = await PopularStore.refreshIfStale(client: client) {
                snapshot = fresh
            }
        }
    }

    /// Trim AO3's canonical disambiguation noise for display only — the search
    /// still uses the full canonical `name`. "Harry Potter - J. K. Rowling" →
    /// "Harry Potter"; "Castiel (Supernatural)" keeps its qualifier.
    private func displayName(_ name: String) -> String {
        if segment == .fandom {
            return name.components(separatedBy: " - ").first ?? name
        }
        return name
    }
}

struct CategoryFandomsView: View {
    @Environment(\.ao3Client) private var client
    let category: FandomCategory
    @State private var liveFandoms: [BrowseFandom] = []
    @State private var isLoading: Bool = false
    @State private var errorMessage: String?
    @State private var query: String = ""

    /// The source list: live data once loaded, otherwise the curated
    /// seed — but only as a fallback after the live fetch fails, never
    /// during loading (which would flash the short list then swap).
    private var source: [BrowseFandom] {
        if !liveFandoms.isEmpty { return liveFandoms }
        if errorMessage != nil { return category.fandoms }
        return []
    }

    private var displayed: [BrowseFandom] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return source }
        return source.filter {
            $0.displayName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        Group {
            if source.isEmpty && isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading fandoms…").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if let errorMessage {
                        Section {
                            Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                                .font(.caption)
                        }
                    }
                    Section {
                        ForEach(displayed) { fandom in
                            NavigationLink(value: fandom) {
                                Text(fandom.displayName).font(.body)
                            }
                        }
                    } header: {
                        Text(headerText).textCase(nil)
                    }
                }
            }
        }
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search fandoms")
        .task { await loadLive() }
    }

    private var headerText: String {
        if !liveFandoms.isEmpty {
            return "\(displayed.count) of \(liveFandoms.count) fandoms"
        }
        return "\(displayed.count) popular fandoms"
    }

    private func loadLive() async {
        guard liveFandoms.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            liveFandoms = try await client.fetchFandomsInCategory(categoryName: category.ao3CanonicalName)
        } catch let AO3Error.http(status) where status == 404 {
            errorMessage = "AO3 didn't recognise that category. Showing popular fandoms only."
        } catch {
            errorMessage = "Couldn't load the full list. \(error.localizedDescription) Showing popular fandoms only."
        }
    }
}

/// AO3 can't always sort a very large tag by kudos in time: it answers with
/// its 503 "Page Responding Too Slowly" page (or the request times out),
/// while the same works sorted by date updated, as Browse lists them, load.
/// So a first page sorted by a count that fails like that loads again by
/// date updated, and the screen says so (#247).
enum SlowSortFallback {
    static let notice = "AO3 was too slow to sort these by kudos, so they're sorted by date updated."

    /// The filters to try instead, or nil when the failure or the sort
    /// isn't one a date sort would get past.
    static func filters(for filters: AO3SearchFilters, after error: Error) -> AO3SearchFilters? {
        guard filters.sortColumn == .kudosCount, isSlowAnswer(error) else { return nil }
        var fallback = filters
        fallback.sortColumn = .revisedAt
        fallback.sortDirection = .desc
        return fallback
    }

    /// AO3 or Cloudflare gave up on the request (a 5xx), or it timed out.
    /// Not a rate limit, a sign-in or a block: another request can't help.
    static func isSlowAnswer(_ error: Error) -> Bool {
        switch error as? AO3Error {
        case .http(let status): (500...599).contains(status)
        case .network: true
        default: false
        }
    }
}

struct FandomWorksView: View {
    @Environment(\.ao3Client) private var client
    @Query private var hiddenWorks: [HiddenWork]
    @Query private var blockedTerms: [BlockedTerm]
    @AppStorage(ContentControl.filterMatureKey) private var filterMature: Bool = true
    let title: String
    @State private var works: [AO3WorkSummary] = []
    @State private var badges: [Int: ResultBadge] = [:]
    @State private var currentPage: Int = 1
    @State private var totalPages: Int = 1
    @State private var isLoading: Bool = false
    @State private var isLoadingMore: Bool = false
    @State private var errorMessage: String?
    /// A failed next page: shown under the works, which stay (#154).
    @State private var paging = LoadMoreState()
    @State private var filters: AO3SearchFilters
    /// The filters `works` came from. After a failed re-filter the header
    /// rolls back to these, and Try Again re-applies `failedFilters`.
    @State private var loadedFilters: AO3SearchFilters?
    @State private var failedFilters: AO3SearchFilters?
    /// Set when AO3 was too slow to sort the first page by kudos and the
    /// screen loaded it by date updated instead (#247).
    @State private var sortFallbackNotice: String?
    @State private var showingFilters = false
    /// The tag this screen is about (a fandom, ship or character); the title
    /// says it, so it has no removable chip.
    private let subject: String?

    init(filters: AO3SearchFilters, title: String, subject: String? = nil) {
        self.title = title
        self.subject = subject
        _filters = State(initialValue: filters)
    }

    init(fandom: BrowseFandom) {
        var initial = AO3SearchFilters()
        initial.fandomNames = [fandom.canonicalName]
        initial.sortColumn = .revisedAt
        initial.sortDirection = .desc
        self.init(filters: initial, title: fandom.displayName, subject: fandom.canonicalName)
    }

    /// Applies a fandom-agnostic saved filter from the Browse landing page.
    init(savedFilter: SavedFilter) {
        let saved = AO3SearchFilters.from(savedJSON: savedFilter.filtersJSON) ?? AO3SearchFilters()
        let initial = AO3SearchFilters().applyingSaved(saved)
        self.init(filters: initial, title: savedFilter.name)
    }

    /// A popular tag (fandom / ship / character), sorted by kudos so the
    /// most-loved works surface first.
    init(popular tag: PopularTag) {
        var initial = AO3SearchFilters()
        switch tag.kind {
        case .fandom:    initial.fandomNames = [tag.name]
        case .ship:      initial.relationshipNames = [tag.name]
        case .character: initial.characterNames = [tag.name]
        }
        initial.sortColumn = .kudosCount
        initial.sortDirection = .desc
        self.init(filters: initial, title: tag.name, subject: tag.name)
    }

    /// A tag chip tapped in a work's header: that tag's works, by kudos.
    init(tag: TagRef) {
        self.init(filters: tag.filters, title: tag.name, subject: tag.name)
    }

    /// Works minus hidden ones, blocked tags and authors (except the ones
    /// being browsed) and (optionally) Mature/Explicit-rated ones.
    private var visibleWorks: [AO3WorkSummary] {
        ContentFilter.apply(works, hiddenIds: HiddenWorkStore.ids(hiddenWorks), filterMature: filterMature,
                            blocklist: Blocklist(blockedTerms).lifting(filters))
    }

    var body: some View {
        Group {
            if isLoading && works.isEmpty {
                VStack { Spacer(); ProgressView("Loading…"); Spacer() }
            } else if let errorMessage, works.isEmpty {
                ContentUnavailableView {
                    Label("Couldn't load works", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again") { Task { await reload() } }
                }
            } else if works.isEmpty {
                // The chips say which filters left nothing, and remove them.
                VStack(spacing: 0) {
                    activeFilterSummary
                        .padding(.horizontal)
                    ContentUnavailableView("No works found", systemImage: "magnifyingglass",
                        description: Text(filterChips.isEmpty
                                          ? "Try adjusting your filters or search terms."
                                          : "Try removing a filter."))
                        .scrollsWhenShort()
                }
            } else if visibleWorks.isEmpty {
                VStack(spacing: 0) {
                    activeFilterSummary
                        .padding(.horizontal)
                    // Only a re-filter fails with works loaded.
                    if let errorMessage {
                        refilterFailedBanner(errorMessage)
                            .padding()
                    }
                    FilteredOutView(message: "Every match so far is hidden or filtered out by your content settings.",
                                    canLoadMore: currentPage < totalPages, isLoadingMore: isLoadingMore,
                                    loadMoreError: paging.error, loadMore: loadMore)
                }
            } else {
                List {
                    // Only a re-filter fails with works showing.
                    if let errorMessage {
                        Section { refilterFailedBanner(errorMessage) }
                    } else if let sortFallbackNotice {
                        Section {
                            Label(sortFallbackNotice, systemImage: "clock.arrow.circlepath")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Section {
                        ForEach(visibleWorks) { work in
                            NavigationLink(value: work) { WorkRow(work: work, badge: badges[work.id]) }
                                // Infinite scroll: when the last loaded row comes
                                // into view, pull the next page automatically
                                // (after a failure, the footer's Try Again does).
                                .onAppear {
                                    if work.id == visibleWorks.last?.id, paging.error == nil {
                                        Task { await loadMore() }
                                    }
                                }
                        }
                        LoadMoreFooter(isLoadingMore: isLoadingMore, error: paging.error,
                                       stoppedOnHiddenPages: paging.stoppedOnHiddenPages, retry: loadMore)
                    } header: {
                        activeFilterSummary
                    }
                }
                .listStyle(.plain)
                .resultBadges(for: visibleWorks, into: $badges)
            }
        }
        // When re-filtering with results already showing, dim + spin so it's
        // clear the search is running (filter changes resolve tags + refetch,
        // which takes a moment).
        .overlay {
            if isLoading && !works.isEmpty {
                ZStack {
                    Color(.systemBackground).opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Applying filters…").font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showingFilters = true
                } label: {
                    Image(systemName: activeFilterCount > 0
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                }
                // One re-filter at a time: a second one's result could be
                // undone by the first one failing.
                .disabled(isLoading)
                .accessibilityLabel("Filters")
                .accessibilityInputLabels(["Filters", "Filter"])
                .accessibilityValue(activeFilterCount > 0 ? "\(activeFilterCount) active" : "None")
            }
        }
        .sheet(isPresented: $showingFilters) {
            WorkFilterSheet(filters: $filters) {
                Task { await applyFilters() }
            }
        }
        .task { await loadFirst() }
    }

    /// A re-filter failed: the list and its chips are still the previous
    /// filters', so say so, and offer the new filters again (#154).
    private func refilterFailedBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(failedFilters != nil
                  ? "Couldn't apply your filters. Showing results for the previous ones."
                  : "Couldn't refresh these results.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Try Again") {
                if let failedFilters { filters = failedFilters }
                Task { await reload() }
            }
            .buttonStyle(.borderless)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
    }

    /// The sort, then every active filter as a removable chip, built like
    /// Search's so a saved filter's fields all show and read the same (#157).
    /// The sort chip opens the filter dialog; a filter chip removes itself
    /// and loads again. The screen's subject is its title, so it has no chip.
    private var activeFilterSummary: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    showingFilters = true
                } label: {
                    HStack(spacing: 4) {
                        Text(sortLabel)
                        Image(systemName: "slider.horizontal.3")
                            .accessibilityHidden(true)
                    }
                    .font(.caption)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.5)))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Sorted by \(filters.sortColumn.displayName), \(filters.sortDirection == .asc ? "ascending" : "descending"). Filters")
                // Voice Control: the button shows the sort, so that name works too.
                .accessibilityInputLabels(["Sort", sortLabel, "Sorted by"])
                .accessibilityHint("Opens filter options.")
                ForEach(filterChips) { chip in
                    Button {
                        // Busy at once, so a second tap can't start a
                        // re-filter that overlaps this one.
                        guard !isLoading else { return }
                        isLoading = true
                        chip.remove(&filters)
                        Task { await applyFilters() }
                    } label: {
                        ChipView(text: chip.label, kind: chip.kind, removable: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove filter: \(chip.label)")
                    .accessibilityInputLabels([chip.label, "Remove \(chip.label)", "Remove filter \(chip.label)"])
                    .accessibilityHint("Removes this filter and searches again.")
                }
            }
            .padding(.vertical, 2)
        }
        .textCase(nil)
        .disabled(isLoading)
    }

    private var sortLabel: String {
        "\(filters.sortColumn.displayName) \(filters.sortDirection == .asc ? "↑" : "↓")"
    }

    private var filterChips: [FilterChip] {
        FilterChip.all(in: filters, subject: subject)
    }

    private var activeFilterCount: Int { filterChips.count }

    /// Resolve user-typed tags to AO3's canonical names, then search.
    private func applyFilters() async {
        isLoading = true
        errorMessage = nil
        // The fandom is already an AO3-canonical name (picked from the live
        // fandom list), so skip resolving it — fewer throttled round-trips.
        filters = await TagResolver.resolve(filters, using: client, resolveFandoms: false)
        // Filters changed: force a page-1 refetch even though `works` is
        // populated (loadFirst would no-op). `reload` swaps in the new results
        // only once they arrive, so the old list stays visible (dimmed by the
        // overlay) during the fetch.
        await reload()
    }

    /// Initial load driven by `.task`. Navigating into a work and back makes
    /// SwiftUI re-run the `.task`, so guard against re-fetching: a blind reload
    /// would reset `works`/`currentPage`/`totalPages` to page 1, and because the
    /// already-mounted first-page rows keep their identities, the last row's
    /// `.onAppear` never re-fires — leaving infinite scroll permanently stuck on
    /// page 1. Re-filtering still refetches unconditionally via `reload`.
    private func loadFirst() async {
        guard works.isEmpty else { return }
        await reload()
    }

    /// Unconditional page-1 fetch, used on first appearance and after the user
    /// changes the active filters.
    private func reload() async {
        isLoading = true
        errorMessage = nil
        failedFilters = nil
        defer { isLoading = false }
        sortFallbackNotice = nil
        var requested = filters
        do {
            let result: AO3SearchResults
            do {
                result = try await client.search(filters: requested, page: 1)
            } catch {
                // AO3 times out sorting a huge tag (Harry Potter, the MCU)
                // by kudos, while the same works by date updated load (#247).
                // On the first load only, so a sort the reader picked in
                // Filters is never swapped behind their back.
                guard loadedFilters == nil, !Task.isCancelled,
                      let fallback = SlowSortFallback.filters(for: requested, after: error) else { throw error }
                // The chips switch only once it loads, so Try Again after a
                // failed fallback still asks for kudos first.
                result = try await client.search(filters: fallback, page: 1)
                requested = fallback
                filters = fallback
                sortFallbackNotice = SlowSortFallback.notice
            }
            // A next page of the old list still in flight must not land in
            // this one. (Restarting only now lets it land if this fails.)
            paging.restart()
            works = result.works
            currentPage = result.currentPage
            totalPages = result.totalPages
            loadedFilters = requested
        } catch {
            errorMessage = error.localizedDescription
            // Re-filtering with works showing: keep them, put the chips back
            // to the filters they came from, and say so (#154).
            if !works.isEmpty, let loadedFilters, loadedFilters != requested {
                failedFilters = requested
                filters = loadedFilters
            }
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
        // Re-entrancy / bounds guard: onAppear can fire repeatedly, and there's
        // no page beyond totalPages.
        guard !isLoadingMore, currentPage < totalPages, let loadedFilters else { return false }
        let generation = paging.begin()
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let result = try await client.search(filters: loadedFilters, page: currentPage + 1)
            guard paging.isCurrent(generation) else { return false }  // re-filtered meanwhile
            let shown = visibleWorks.count
            let existing = Set(works.map(\.id))
            works.append(contentsOf: result.works.filter { !existing.contains($0.id) })
            currentPage = result.currentPage
            totalPages = result.totalPages
            return paging.landed(newRows: visibleWorks.count - shown, hasMore: currentPage < totalPages)
        } catch {
            let message = "Couldn't load more works: \(error.localizedDescription)"
            if paging.fail(message, generation: generation) {
                UIAccessibility.post(notification: .announcement, argument: message)
            }
            return false
        }
    }
}

/// Navigation value for a series, pushed from the "Part N of …" link in a
/// work's header (`WorkHeaderMetadata`).
struct SeriesRef: Hashable {
    let id: Int
    let title: String
}

/// Navigation value for a tag chip in a work's header (`WorkHeaderMetadata`):
/// opens the works with that tag, most-kudosed first (#190, as on Windows).
struct TagRef: Hashable {
    let name: String
    let kind: ChipKind

    /// The search for this tag: fandoms, ships, characters and freeforms use
    /// their own field; warnings and categories are tags too, and AO3 matches
    /// `other_tag_names` against every tag type.
    var filters: AO3SearchFilters {
        var filters = AO3SearchFilters()
        switch kind {
        case .fandom:       filters.fandomNames = [name]
        case .relationship: filters.relationshipNames = [name]
        case .character:    filters.characterNames = [name]
        case .tag:          filters.freeformNames = [name]
        case .rating, .warning, .category: filters.otherTagNames = [name]
        }
        filters.sortColumn = .kudosCount
        filters.sortDirection = .desc
        return filters
    }
}

/// Navigation value for the work after this one in a series. Only its id is
/// known from the work page, so it opens the live reader by id.
struct SeriesWorkRef: Hashable {
    let workId: Int
}

/// A series page: title, creator, description and its works in series order
/// (paginated, infinite-scroll), from `AO3Client.fetchSeries`.
struct SeriesView: View {
    @Environment(\.ao3Client) private var client
    @Query private var hiddenWorks: [HiddenWork]
    @Query private var blockedTerms: [BlockedTerm]
    @AppStorage(ContentControl.filterMatureKey) private var filterMature: Bool = true
    let series: SeriesRef

    @State private var info: AO3Series?
    @State private var works: [AO3WorkSummary] = []
    @State private var currentPage = 1
    @State private var totalPages = 1
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    /// A failed next page, and runs of pages the content filter hides (#155).
    @State private var paging = LoadMoreState()

    /// Opening a series is asking for its creators, like an author's page, so
    /// blocking them doesn't empty it; blocked tags still apply.
    private var visibleWorks: [AO3WorkSummary] {
        let creators = [info?.creatorUsername ?? ""]
            + (info?.creator ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return ContentFilter.apply(works, hiddenIds: HiddenWorkStore.ids(hiddenWorks), filterMature: filterMature,
                                   blocklist: Blocklist(blockedTerms).lifting(tags: [String](), authors: creators))
    }

    var body: some View {
        Group {
            if isLoading && info == nil {
                VStack { Spacer(); ProgressView("Loading…"); Spacer() }
            } else if let errorMessage, info == nil {
                ContentUnavailableView {
                    Label("Couldn't load series", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try Again") { Task { await loadFirst() } }
                }
            } else {
                List {
                    if let info { header(info) }
                    Section {
                        if works.isEmpty {
                            Text("This series has no works you can open.")
                                .foregroundStyle(.secondary)
                        } else if visibleWorks.isEmpty {
                            Text(currentPage < totalPages
                                 ? "Every work loaded so far is filtered out by your content settings."
                                 : "Every work in this series is filtered out by your content settings.")
                                .foregroundStyle(.secondary)
                            // No row to scroll to, and the footer offers nothing
                            // if the run was cut short (#155).
                            if currentPage < totalPages, !isLoadingMore, paging.error == nil, !paging.stoppedOnHiddenPages {
                                Button("Load more works") { Task { await loadMore() } }
                                    .buttonStyle(.borderless)
                            }
                        }
                        ForEach(visibleWorks) { work in
                            NavigationLink(value: work) { WorkRow(work: work) }
                                .onAppear {
                                    if work.id == visibleWorks.last?.id, paging.error == nil {
                                        Task { await loadMore() }
                                    }
                                }
                        }
                        LoadMoreFooter(isLoadingMore: isLoadingMore, error: paging.error,
                                       stoppedOnHiddenPages: paging.stoppedOnHiddenPages, retry: loadMore)
                    } header: {
                        Text("Works in order")
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle(info.map { $0.title.isEmpty ? series.title : $0.title } ?? series.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadFirst() }
    }

    @ViewBuilder
    private func header(_ info: AO3Series) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(info.title.isEmpty ? series.title : info.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if !info.creator.isEmpty {
                    if info.creatorUsername.isEmpty {
                        Text("by \(info.creator)").foregroundStyle(.secondary)
                    } else {
                        NavigationLink(value: AuthorRef(username: info.creatorUsername, displayName: info.creator)) {
                            Text("by \(info.creator)").foregroundStyle(Color.accentColor)
                        }
                        // Plain, so only the byline (not the whole row) opens the author.
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows this author's other works.")
                    }
                }
                Text(statsText(info))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !info.descriptionHTML.isEmpty {
                    HTMLText(html: info.descriptionHTML)
                        .font(.callout)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func statsText(_ info: AO3Series) -> String {
        let count = info.workCount ?? works.count
        let worksText = "\(count) work\(count == 1 ? "" : "s")"
        return info.isComplete ? "\(worksText) · complete" : "\(worksText) · in progress"
    }

    private func loadFirst() async {
        guard info == nil else { return }  // don't refetch when returning from a work
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let result = try await client.fetchSeries(id: series.id, page: 1)
            info = result
            works = result.works
            currentPage = result.currentPage
            totalPages = result.totalPages
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        isLoading = false
        // Infinite scroll loads from the last visible row, which a page of
        // only hidden or filtered-out works doesn't have.
        // Unstructured, so leaving the view doesn't cut the run short.
        if visibleWorks.isEmpty { Task { await loadMore() } }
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
            let next = currentPage + 1
            let result = try await client.fetchSeries(id: series.id, page: next)
            let shown = visibleWorks.count
            let existing = Set(works.map(\.id))
            works.append(contentsOf: result.works.filter { !existing.contains($0.id) })
            // Never step backwards if AO3's pagination markup didn't parse.
            currentPage = max(result.currentPage, next)
            totalPages = result.totalPages
            return paging.landed(newRows: visibleWorks.count - shown, hasMore: currentPage < totalPages)
        } catch {
            guard !Task.isCancelled else { return false }
            paging.fail("Couldn't load more works: \(error.localizedDescription)", generation: generation)
            return false
        }
    }
}

#Preview {
    NavigationStack { BrowseView() }
        .environment(\.ao3Client, MockAO3Client())
}
