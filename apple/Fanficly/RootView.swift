import SwiftUI
import StoreKit
import AppIntents
import CoreSpotlight
import SwiftData
import UniformTypeIdentifiers
import UIKit // UIAccessibility announcements (ImportOverlay)

struct PinnedFolderRoute: Hashable, Sendable {
    let folderName: String
}

struct FolderRouteDetailLoader: View {
    let folderName: String
    @Query private var folders: [CustomFolder]
    /// The folder once found, so renaming it on its screen (#191) doesn't
    /// turn the screen into Folder Not Found.
    @State private var found: CustomFolder?
    
    init(folderName: String) {
        self.folderName = folderName
        let pred = #Predicate<CustomFolder> { $0.name == folderName }
        _folders = Query(filter: pred)
    }
    
    var body: some View {
        let kept = found.flatMap { $0.modelContext != nil && !$0.isDeleted ? $0 : nil }
        if let folder = kept ?? folders.first {
            FolderDetailView(folder: folder, initialSearchText: "")
                .onAppear { found = folder }
        } else {
            ContentUnavailableView("Folder Not Found", systemImage: "folder.badge.questionmark", description: Text("The folder '\(folderName)' could not be found."))
        }
    }
}

struct RootView: View {
    // Start with no selection so the app opens on the sidebar menu
    // (on iPhone) rather than pushing straight into Search.
    @AppStorage("app.selectedTabRaw") private var selectedTabRaw: String = "search"
    @Environment(\.modelContext) private var context
    @Environment(\.ao3Client) private var client
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.requestReview) private var requestReview
    @AppStorage(ContentControl.ageConfirmedKey) private var ageConfirmed: Bool = false
    /// Settings → Reading Stats. Off, the Stats tab leaves the sidebar.
    @AppStorage(ReadingStatsSetting.storageKey) private var readingStatsEnabled = true
    
    @State private var importingWorkId: Int? = nil
    @State private var showNotAWorkLink = false
    @State private var compactSelection: SidebarItem?
    @State private var detailPath = NavigationPath()
    @State private var pendingResumeRoute: ResumeWorkRoute?
    @State private var pendingFolderRoute: PinnedFolderRoute?
    @State private var pendingNotificationRoute: NotificationRoute?
    /// Links, opened files, shares, notification taps and shortcuts that
    /// arrived while the 17+ gate was up; they run once it's confirmed (#203).
    @State private var afterAgeGate: [@MainActor () -> Void] = []

    @AppStorage("app.zoomScale") private var zoomScale: Double = 1.0
    /// A fanficly.app link opened the app this launch, so the App Clip's
    /// handoff doesn't replace it (#292).
    @State private var linkOpenedThisLaunch = false
    /// Set by the reader for its full screen (see StatusBarVisibility): it
    /// hides the status bar and closes the sidebar, button and all.
    @State private var statusBar = StatusBarVisibility()
    /// What the Search, Bookmarks, Marked for Later and AO3 History tabs keep
    /// while another tab is showing (#170): their views are rebuilt on every
    /// switch, so their search and lists live here, one per window.
    @State private var tabState = TabState()
    @Environment(AuthState.self) private var auth
    /// The split view's columns. The reader's full screen closes an open
    /// sidebar, as Apple Books leaves nothing but the page, and puts it
    /// back as it was when the controls return (`sidebarBeforeFullScreen`).
    @State private var columnVisibility: NavigationSplitViewVisibility = .automatic
    @State private var sidebarBeforeFullScreen: NavigationSplitViewVisibility?
    /// When the reader last went full screen, or the window changed size or
    /// size class during it: the split view opening the sidebar within a
    /// second of that is answering the sidebar button full screen removes,
    /// not the reader (#446; see innerBody).
    @State private var sidebarGuardStartedAt: ContinuousClock.Instant?
    /// What's New after an update (#422).
    @State private var whatsNewRelease: WhatsNewRelease?
    @State private var showWhatsNewHistory = false
    /// A link, file, Spotlight result, notification or shortcut opened
    /// something this launch, so What's New waits for the next one.
    @State private var openedContentThisLaunch = false

    var body: some View {
        let scale = CGFloat(UIZoom.clamped(zoomScale))
        GeometryReader { geo in
            innerBody
                .environment(statusBar)
                .environment(tabState)
                // Kept results and lists are the old account's (#159, #170).
                .onChange(of: auth.username) { _, _ in tabState.accountChanged() }
                // A fold or rotation during full screen can leave the
                // sidebar collapsed with no button again (#446).
                .onChange(of: geo.size) { _, _ in
                    if statusBar.hidden { sidebarGuardStartedAt = .now }
                }
                .frame(width: geo.size.width / scale, height: geo.size.height / scale)
                .scaleEffect(scale, anchor: .topLeading)
        }
        .background {
            // The menus (FanficlyApp) show ⌘= / ⌘− (Reader: text size),
            // ⇧⌘+ / ⇧⌘− and ⌘0 (View: interface zoom). A menu item takes one
            // shortcut, so the other spellings of the zoom keys stay here:
            // ⇧⌘= for layouts where + needs no Shift, and ⇧⌘_ for Shift held
            // on the minus key.
            Group {
                Button(action: { zoom(in: true) }) { EmptyView() }
                    .keyboardShortcut("=", modifiers: [.command, .shift])
                Button(action: { zoom(in: false) }) { EmptyView() }
                    .keyboardShortcut("_", modifiers: [.command, .shift])
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
        .statusBarHidden(statusBar.hidden)
    }

    /// Closes the sidebar for the reader's full screen and puts it back
    /// after (see `innerBody`).
    private func fitSidebarToFullScreen() {
        // Compact, there's no sidebar beside the reader: what was saved waits
        // for regular width, and the reader holds its page as usual.
        // (Each write checks first: an @Observable property notifies its
        // readers, the reader among them, even when set to the same value.)
        guard horizontalSizeClass == .regular else {
            if statusBar.sidebarClosed { statusBar.sidebarClosed = false }
            return
        }
        if statusBar.hidden {
            if sidebarBeforeFullScreen == nil {
                guard columnVisibility != .detailOnly else { return }
                sidebarBeforeFullScreen = columnVisibility
            }
            if !statusBar.sidebarClosed { statusBar.sidebarClosed = true }
            columnVisibility = .detailOnly
        } else if let before = sidebarBeforeFullScreen {
            sidebarBeforeFullScreen = nil
            statusBar.sidebarClosed = false
            columnVisibility = before
        }
    }

    @ViewBuilder
    private var mainSplitView: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: sidebarSelection) {
                Section {
                    ForEach(SidebarItem.shown(readingStatsEnabled: readingStatsEnabled)) { item in
                        NavigationLink(value: item) {
                            Label(item.title, systemImage: item.systemImage)
                        }
                        .help("Go to \(item.title)")
                        .hoverEffect(.highlight)
                    }
                }
            }
            .navigationTitle("Fanficly")
            .navigationBarTitleDisplayMode(.large)
            // The reader's full screen leaves nothing but the page, so the
            // split view's sidebar button (the round one floating in the top
            // corner on iPad, an unfolded iPhone Duo and the Mac) goes too.
            // It belongs to the split view, so only the sidebar column can
            // remove it: the reader asking from the detail stack did nothing.
            // StatusBarVisibility.hidden is the reader's full screen, which
            // also closes the sidebar (see innerBody).
            .toolbar(removing: statusBar.hidden ? .sidebarToggle : nil)
        } detail: {
            NavigationStack(path: $detailPath) {
                Group {
                    switch selectedDetailItem {
                    case .search: SearchView()
                    case .browse: BrowseView()
                    case .popular: PopularView()
                    case .library: LibraryView()
                    case .stats: StatsView()
                    case .recentlyViewed: RecentlyViewedView()
                    case .authors: FollowedAuthorsView()
                    case .bookmarks: BookmarksView()
                    case .markedForLater: ReadingListView(list: .markedForLater)
                    case .ao3History: ReadingListView(list: .history)
                    case .subscriptions: SubscriptionsView()
                    case .settings: SettingsView()
                    }
                }
                .navigationDestination(for: ResumeWorkRoute.self) { route in
                    Group {
                        if let savedWork = savedWork(with: route.workId) {
                            SavedWorkReader(work: savedWork)
                        } else {
                            WorkDetailView(workId: route.workId)
                        }
                    }
                    // A widget tap can replace one route with another in the
                    // same slot; without this SwiftUI keeps the old reader (and
                    // its loaded work) and just hands it the new route.
                    .id(route)
                }
                .navigationDestination(for: PinnedFolderRoute.self) { route in
                    FolderRouteDetailLoader(folderName: route.folderName)
                }
                .navigationDestination(for: NotificationRoute.self) { route in
                    Group {
                        switch route {
                        // Always the live work, even when it's saved: a downloaded
                        // copy doesn't have the chapter the alert is about.
                        // Reading position is keyed by work id, so it still resumes.
                        case .newChapters(let workId), .newWork(let workId):
                            WorkDetailView(workId: workId)
                        case .newWorks(let author):
                            AuthorWorksView(author: author)
                        case .searchMatch(let workId):
                            WorkDetailView(workId: workId)
                                .onAppear { SavedSearchAlerts.markWorkSeen(workId, context: context) }
                        case .savedSearch(let name, let prompt):
                            FandomWorksView(filters: SavedSearchAlerts.filters(prompt: prompt), title: name)
                                .onAppear { SavedSearchAlerts.markSeen(named: name, context: context) }
                        }
                    }
                    // A tap can replace one route with another in the same slot;
                    // without this SwiftUI keeps the old screen (and its loaded
                    // work) and just hands it the new route.
                    .id(route)
                }
                // Performs the widget-resume push for a tap from the iPhone
                // sidebar menu. Driven by state instead of an imperative append
                // so it runs once this stack's content is actually mounted: in
                // compact width the detail column doesn't exist until the split
                // view navigates to it, and pushing in the same frame as the tab
                // switch trips SwiftUI's "NavigationRequestObserver tried to
                // update multiple times per frame" warning (and can silently
                // drop the push). It only runs while this root content is
                // showing, never under a pushed screen — `openResumeRoute`
                // assigns the path directly when a tab is already on screen.
                .task(id: pendingResumeRoute) {
                    guard let route = pendingResumeRoute else { return }
                    pendingResumeRoute = nil
                    detailPath = NavigationPath([route])
                }
                .task(id: pendingFolderRoute) {
                    guard let route = pendingFolderRoute else { return }
                    pendingFolderRoute = nil
                    detailPath = NavigationPath([route])
                }
                .task(id: pendingNotificationRoute) {
                    guard let route = pendingNotificationRoute else { return }
                    pendingNotificationRoute = nil
                    detailPath = NavigationPath([route])
                }
            }
        }
    }

    @ViewBuilder
    private var innerBody: some View {
        mainSplitView
            .task {
                if FanficlyApp.isDemoMode { DemoSeed.seed(into: context) }
            }
            // Becoming compact (closing an iPhone Duo, rotating a Pro Max back
            // to portrait, an iPad Split View resize) keeps you where you
            // were: the tab on screen stays open with its navigation stack.
            // This used to reset to the sidebar, so every fold dropped you
            // out of the story you were reading. Only a fresh launch starts
            // on the sidebar.
            .onChange(of: horizontalSizeClass) { _, newSizeClass in
                if newSizeClass == .compact {
                    compactSelection = SidebarItem(rawValue: selectedTabRaw) ?? .search
                }
            }
            // The reader's full screen closes the sidebar where one shows
            // beside it (iPad, an unfolded iPhone Duo, the Mac), as Apple
            // Books does, and opens it again with the controls. Only in
            // regular width: compact, the split view is a stack, and changing
            // its columns there could move you to the sidebar menu.
            // A fold or Split View resize during full screen closes it on
            // becoming regular, or puts it back once regular again.
            .onChange(of: statusBar.hidden) { _, hidden in
                sidebarGuardStartedAt = hidden ? .now : nil
                fitSidebarToFullScreen()
            }
            .onChange(of: horizontalSizeClass) { _, _ in
                if statusBar.hidden { sidebarGuardStartedAt = .now }
                fitSidebarToFullScreen()
            }
            // Full screen removes the sidebar button (mainSplitView), and a
            // split view whose collapsed sidebar has no button left to bring
            // it back opens it, in the same update: over the page on an
            // unfolded iPhone Duo held upright, every time (#446). That's
            // after an overlay sidebar was closed with a tap beside it, which
            // leaves it collapsed (.detailOnly) rather than closed by us.
            // Closed again at once, so full screen leaves only the page.
            // Opened or closed some other way during full screen (View →
            // Show Sidebar, ⌃⌘S, not within a second of the tap, a fold or
            // a rotation): that's the reader's choice, kept.
            .onChange(of: columnVisibility) { _, visibility in
                guard visibility != .detailOnly else { return }
                if horizontalSizeClass == .regular, let started = sidebarGuardStartedAt,
                   ContinuousClock.now - started < .seconds(1) {
                    columnVisibility = .detailOnly
                    return
                }
                guard statusBar.sidebarClosed else { return }
                sidebarBeforeFullScreen = nil
                statusBar.sidebarClosed = false
            }
            // Reading Stats turned off (here, or before this launch) while
            // Stats is the stored tab: Library takes its place, so turning
            // it back on doesn't jump to Stats (Windows' Select does the same).
            .onAppear { leaveHiddenTab() }
            .onChange(of: readingStatsEnabled) { _, _ in leaveHiddenTab() }
            .onChange(of: selectedTabRaw) { _, raw in
                guard horizontalSizeClass == .compact,
                      let item = SidebarItem(rawValue: raw),
                      compactSelection != item else { return }
                compactSelection = item
            }
            // 17+ confirmation on first launch (UGC safeguard). Skipped in demo
            // mode so screenshot automation isn't blocked.
            .fullScreenCover(isPresented: .constant(!ageConfirmed && !FanficlyApp.isDemoMode)) {
                AgeGateView()
            }
            // Nothing behind the cover runs before the 17+ confirmation:
            // a shared link, opened EPUB, notification tap or shortcut waits
            // for it (#203), then runs in the order it arrived.
            .onChange(of: ageConfirmed) { _, confirmed in
                guard confirmed else { return }
                let actions = afterAgeGate
                afterAgeGate = []
                guard !actions.isEmpty else { return }
                // One hop later, so a route's push doesn't land in the same
                // update that dismisses the cover (SwiftUI can drop it).
                Task { @MainActor in actions.forEach { $0() } }
            }
            .onOpenURL { url in
                openedContentThisLaunch = true
                runAfterAgeGate { handleIncomingURL(url) }
            }
            // A tapped Spotlight result (`work-<id>`, from
            // `WorkPersistence.indexWork`) opens the work like a widget tap.
            .onContinueUserActivity(CSSearchableItemActionType) { activity in
                guard let identifier = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String,
                      let workId = WorkPersistence.workId(fromSpotlightIdentifier: identifier) else { return }
                openedContentThisLaunch = true
                runAfterAgeGate { openResumeRoute(ResumeWorkRoute(workId: workId, anchor: nil)) }
            }
            // A fanficly.app work link (#292), as a universal link: the link the
            // App Clip opens when the app isn't installed opens the app when
            // it is, at the link's chapter if it names one.
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                guard let url = activity.webpageURL, let link = WorkLink(url: url) else { return }
                openedContentThisLaunch = true
                // The link the reader just tapped wins over the clip's handoff.
                linkOpenedThisLaunch = true
                _ = ClipHandoff.take()
                runAfterAgeGate { openResumeRoute(ResumeWorkRoute(workId: link.workId, anchor: link.anchor)) }
            }
            // The work last opened in the App Clip, once, on the first launch
            // after it (the app group outlives the clip into the installed
            // app). Its place comes with it through `WidgetProgressStore`.
            // A second's wait lets a universal link that launched the app
            // arrive first, and the handoff steps aside for any link that
            // arrived before it runs (it may wait behind the 17+ cover).
            .task {
                guard !FanficlyApp.isDemoMode, !FanficlyApp.isTestMode else { return }
                try? await Task.sleep(for: .seconds(1))
                guard !linkOpenedThisLaunch, let workId = ClipHandoff.take() else { return }
                runAfterAgeGate {
                    guard !linkOpenedThisLaunch else { return }
                    openResumeRoute(ResumeWorkRoute(workId: workId, anchor: nil))
                }
            }
            // What's New (#422), once, the first launch after an update. A
            // fresh install only notes the newest release as seen (the 17+
            // confirmation wasn't given before this launch), and a launch
            // that opened a story, a link, a file or a search waits for the
            // next plain launch. The wait lets a widget, notification, link
            // or the clip's handoff land first. The release counts as seen
            // only once the sheet is on screen, so one that couldn't present
            // (another alert was up) shows next time.
            .task {
                // -demoWhatsNew (UI tests' screenshots only): the newest entry,
                // drafted or not, with nothing recorded as seen.
                if FanficlyApp.isDemoMode, ProcessInfo.processInfo.arguments.contains("-demoWhatsNew") {
                    try? await Task.sleep(for: .seconds(1))
                    whatsNewRelease = WhatsNew.allReleases.first
                    return
                }
                guard !FanficlyApp.isDemoMode, !FanficlyApp.isTestMode, !WhatsNewLaunch.checked else { return }
                WhatsNewLaunch.checked = true
                let defaults = UserDefaults.standard
                let isExistingUser = defaults.bool(forKey: ContentControl.ageConfirmedKey)
                let newest = WhatsNew.releases.first
                let lastSeen = defaults.string(forKey: WhatsNew.lastSeenKey)
                if case .record(let version) = WhatsNew.launchDecision(newest: newest, lastSeen: lastSeen,
                                                                     isExistingUser: isExistingUser,
                                                                     openedIntoContent: false) {
                    defaults.set(version, forKey: WhatsNew.lastSeenKey)
                    return
                }
                try? await Task.sleep(for: .seconds(2))
                let openedIntoContent = openedContentThisLaunch || !detailPath.isEmpty
                    || pendingResumeRoute != nil || pendingNotificationRoute != nil || pendingFolderRoute != nil
                    || importingWorkId != nil || linkOpenedThisLaunch || !afterAgeGate.isEmpty || showNotAWorkLink
                if case .show(let release) = WhatsNew.launchDecision(newest: newest, lastSeen: lastSeen,
                                                                    isExistingUser: isExistingUser,
                                                                    openedIntoContent: openedIntoContent) {
                    whatsNewRelease = release
                }
            }
            .overlay {
                if let release = whatsNewRelease {
                    WhatsNewCard(release: release,
                                 onContinue: { withAnimation { whatsNewRelease = nil } },
                                 onSeeAll: {
                                     withAnimation { whatsNewRelease = nil }
                                     showWhatsNewHistory = true
                                 })
                    .onAppear {
                        guard !FanficlyApp.isDemoMode else { return }
                        UserDefaults.standard.set(release.version, forKey: WhatsNew.lastSeenKey)
                    }
                }
            }
            .sheet(isPresented: $showWhatsNewHistory) {
                WhatsNewHistorySheet()
            }
            // The "Continue Reading" App Shortcut. `initial: true` catches a run
            // that launched the app before this view existed.
            .onChange(of: ContinueReadingRouter.shared.pendingRequest, initial: true) { _, pending in
                guard pending else { return }
                ContinueReadingRouter.shared.pendingRequest = false
                openedContentThisLaunch = true
                runAfterAgeGate { openContinueReading() }
            }
            // `initial: true` catches a tap that cold-launched the app and
            // landed before this view existed.
            .onChange(of: NotificationRouter.shared.pendingRoute, initial: true) { _, route in
                guard let route else { return }
                NotificationRouter.shared.pendingRoute = nil
                openedContentThisLaunch = true
                runAfterAgeGate { openNotificationRoute(route) }
            }
            // The rating prompt, shown just after a reader closes on a finished
            // story; the short delay lets the pop settle so it lands over the
            // list rather than mid-transition. See `ReviewPrompter`.
            .onChange(of: ReviewPrompter.shared.requestCount) { _, _ in
                Task {
                    try? await Task.sleep(for: .seconds(1.2))
                    requestReview()
                }
            }
            .overlay {
                if let workId = importingWorkId {
                    Color.black.opacity(0.4)
                        .ignoresSafeArea()
                        .transition(.opacity)
                        .accessibilityHidden(true)
                    
                    ImportOverlay(workId: workId) { work in
                        self.importingWorkId = nil
                        // Open the story itself, saved and ready offline (#176).
                        openResumeRoute(ResumeWorkRoute(workId: work.ao3Id, anchor: nil))
                    } onCancel: {
                        self.importingWorkId = nil
                    }
                    // A second link shared mid-import starts over for that work
                    // instead of the old fetch finishing under the new id.
                    .id(workId)
                    .transition(.scale)
                }
            }
            .onDrop(of: [.url, .text], isTargeted: nil) { providers in
                self.handleImportProviders(providers)
            }
            // ⌘V with a work link, and File → Open AO3 Link… (⇧⌘O).
            // Like every other way in, nothing opens behind the 17+ cover.
            .onPasteWorkLink { workId in runAfterAgeGate { importingWorkId = workId } }
            .modifier(OpenAO3LinkModifier { workId in runAfterAgeGate { importingWorkId = workId } })
            // A shared or dropped link Fanficly can't open (a series, an
            // author, a tag, another site) says so instead of doing nothing.
            .alert("Fanficly can open AO3 work links", isPresented: $showNotAWorkLink) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Share or drop the page of a story on archiveofourown.org (a link with /works/ in it).")
            }
            // Post-iCloud-restore "re-download offline stories?" prompt and
            // its progress banner — root-level so it shows on any tab.
            .restoreRedownloadUI()
            // How an EPUB import went, from the Library or an opened file.
            .epubImportAlert()
            // "Notifications are off" once, after a follow (#192).
            .notificationsOffPrompt()
            // "Deleted 'X' · Undo" after a one-tap delete (#169).
            .undoToastHost()
            // The Go menu's ⌘1–⌘9 and ⌘, (`GoCommands`).
            // They do nothing behind the 17+ gate (#203).
            .focusedSceneValue(\.selectTab, SelectTabAction { item in
                if !isAgeGateUp { select(item) }
            })
    }

    /// The 17+ confirmation is on screen (skipped in demo mode).
    private var isAgeGateUp: Bool {
        !ageConfirmed && !FanficlyApp.isDemoMode
    }

    /// Runs `action` now, or once the 17+ gate is confirmed if it's up (#203).
    private func runAfterAgeGate(_ action: @escaping @MainActor () -> Void) {
        if isAgeGateUp {
            afterAgeGate.append(action)
        } else {
            action()
        }
    }

    private var isCompactNavigation: Bool {
        horizontalSizeClass == .compact
    }

    private var selectedDetailItem: SidebarItem {
        if isCompactNavigation, let compactSelection {
            return shownItem(compactSelection)
        }
        return shownItem(SidebarItem(rawValue: selectedTabRaw) ?? .search)
    }

    /// A hidden tab (Stats, with Reading Stats off) opens Library instead:
    /// a stored tab, a `-tab stats` launch or a link can still name it.
    private func shownItem(_ item: SidebarItem) -> SidebarItem {
        SidebarItem.shown(readingStatsEnabled: readingStatsEnabled).contains(item) ? item : .library
    }

    private var sidebarSelection: Binding<SidebarItem?> {
        Binding {
            if isCompactNavigation {
                compactSelection.map(shownItem)
            } else {
                SidebarItem(rawValue: selectedTabRaw).map(shownItem)
            }
        } set: { item in
            guard let item else {
                if isCompactNavigation {
                    compactSelection = nil
                }
                return
            }
            select(item)
        }
    }

    private func leaveHiddenTab() {
        // The streak pauses with the stats (the widget reads this mirror).
        StreakStore.setPaused(!readingStatsEnabled)
        guard !readingStatsEnabled else { return }
        if selectedTabRaw == SidebarItem.stats.rawValue { selectedTabRaw = SidebarItem.library.rawValue }
        if compactSelection == .stats { compactSelection = .library }
    }

    private func select(_ item: SidebarItem) {
        selectedTabRaw = item.rawValue
        detailPath = NavigationPath()
        if isCompactNavigation {
            compactSelection = item
        }
    }

    private func zoom(in forward: Bool) {
        zoomScale = UIZoom.stepped(zoomScale, in: forward)
    }

    private func handleIncomingURL(_ url: URL) {
        // An EPUB opened in Fanficly from Files, Books, Mail or Safari.
        if url.isFileURL {
            guard url.pathExtension.lowercased() == "epub" else { return }
            select(.library)
            Task { await EPUBImportCenter.shared.importFiles([url], context: context) }
            return
        }

        if let route = parseResumeRoute(from: url) {
            openResumeRoute(route)
            return
        }

        if let workId = ImportLink.workId(from: url) {
            importingWorkId = workId
            return
        }

        if ImportLink.isLinkToImport(url) {
            showNotAWorkLink = true
            return
        }

        // Custom Folder Shortcut routing (fanficly://library?folder=name)
        if url.host == "library",
           let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
           let folderItem = components.queryItems?.first(where: { $0.name == "folder" }),
           let folderName = folderItem.value {
            select(.library)
            pendingFolderRoute = PinnedFolderRoute(folderName: folderName)
            return
        }
        
        // Saved Searches Shortcut routing (fanficly://search?query=queryText)
        if let queryValue = WidgetSavedSearch.routeQuery(from: url) {
            select(.search)
            UserDefaults.standard.set(queryValue, forKey: "search.pendingQuery")
            return
        }
    }

    private func openResumeRoute(_ route: ResumeWorkRoute) {
        installResumeProgressIfAvailable(for: route)
        if isCompactNavigation && compactSelection == nil {
            // iPhone on the sidebar menu (always the case after a cold launch):
            // open Library. Its detail column has to mount first, and pushing in
            // that same frame drops the push, so the stack's .task(id:) does it
            // once mounted. DON'T clear the detail path here (as the general
            // `select(_:)` does): clearing it and then re-pushing in the deferred
            // `.task` spans two update cycles and races with the tab switch, and
            // SwiftUI can drop the re-push ("tried to update multiple times per
            // frame"), stranding you on an empty Library instead of the reader.
            // The `.task` sets the path to `[route]` in one atomic mutation.
            selectedTabRaw = SidebarItem.library.rawValue
            compactSelection = .library
            pendingResumeRoute = route
        } else {
            // A tab's stack is already on screen: open the reader on top of it
            // instead of switching tabs, replacing whatever was pushed (another
            // reader, say) in one assignment — a no-op if this same route is
            // already open. The deferred .task can't do this: it never runs on a
            // stack with a screen pushed over it (in compact width not even a
            // .task on the NavigationStack itself), so the tap did nothing and
            // the stale route fired later, when you popped back to the root. And
            // switching the split view's selection while a screen is pushed can
            // drop the push.
            detailPath = NavigationPath([route])
        }
    }

    /// Opens the story read most recently, here or (through the widget store's
    /// iCloud mirror) on another device; Library when nothing has been read.
    private func openContinueReading() {
        var descriptor = FetchDescriptor<ReadingProgress>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        let latestLocal = (try? context.fetch(descriptor))?.first
        guard let workId = ContinueReadingPolicy.workId(
            widgetProgress: WidgetProgressStore.load(),
            latestLocalId: latestLocal?.ao3Id,
            latestLocalUpdatedAt: latestLocal?.updatedAt
        ) else {
            select(.library)
            return
        }
        openResumeRoute(ResumeWorkRoute(workId: workId, anchor: nil))
    }

    /// Opens what a tapped notification is about.
    private func openNotificationRoute(_ route: NotificationRoute) {
        if isCompactNavigation && compactSelection == nil {
            // iPhone on the sidebar menu (always the case after a cold launch):
            // open the route's own tab. Its detail column has to mount first,
            // and pushing in that same frame drops the push, so the stack's
            // .task(id:) does it once mounted (as in `openResumeRoute`).
            let workIsSaved = route.workId.map { savedWork(with: $0) != nil } ?? false
            let tab = route.landingTab(workIsSaved: workIsSaved)
            selectedTabRaw = tab.rawValue
            compactSelection = tab
            pendingNotificationRoute = route
        } else {
            // A tab's stack is already on screen: open the route on top of it
            // instead of switching tabs. Switching the split view's selection
            // while a screen is pushed can drop the push, and the deferred
            // .task never runs on a stack with a screen pushed over it.
            detailPath = NavigationPath([route])
        }
    }

    private func installResumeProgressIfAvailable(for route: ResumeWorkRoute) {
        let widgetProgress = WidgetProgressStore.load()
        let matchingWidgetProgress = widgetProgress?.id == route.workId ? widgetProgress : nil

        let widgetAnchor = matchingWidgetProgress.flatMap { progress -> ReadingAnchor? in
            guard let chapter = progress.chapter else { return nil }
            return ReadingAnchor(chapter: max(chapter, 1), paragraph: max(progress.paragraph ?? 0, 0))
        }

        let existing = readingProgress(for: route.workId)
        guard let anchor = ResumeProgressPolicy.anchorToInstall(
            routeAnchor: route.anchor,
            widgetAnchor: widgetAnchor,
            widgetFreshness: matchingWidgetProgress?.freshnessDate,
            existingUpdatedAt: existing?.updatedAt
        ) else { return }

        ReadingProgressStore.save(
            ao3Id: route.workId,
            anchor: anchor,
            title: matchingWidgetProgress?.title ?? existing?.title ?? "",
            author: matchingWidgetProgress?.author ?? existing?.author ?? "",
            progress: matchingWidgetProgress?.clampedProgress,
            syncWidgetImmediately: false,
            in: context
        )
    }

    private func savedWork(with id: Int) -> Work? {
        let descriptor = FetchDescriptor<Work>(predicate: #Predicate { $0.ao3Id == id })
        return (try? context.fetch(descriptor))?.first
    }

    private func readingProgress(for id: Int) -> ReadingProgress? {
        let descriptor = FetchDescriptor<ReadingProgress>(predicate: #Predicate { $0.ao3Id == id })
        return (try? context.fetch(descriptor))?.first
    }

    private func parseResumeRoute(from url: URL) -> ResumeWorkRoute? {
        guard url.scheme == "fanficly",
              url.host?.lowercased() == "resume",
              let idString = url.pathComponents.dropFirst().first,
              let id = Int(idString) else {
            return nil
        }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let chapter = components?.queryItems?.first(where: { $0.name == "chapter" })?.value.flatMap(Int.init)
        let paragraph = components?.queryItems?.first(where: { $0.name == "paragraph" })?.value.flatMap(Int.init)
        let anchor = chapter.map { ReadingAnchor(chapter: max($0, 1), paragraph: max(paragraph ?? 0, 0)) }
        return ResumeWorkRoute(workId: id, anchor: anchor)
    }
    
    /// A link dropped on the window (Mac, iPad) or pasted with ⌘V imports the
    /// work it points at. A dropped link to anything else says so; a paste
    /// that isn't a work link is left alone.
    @discardableResult
    private func handleImportProviders(_ providers: [NSItemProvider], warnIfNotAWork: Bool = true) -> Bool {
        guard let provider = providers.first else { return false }
        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url, !url.isFileURL else { return }
                Task { @MainActor in self.importOrWarn(url: url, warn: warnIfNotAWork) }
            }
            return true
        } else if provider.canLoadObject(ofClass: String.self) {
            _ = provider.loadObject(ofClass: String.self) { text, _ in
                guard let text else { return }
                Task { @MainActor in
                    if let workId = ImportLink.workId(fromText: text) {
                        self.runAfterAgeGate { self.importingWorkId = workId }
                    } else if warnIfNotAWork && ImportLink.hasWebLink(text) {
                        // Plain text dropped from Notes was never a link: no alert.
                        self.showNotAWorkLink = true
                    }
                }
            }
            return true
        }
        return false
    }

    private func importOrWarn(url: URL, warn: Bool) {
        if let workId = ImportLink.workId(from: url) {
            runAfterAgeGate { importingWorkId = workId }
        } else if warn && ImportLink.isLinkToImport(url) {
            showNotAWorkLink = true
        }
    }
}

/// Which AO3 work a shared, dropped, pasted or opened link points at (#176).
/// Only links to a work on AO3 itself count: a series, author or tag page, or
/// another site's `/works/<n>` path, is not a work Fanficly can import.
enum ImportLink {
    /// AO3's own hosts (and their subdomains, such as `www.` and `download.`).
    static let ao3Hosts = ["archiveofourown.org", "archiveofourown.com", "archiveofourown.net", "ao3.org"]

    /// The work id from `fanficly://import?url=<AO3 link>` (the share
    /// extension), `fanficly://works/<id>` or `fanficly://work/<id>`, or an AO3
    /// work link itself (with or without `https://`). Nil for anything else.
    static func workId(from url: URL) -> Int? {
        if url.scheme?.lowercased() == "fanficly" {
            switch url.host?.lowercased() {
            case "import":
                guard let embedded = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "url" })?.value else { return nil }
                return workId(fromWebLink: embedded)
            case "works", "work":
                return url.pathComponents.dropFirst().first.flatMap(positiveInt)
            default:
                return nil
            }
        }
        return workId(fromWebLink: url.absoluteString)
    }

    /// Whether the link was meant as something to import: a web link, or the
    /// share extension's `fanficly://import`. Those get "Fanficly can open AO3
    /// work links" when they aren't a work; the app's own widget and shortcut
    /// links don't.
    static func isLinkToImport(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https": true
        case "fanficly": url.host?.lowercased() == "import"
        default: false
        }
    }

    /// The work in dropped or pasted text: the text as one link, or else the
    /// first AO3 work link among its words ("My fic: https://…/works/1").
    static func workId(fromText text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("fanficly:"), let url = URL(string: trimmed) {
            return workId(from: url)
        }
        if let id = workId(fromWebLink: trimmed) { return id }
        for word in trimmed.split(whereSeparator: \.isWhitespace) {
            let link = word.trimmingCharacters(in: CharacterSet(charactersIn: "<>()[]{}\"'.,;:!?"))
            if let id = workId(fromWebLink: link) { return id }
        }
        return nil
    }

    /// Whether dropped text has a web link in it (so a non-work link can say so).
    static func hasWebLink(_ text: String) -> Bool {
        let lowered = text.lowercased()
        return lowered.contains("http://") || lowered.contains("https://")
    }

    /// An `http(s)` link on an AO3 host whose path has `works/<id>`:
    /// `/works/1`, `/works/1/chapters/2`, `/collections/x/works/1`. A link with
    /// no scheme (`archiveofourown.org/works/1`, as pasted) reads as https.
    static func workId(fromWebLink text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasScheme = trimmed.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*://"#, options: .regularExpression) != nil
        let absolute = hasScheme ? trimmed : "https://" + trimmed
        guard let components = URLComponents(string: absolute),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(), isAO3Host(host) else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        for (index, part) in parts.enumerated().dropLast() where part.lowercased() == "works" {
            if let id = positiveInt(parts[index + 1]) { return id }
        }
        return nil
    }

    static func isAO3Host(_ host: String) -> Bool {
        let host = host.lowercased()
        return ao3Hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    private static func positiveInt(_ text: String) -> Int? {
        guard let value = Int(text), value > 0 else { return nil }
        return value
    }
}

private struct ResumeWorkRoute: Hashable {
    let workId: Int
    let anchor: ReadingAnchor?
}

/// The global UI zoom (`app.zoomScale`): ⌘/⇧⌘ +/− step it, ⌘0 resets it.
/// The root view is counter-scaled by it; the reader divides its text sizes by
/// it so story text keeps its own size. Values snap to tenths so repeated steps
/// can't drift (1.0 + 0.1 + 0.1 + 0.1 isn't 1.3 in floating point).
enum UIZoom {
    static let step = 0.1
    static let minScale = 0.5
    static let maxScale = 2.0
    static let actualSize = 1.0

    /// One step bigger (`forward`) or smaller, clamped to `minScale…maxScale`.
    /// A stored value outside the range (or not a number) comes back inside it.
    static func stepped(_ scale: Double, in forward: Bool) -> Double {
        let current = scale.isFinite ? scale : actualSize
        let next = ((current + (forward ? step : -step)) * 10).rounded() / 10
        return min(maxScale, max(minScale, next))
    }

    /// A stored value as drawn: inside the range, `actualSize` if not a number,
    /// so a hand-edited 0 can't divide the root view by zero.
    static func clamped(_ scale: Double) -> Double {
        scale.isFinite ? min(maxScale, max(minScale, scale)) : actualSize
    }
}

/// Decides which anchor (if any) a widget-resume tap may install as reading
/// progress. The rule: a resume tap must never move saved progress backwards.
///
/// The URL anchor is a snapshot baked into the widget timeline, and WidgetKit
/// reloads are budget-throttled — the home-screen widget can lag hours behind
/// the last save. The widget-store payload is rewritten on every progress save,
/// so when both exist the store entry is at least as fresh as the URL. And
/// because `ReadingProgressStore.save` stamps the local record and the widget
/// payload with the same date, a store entry only reads *strictly* fresher when
/// it came from somewhere else (progress synced from another device) — which is
/// exactly the one case that may override local progress.
enum ResumeProgressPolicy {
    static func anchorToInstall(
        routeAnchor: ReadingAnchor?,
        widgetAnchor: ReadingAnchor?,
        widgetFreshness: Date?,
        existingUpdatedAt: Date?
    ) -> ReadingAnchor? {
        guard let existingUpdatedAt else {
            // No local progress — seed from whatever we have, preferring the
            // store payload over the possibly-stale URL snapshot.
            return widgetAnchor ?? routeAnchor
        }
        // Local progress exists. Only a strictly fresher widget-store entry may
        // move it; the URL anchor carries no timestamp, so it never can. When
        // the fresher store payload has no chapter there is nothing safe to
        // install — navigate and let the local progress win.
        guard let widgetFreshness, widgetFreshness > existingUpdatedAt else { return nil }
        return widgetAnchor
    }
}

/// Picks the work "Continue Reading" opens: whichever of the widget store's
/// last-read entry (which iCloud KVS mirrors from the user's other devices) and
/// this device's newest `ReadingProgress` was saved later. A local save stamps
/// both with the same date, so a tie is the same work.
enum ContinueReadingPolicy {
    static func workId(
        widgetProgress: WidgetStoryProgress?,
        latestLocalId: Int?,
        latestLocalUpdatedAt: Date?
    ) -> Int? {
        guard let widgetProgress else { return latestLocalId }
        guard let latestLocalId, let latestLocalUpdatedAt else { return widgetProgress.id }
        return widgetProgress.freshnessDate >= latestLocalUpdatedAt ? widgetProgress.id : latestLocalId
    }
}

/// Hands a "Continue Reading" run from the App Intent to `RootView`. The intent
/// can run before RootView exists (it launches the app), so the request waits
/// here until RootView takes it.
@MainActor @Observable
final class ContinueReadingRouter {
    static let shared = ContinueReadingRouter()
    var pendingRequest = false
}

/// Opens the app on the story read most recently (Siri, Spotlight, the
/// Shortcuts app, the Action button). Runs on-device; it reads only local
/// reading progress.
struct ContinueReadingIntent: AppIntent {
    static var title: LocalizedStringResource { "Continue Reading" }
    static var description: IntentDescription {
        IntentDescription("Opens Fanficly on the story you read most recently.")
    }
    static var openAppWhenRun: Bool { true }

    @MainActor
    func perform() async throws -> some IntentResult {
        ContinueReadingRouter.shared.pendingRequest = true
        return .result()
    }
}

struct FanficlyAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ContinueReadingIntent(),
            phrases: [
                "Continue reading in \(.applicationName)",
                "Resume my story in \(.applicationName)",
            ],
            shortTitle: "Continue Reading",
            systemImageName: "book"
        )
    }
}

struct ImportOverlay: View {
    let workId: Int
    @Environment(\.ao3Client) private var client
    @Environment(\.modelContext) private var context
    @Environment(\.appOnAccent) private var onAccent
    var onComplete: (Work) -> Void
    var onCancel: () -> Void
    
    @State private var status = "Connecting to AO3..."
    @State private var error: String? = nil
    
    var body: some View {
        VStack(spacing: 20) {
            Text("Importing Work")
                .font(.headline)
                .foregroundStyle(.primary)
            
            if let error {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 40))
                    .foregroundStyle(.red)
                Text(error)
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                Button(action: onCancel) {
                    Text("Close").foregroundStyle(onAccent)
                }
                .buttonStyle(.borderedProminent)
            } else {
                ProgressView()
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                // AO3 can take a minute to send a long work; the overlay
                // covers the app, so it must never be the only way out. Once
                // saved there's nothing left to cancel: the story opens.
                if status != "Done!" {
                    Button("Cancel", role: .cancel, action: onCancel)
                        .buttonStyle(.bordered)
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(30)
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .shadow(radius: 10)
        .frame(width: 280)
        // Overlay, not a presentation — keep VoiceOver out of the dimmed content.
        .accessibilityAddTraits(.isModal)
        .onAppear {
            UIAccessibility.post(notification: .announcement, argument: status)
        }
        .onChange(of: status) { _, newStatus in
            // Announce completion only; the mid-import steps are too chatty.
            guard newStatus == "Done!" else { return }
            UIAccessibility.post(notification: .announcement, argument: newStatus)
        }
        .onChange(of: error) { _, newError in
            guard let newError else { return }
            UIAccessibility.post(notification: .announcement, argument: "Import failed. \(newError)")
        }
        // Cancel (or a newer import) removes the overlay, which cancels this
        // task and the AO3 fetch with it.
        .task {
            do {
                status = "Fetching the story..."
                let payload = try await client.fetchWork(id: workId)
                // Cancelled while AO3 answered: save nothing.
                try Task.checkCancellation()
                status = "Saving to library..."
                // The fetch already has every chapter: keep them, so the story
                // reads offline with no second request (#176).
                let work = WorkPersistence.saveImported(payload: payload, into: context)
                iCloudSyncManager.shared.queueBackup(context: context)
                status = "Done!"
                try await Task.sleep(for: .seconds(0.6))
                onComplete(work)
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
            }
        }
    }
}


enum SidebarItem: String, CaseIterable, Identifiable, Hashable {
    case search, browse, popular, library, recentlyViewed, authors, bookmarks, markedForLater, ao3History, subscriptions, stats, settings

    var id: String { rawValue }

    /// The sidebar's tabs: every one, less Stats while Settings → Reading
    /// Stats is off.
    static func shown(readingStatsEnabled: Bool) -> [SidebarItem] {
        readingStatsEnabled ? allCases : allCases.filter { $0 != .stats }
    }

    var title: String {
        switch self {
        case .search: "Search"
        case .browse: "Browse"
        case .popular: "Popular"
        case .library: "Library"
        case .stats: "Stats"
        case .recentlyViewed: "Recently Viewed"
        case .authors: "Followed Authors"
        case .bookmarks: "Bookmarks"
        case .markedForLater: "Marked for Later"
        case .ao3History: "AO3 History"
        case .subscriptions: "Subscriptions"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .search: "magnifyingglass"
        case .browse: "rectangle.stack"
        case .popular: "flame"
        case .library: "books.vertical"
        case .stats: "chart.bar.xaxis"
        case .recentlyViewed: "clock.arrow.circlepath"
        case .authors: "person.2"
        case .bookmarks: "bookmark"
        case .markedForLater: "clock"
        case .ao3History: "calendar.badge.clock"
        case .subscriptions: "bell"
        case .settings: "gearshape"
        }
    }
}

/// Switches the window's tab the way a sidebar click does. `RootView` hands
/// this to the Go menu as a focused scene value.
struct SelectTabAction {
    let perform: @MainActor (SidebarItem) -> Void

    @MainActor
    func callAsFunction(_ item: SidebarItem) {
        perform(item)
    }
}

private struct SelectTabKey: FocusedValueKey {
    typealias Value = SelectTabAction
}

extension FocusedValues {
    var selectTab: SelectTabAction? {
        get { self[SelectTabKey.self] }
        set { self[SelectTabKey.self] = newValue }
    }
}

#Preview {
    RootView()
        .environment(AuthState())
}

extension View {
    /// ⌘V with an AO3 work link on the clipboard imports it, as dropping the
    /// link on the window does (Windows' Ctrl+V). Never while a text field is
    /// being edited, so pastes into a field go where they always did. On iPad and the Mac, Open AO3 Link… in the
    /// File menu does the same from the keyboard wherever focus is.
    @MainActor
    func onPasteWorkLink(perform action: @escaping @MainActor (Int) -> Void) -> some View {
        onKeyPress("v", phases: .down) { press in
            guard press.modifiers.subtracting([.capsLock, .numericPad, .function]) == .command,
                  !FirstResponder.isEditingText,
                  UIPasteboard.general.hasStrings || UIPasteboard.general.hasURLs
            else { return .ignored }
            // Outside a text field nothing else takes ⌘V, so it's handled
            // here either way. The clipboard is only read once it looks like
            // a web link (`detectPatterns` doesn't read it): reading it from
            // a key press shows iOS's Allow Paste prompt, which ordinary
            // copied text shouldn't bring up.
            UIPasteboard.general.detectPatterns(for: [\.probableWebURL]) { result in
                guard case .success(let patterns) = result, patterns.contains(\.probableWebURL) else { return }
                Task { @MainActor in
                    let pasteboard = UIPasteboard.general
                    let candidates = (pasteboard.urls ?? []).compactMap { ImportLink.workId(from: $0) }
                        + (pasteboard.strings ?? []).compactMap { ImportLink.workId(fromText: $0) }
                    if let workId = candidates.first { action(workId) }
                }
            }
            return .handled
        }
    }
}

/// Whether a text field (or any text input) is the first responder, so a
/// window-wide key like ⌘V leaves it to the field.
@MainActor
enum FirstResponder {
    fileprivate static weak var found: UIResponder?

    static var isEditingText: Bool {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.fanficlyReportFirstResponder), to: nil, from: nil, for: nil)
        defer { found = nil }
        return found is UITextInput
    }
}

extension UIResponder {
    @objc fileprivate func fanficlyReportFirstResponder() {
        FirstResponder.found = self
    }
}

/// A menu-bar command a screen offers while it's the one on top: Find (⌘F)
/// focusing its search field, Refresh (⌘R), Open AO3 Link…. Handed to the
/// menus (`FanficlyApp`) as a focused scene value, so with two windows open
/// it acts on the one in front.
struct MenuAction {
    let isEnabled: Bool
    let perform: @MainActor () -> Void

    @MainActor
    func callAsFunction() {
        if isEnabled { perform() }
    }
}

private struct FocusSearchKey: FocusedValueKey {
    typealias Value = MenuAction
}

private struct RefreshListKey: FocusedValueKey {
    typealias Value = MenuAction
}

private struct OpenAO3LinkKey: FocusedValueKey {
    typealias Value = MenuAction
}

extension FocusedValues {
    /// ⌘F outside the reader: focuses the search field of the screen on top.
    var focusSearch: MenuAction? {
        get { self[FocusSearchKey.self] }
        set { self[FocusSearchKey.self] = newValue }
    }

    /// ⌘R: reloads Subscriptions, Bookmarks, Marked for Later or AO3 History.
    var refreshList: MenuAction? {
        get { self[RefreshListKey.self] }
        set { self[RefreshListKey.self] = newValue }
    }

    /// ⇧⌘O: Open AO3 Link….
    var openAO3Link: MenuAction? {
        get { self[OpenAO3LinkKey.self] }
        set { self[OpenAO3LinkKey.self] = newValue }
    }
}

extension View {
    /// Offers `perform` to a menu-bar item while this screen is on screen
    /// (not while something is pushed over it or another tab is showing).
    /// `enabled` false greys the item out.
    @MainActor
    func menuAction(_ keyPath: WritableKeyPath<FocusedValues, MenuAction?>, enabled: Bool = true,
                    perform: @escaping @MainActor () -> Void) -> some View {
        modifier(MenuActionModifier(keyPath: keyPath, enabled: enabled, perform: perform))
    }

    /// A key that a menu-bar item has on iPad and the Mac, for iPhone, which
    /// has no menu bar: a hidden button takes it there. Elsewhere the menu
    /// item handles it, so it never acts twice.
    @MainActor
    func phoneOnlyShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command,
                           perform: @escaping @MainActor () -> Void) -> some View {
        background {
            Button(action: perform) { EmptyView() }
                .keyboardShortcut(KeyboardShortcut.phoneOnly(key, modifiers: modifiers))
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}

extension KeyboardShortcut {
    /// `key` on iPhone, nil (no shortcut) on iPad and the Mac, whose menu bar
    /// has the item with this key.
    @MainActor
    static func phoneOnly(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> KeyboardShortcut? {
        UIDevice.current.userInterfaceIdiom == .phone ? KeyboardShortcut(key, modifiers: modifiers) : nil
    }
}

private struct MenuActionModifier: ViewModifier {
    let keyPath: WritableKeyPath<FocusedValues, MenuAction?>
    let enabled: Bool
    let perform: @MainActor () -> Void

    func body(content: Content) -> some View {
        content.onScreenSceneValue(keyPath, MenuAction(isEnabled: enabled, perform: perform))
    }
}

extension View {
    /// `focusedSceneValue`, but only while this view is on screen: nil once
    /// something is pushed over it, so a covered screen (or a reader under
    /// an author page) never competes with the one on top for a menu item.
    @MainActor
    func onScreenSceneValue<T>(_ keyPath: WritableKeyPath<FocusedValues, T?>, _ value: T?) -> some View {
        modifier(OnScreenSceneValue(keyPath: keyPath, value: value))
    }
}

private struct OnScreenSceneValue<T>: ViewModifier {
    let keyPath: WritableKeyPath<FocusedValues, T?>
    let value: T?
    @State private var isOnScreen = false

    func body(content: Content) -> some View {
        content
            .onAppear { isOnScreen = true }
            .onDisappear { isOnScreen = false }
            .focusedSceneValue(keyPath, isOnScreen ? value : nil)
    }
}

/// File → Open AO3 Link… (⇧⌘O): a prompt for a work's link, which is then
/// imported as a dropped or pasted link is. The way in from the keyboard on
/// iPad, where ⌘V outside a text field may not reach the app.
struct OpenAO3LinkModifier: ViewModifier {
    let open: (Int) -> Void
    @State private var showingPrompt = false
    @State private var showingNotAWork = false
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .focusedSceneValue(\.openAO3Link, MenuAction(isEnabled: true) {
                text = ""
                showingPrompt = true
            })
            .alert("Open AO3 Link", isPresented: $showingPrompt) {
                TextField("archiveofourown.org/works/…", text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("Open") {
                    if let workId = ImportLink.workId(fromText: text) {
                        open(workId)
                    } else {
                        showingNotAWork = true
                    }
                }
                .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Paste the link to an AO3 work to add it to your Library.")
            }
            .alert("Not a Work Link", isPresented: $showingNotAWork) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Fanficly opens links to AO3 works, like archiveofourown.org/works/123456.")
            }
    }
}
