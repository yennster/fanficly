import SwiftUI

struct ReaderView: View {
    @Environment(\.appAccent) private var accent
    let title: String
    let author: String
    let authorUsername: String
    let chapters: [AO3ChapterPayload]
    let summary: AO3WorkSummary?
    /// Optional upward report of the chapter currently being read (1-based), so
    /// a parent's "Comments" action can scope to the right chapter. Written
    /// whenever the visible/selected chapter changes.
    var currentChapter: Binding<Int>? = nil
    /// AO3 has chapters the saved copy doesn't (#180): shown after the last
    /// chapter, with its Update button. nil for a live work or an up-to-date one.
    var newChapters: NewChaptersNotice? = nil

    @AppStorage(ReaderProfile.deviceKey("reader.theme")) private var themeRaw: String = ReaderTheme.system.rawValue
    @AppStorage(ReaderProfile.deviceKey("reader.fontFamily")) private var fontFamilyRaw: String = ReaderFontFamily.newYork.rawValue
    @AppStorage(ReaderProfile.deviceKey("reader.widthPercent")) private var widthPercent: Double = 70.0
    @AppStorage(ReaderProfile.deviceKey("reader.mode")) private var modeRaw: String = ReadingMode.continuous.rawValue
    @AppStorage(ReaderProfile.deviceKey("reader.fontSizePt")) private var fontSizePt: Double = ReaderMetrics.systemFontSize
    @AppStorage(ReaderProfile.deviceKey("reader.lineSpacingPt")) private var lineSpacingPt: Double = ReaderMetrics.defaultLineSpacing
    @AppStorage(ReaderProfile.deviceKey("reader.paragraphSpacingPt")) private var paragraphSpacingPt: Double = ReaderMetrics.defaultParagraphSpacing
    @AppStorage(ReaderProfile.deviceKey("reader.pageTurnHaptics")) private var pageTurnHaptics: Bool = false
    @AppStorage(ReaderProfile.deviceKey("reader.pageTurnAnimations")) private var pageTurnAnimations: Bool = true
    // Global, not in reading profiles: it's about the reader's remote.
    @AppStorage(VolumeButtonTurn.settingKey) private var volumeButtonsTurnPages: Bool = false
    @AppStorage(ReaderProfile.deviceKey("reader.kerningPt")) private var kerningPt: Double = ReaderMetrics.defaultKerning
    @AppStorage(ReaderProfile.deviceKey("reader.boldText")) private var boldText: Bool = false
    // The system's Bold Text setting turns story text bold too (#174).
    @Environment(\.legibilityWeight) private var legibilityWeight
    // Page-by-page shows two pages side by side on a wide window (iPhone Duo
    // unfolded, iPad landscape, Mac). Per device but not in reading profiles:
    // it's about the screen's shape, not typography.
    @AppStorage(ReaderProfile.deviceKey("reader.twoPageSpread")) private var twoPageSpread: Bool = true
    // Text width inside each page of a two-page spread (one-page mode keeps
    // widthPercent, the Margins setting).
    @AppStorage(ReaderProfile.deviceKey("reader.spreadWidthPercent")) private var spreadWidthPercent: Double = ReaderSpread.defaultWidthPercent
    /// Page-by-page's top and bottom margin inside each page.
    @AppStorage(ReaderProfile.deviceKey("reader.pageMarginPt")) private var pageMarginPt: Double = ReaderMetrics.defaultPageMargin
    /// Page-by-page's page number in full screen. Off (the default), full
    /// screen drops the page footer as well and the text runs to the bottom
    /// of the screen; on, the footer keeps its room with only the number.
    @AppStorage(ReaderProfile.deviceKey("reader.fullScreenPageNumber")) private var fullScreenPageNumber: Bool = false
    // Keep the display awake while reading (like a video player), so the screen
    // doesn't dim/lock mid-page when you go a while without touching it.
    @AppStorage("reader.keepScreenAwake") private var keepScreenAwake: Bool = true
    // Render images embedded in chapters (off = historical text-only reader).
    // Global, not per-device: it's a content/privacy choice, not typography.
    // Never read directly: use `showImages`, which adds the rating gate.
    @AppStorage("reader.showImages") private var showImagesSetting: Bool = false
    @AppStorage(ContentControl.filterMatureKey) private var filterMature: Bool = true
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.modelContext) private var modelContext
    @Environment(\.undoToastHost) private var undoHost
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    // Start of the current active-reading span, for the Stats tab. Set while
    // the reader is open and foregrounded, or narration plays in the
    // background; nil when paused (backgrounded/closed).
    @State private var activeSpanStart: Date?
    /// `scenePhase`, mirrored for the narration callbacks, whose copy of this
    /// view would hold a stale one.
    @State private var currentScenePhase: ScenePhase = .active
    @State private var selectedChapterIndex: Int = 1
    @State private var visibleChapterIndex: Int = 1
    /// Bumped by `jump(toChapter:)`; continuous scroll jumps on it rather than
    /// on `selectedChapterIndex`, which scrolling never updates there.
    @State private var continuousJump = 0
    /// Bumped by End in continuous scroll: scrolls the end of
    /// `continuousEndChapter` to the bottom of the screen.
    @State private var continuousEndJump = 0
    @State private var continuousEndChapter = 1
    @State private var currentAnchor: ReadingAnchor?
    /// The author's notes sections open right now (#181).
    @State private var openNotes: Set<String> = []
    @State private var loadedFromDisk = false
    /// Where a saved position past the loaded chapters was moved to (see
    /// `ChapterTracking.clampedAnchor`). Never saved: opening a shorter copy
    /// mustn't overwrite the real place. Reading on from it saves as usual.
    @State private var clampedRestoreAnchor: ReadingAnchor?
    /// Not saved until the reader moves (#160); see `OpenedAnchorGate`.
    @State private var openedAnchorGate = OpenedAnchorGate()
    @State private var isRestoring = false
    @State private var lastSaveAt: Date = .distantPast
    // Paginated-mode one-shot paragraph restore.
    @State private var pendingParagraphRestore: ReadingAnchor?
    @State private var lastAnchorSampleAt: Date = .distantPast
    /// Newest anchor offsets between samples (a reference, so storing them
    /// every scroll frame doesn't re-render). See `scheduleTrailingAnchorSample`.
    @State private var trailingAnchorSample = TrailingAnchorSample()
    // Text-to-speech ("Listen") narration of the current chapter.
    @State private var speech = SpeechController()
    @State private var isUIMinimized: Bool = false
    @Environment(StatusBarVisibility.self) private var statusBar: StatusBarVisibility?
    @State private var listeningChapter: Int?
    /// Narration read on to the end of the work: the screen stays free to lock
    /// until Listen starts again, as after a sleep pause (#182).
    @State private var listenedToEnd = false
    /// Listen was started by hand on a chapter with nothing to read aloud
    /// (only images or scene breaks): says so instead of doing nothing (#199).
    @State private var showingNothingToReadAloud = false
    // Page-by-page mode
    @State private var paginatedPages: [ChapterPage] = []
    /// Page-by-page selection is always a page id; with a spread on screen the
    /// TabView shows the spread containing it (see spreadSelection).
    @State private var selectedPageId: String = ""
    /// The two-page spread geometry while one is showing (nil = one page).
    @State private var spreadLayout: ReaderSpread.Layout?
    @State private var parsedAtoms: [Int: [ParagraphAtom]] = [:]
    /// Chapters' atoms as parsed from their HTML, before pagination splits
    /// any: a re-pagination (the controls toggling, a resize) reuses them
    /// instead of parsing a long one-shot's HTML again (#164).
    @State private var sourceAtoms = ChapterAtomsCache()
    /// Rendered paragraph counts for progress and the end-of-work check,
    /// which run on every scroll-preference change (#198).
    @State private var paragraphCounts = ChapterParagraphCounts()
    /// The page width the pages on screen were made for; see the
    /// live-resize wait in handlePaginationTrigger.
    @State private var paginatedWidth: CGFloat?
    /// What the pages on screen were made for: a re-pagination that changes
    /// only the page area refits the pages near the reader first (#349).
    @State private var paginatedTrigger: PaginationTrigger?
    @State private var stableWidth: CGFloat = 0
    @State private var stableHeight: CGFloat = 0
    /// The page area pages are measured for: the page container's height as
    /// it is on screen, with the reader controls (nav bar, page footer,
    /// narration bar) up or hidden, so pages fill it either way.
    @State private var pageArea = PageAreaTracker()
    /// Where the page on screen begins. Re-paginating (the page area or the
    /// typography changing) starts a page exactly there, so the page keeps
    /// its first line instead of jumping to wherever the new pages break.
    @State private var pageStart: PageStart?
    /// The controls' state the page area last settled with (see the settle task).
    @State private var settledControlsUp = true
    /// True while page-by-page shows an open-book spread on iPhone Duo
    /// (bookTopShift): the pages sit at a fixed spot under a transparent top bar.
    @State private var duoBookLayout = false
    /// bookTopShift as it was with the controls up, kept while they're
    /// hidden for as long as HoldStillWhileHidden holds the frame (see
    /// HeldTopShift).
    @State private var heldTopShift: HeldTopShift?
    /// The sides the page runs under iPhone Duo's column, and its width there
    /// (RunUnderSideColumn); the text keeps clear of it.
    @State private var sideColumn = SideColumn.empty
    /// What the window reports on the column's sides now (RunUnderSideColumn).
    @State private var reportedColumn = SideColumn.empty
    /// The column page-by-page's text keeps clear of in a page
    /// `containerWidth` wide: in full screen only what the window still
    /// reports (the folded Duo's camera column), none where the status bar
    /// and the toolbar strip leave nothing, so the text takes their room as the page
    /// takes the empty bar's at the top, keeping its first words (it
    /// re-paginates for the width). The page still runs under the column (its
    /// `edges`). Kept when dropping it wouldn't widen the text (a column
    /// already at the 40 em cap), so the pages aren't measured again for
    /// nothing; `placement` still centres that text in the open room.
    /// The scrolling modes keep the column, so their text doesn't reflow
    /// under the reader at a tap (`placement` centres it the same way).
    private func pageTextColumn(containerWidth: CGFloat, widthPercent percent: Double, spread: Bool) -> SideColumn {
        guard isUIMinimized else { return sideColumn }
        // Not over the folded Duo's camera: its column's inset stays with the
        // status bar hidden, so the text keeps clear of whatever the window
        // still reports there (1.14 ran each page's first line under it).
        let open = SideColumn.whileHidden(sideColumn, reported: reportedColumn)
        func textWidth(_ column: SideColumn) -> CGFloat {
            let column = spread ? Self.spreadTextColumn(column, gutterSide: .leading) : column
            return ReaderMetrics.textColumnPlacement(containerWidth: containerWidth, widthPercent: percent,
                                                     fontSize: Double(fontSize), limitLineLength: Self.limitsLineLength,
                                                     reservedLeading: column.leading, reservedTrailing: column.trailing,
                                                     gutterSide: spread ? .leading : nil).width
        }
        return textWidth(open) > textWidth(sideColumn) ? open : sideColumn
    }

    /// What one page of an open book keeps clear of on its outer side: the
    /// spread runs under the Duo's side column too, laid out on the whole
    /// display around the fold (before, it kept the column's safe area, and
    /// centred on the fold that left the same blank band on the other side,
    /// even in full screen). Both pages paginate at one width, so each keeps
    /// the column's width on its outer side, whichever side the column is on.
    /// The column the pages on screen are drawn with: the one they were
    /// paginated for, until pages for the new one arrive. Full screen changes
    /// the text's width as well as its height; drawn at once with the column
    /// back (the open book at Full narrows 431 → 347 pt), the old pages
    /// wrapped to more lines and ran past the page's bottom until the new
    /// ones came.
    private func drawnTextColumn(containerWidth: CGFloat, widthPercent percent: Double, spread: Bool) -> SideColumn {
        if let trigger = paginatedTrigger, trigger.spreadPage == spread,
           trigger.size.width == containerWidth, trigger.sideColumn.edges == sideColumn.edges {
            return trigger.sideColumn
        }
        return pageTextColumn(containerWidth: containerWidth, widthPercent: percent, spread: spread)
    }

    static func spreadTextColumn(_ column: SideColumn, gutterSide: HorizontalEdge) -> SideColumn {
        let width = max(column.leading, column.trailing)
        return gutterSide == .trailing
            ? SideColumn(edges: column.edges, leading: width, trailing: 0)
            : SideColumn(edges: column.edges, leading: 0, trailing: width)
    }
    private let scrollSpace = "readerScroll"

    // Profile Management
    @AppStorage("app.zoomScale") private var zoomScale: Double = 1.0
    @AppStorage(ReaderProfile.deviceActiveProfileKey) private var activeProfileName: String = "Default"
    @AppStorage("reader.profiles") private var profilesJSON: String = ""
    @State private var showingNewProfileAlert = false
    @State private var newProfileName = ""
    /// The profile the Aa menu's Rename… is renaming (#193), and the name typed.
    @State private var renamingProfile: String?
    @State private var renameText = ""
    @FocusState private var isReaderFocused: Bool
    /// The scroll views key scrolls move (see ReaderKeyCommands).
    @State private var keyScrollViews = ReaderScrollViews()
    /// The window this reader is in, which with two windows open needn't be
    /// the key one.
    @State private var hostWindow = HostWindow()
    @State private var showingErrorAlert = false
    @State private var errorMessage = ""
    // Find in this work (#183).
    @State private var showingFind = false
    /// Kept while the reader is open, so Find opens again on the last search.
    @State private var findQuery = ""
    /// The place Find is moving to; continuous scroll reads it on `findJump`.
    @State private var findTarget: ReadingAnchor?
    /// Where the words start in the target paragraph (characters), so page by
    /// page shows the page with them when a long paragraph spans several.
    @State private var findOffset = 0
    /// Page by page: a Find target in a chapter being paginated, shown once
    /// its pages are in (see handlePaginationTrigger).
    @State private var pendingFindPage: ReadingAnchor?
    /// Bumped by `showFindMatch`, so choosing a match in the chapter already
    /// on screen still moves there.
    @State private var findJump = 0
    /// The paragraph Find landed on, lit like the Listen highlight for a moment.
    @State private var findHighlight: ReadingAnchor?

    private var profiles: [ReaderProfile] {
        ReaderProfile.loadProfiles(from: profilesJSON)
    }

    private func saveCurrentToActiveProfile() {
        var list = profiles
        if let idx = list.firstIndex(where: { $0.name == activeProfileName }) {
            list[idx].themeRaw = themeRaw
            list[idx].fontFamilyRaw = fontFamilyRaw
            list[idx].widthPercent = widthPercent
            list[idx].modeRaw = modeRaw
            list[idx].fontSizePt = fontSizePt
            list[idx].lineSpacingPt = lineSpacingPt
            list[idx].paragraphSpacingPt = paragraphSpacingPt
            list[idx].pageTurnHaptics = pageTurnHaptics
            list[idx].pageTurnAnimations = pageTurnAnimations
            list[idx].kerningPt = kerningPt
            list[idx].boldText = boldText
        } else {
            let newProfile = ReaderProfile(
                name: activeProfileName,
                themeRaw: themeRaw,
                fontFamilyRaw: fontFamilyRaw,
                widthRaw: nil,
                widthPercent: widthPercent,
                modeRaw: modeRaw,
                fontSizePt: fontSizePt,
                lineSpacingPt: lineSpacingPt,
                paragraphSpacingPt: paragraphSpacingPt,
                pageTurnHaptics: pageTurnHaptics,
                pageTurnAnimations: pageTurnAnimations,
                kerningPt: kerningPt,
                boldText: boldText
            )
            list.append(newProfile)
        }
        saveProfiles(list)
        queueBackup()
    }

    private func selectProfile(_ profile: ReaderProfile) {
        activeProfileName = profile.name
        themeRaw = profile.themeRaw
        fontFamilyRaw = profile.fontFamilyRaw
        widthPercent = profile.widthPercent ?? 70.0
        modeRaw = profile.modeRaw
        fontSizePt = profile.fontSizePt
        lineSpacingPt = profile.lineSpacingPt
        paragraphSpacingPt = profile.paragraphSpacingPt
        pageTurnHaptics = profile.pageTurnHaptics
        pageTurnAnimations = profile.pageTurnAnimations
        kerningPt = profile.kerningPt ?? ReaderMetrics.defaultKerning
        boldText = profile.boldText ?? false
        queueBackup()
    }

    /// Deletes at once (the deletion syncs as a tombstone) and offers Undo
    /// (#169), which saves the profile again, newer than its tombstone, and
    /// makes it active again if it was.
    private func deleteProfile(_ name: String) {
        let deleted = profiles.first { $0.name == name }
        let wasActive = activeProfileName == name
        var list = profiles
        list.removeAll { $0.name == name }
        if activeProfileName == name {
            activeProfileName = "Default"
            if let defaultProf = list.first(where: { $0.name == "Default" }) {
                selectProfile(defaultProf)
            } else {
                selectProfile(ReaderProfile.defaultProfiles[0])
            }
        }
        saveProfiles(list)
        queueBackup()
        guard let deleted else { return }
        UndoCenter.shared.offer(String(localized: "Deleted profile “\(name)”"), host: undoHost) {
            restoreProfile(deleted, makeActive: wasActive)
        }
    }

    private func restoreProfile(_ profile: ReaderProfile, makeActive: Bool) {
        var list = profiles
        guard !list.contains(where: { $0.name.localizedCaseInsensitiveCompare(profile.name) == .orderedSame }) else { return }
        list.append(profile)
        saveProfiles(list)
        if makeActive { selectProfile(profile) }
        queueBackup()
    }

    private func saveNewProfile(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if profiles.contains(where: { $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            errorMessage = "A profile named \"\(trimmed)\" already exists."
            showingErrorAlert = true
            return
        }
        activeProfileName = trimmed
        saveCurrentToActiveProfile()
    }

    /// Renames a profile in place (#193); the old name syncs as a tombstone.
    /// Unlike selecting a profile, it leaves the settings on screen alone.
    private func renameProfile(_ current: String, to newName: String) {
        switch ReaderProfile.renaming(current, to: newName, in: profiles) {
        case .unchanged:
            return
        case .nameTaken(let name):
            errorMessage = "A profile named \"\(name)\" already exists."
            showingErrorAlert = true
        case .renamed(let list, let name):
            saveProfiles(list)
            if activeProfileName == current { activeProfileName = name }
            queueBackup()
            UIAccessibility.post(notification: .announcement, argument: "Renamed to \(name)")
        }
    }

    private func overwriteProfile(_ name: String) {
        var list = profiles
        if let idx = list.firstIndex(where: { $0.name == name }) {
            list[idx].themeRaw = themeRaw
            list[idx].fontFamilyRaw = fontFamilyRaw
            list[idx].widthPercent = widthPercent
            list[idx].modeRaw = modeRaw
            list[idx].fontSizePt = fontSizePt
            list[idx].lineSpacingPt = lineSpacingPt
            list[idx].paragraphSpacingPt = paragraphSpacingPt
            list[idx].pageTurnHaptics = pageTurnHaptics
            list[idx].pageTurnAnimations = pageTurnAnimations
            list[idx].kerningPt = kerningPt
            list[idx].boldText = boldText
            saveProfiles(list)
            queueBackup()
        }
    }

    private func saveProfiles(_ list: [ReaderProfile]) {
        // Diffing against the stored JSON stamps edits and tombstones removed
        // names, so deletions survive the cloud merge in publishLocalProfiles.
        let json = ReaderProfile.saveProfiles(list, previousJSON: profilesJSON)
        profilesJSON = json
        ReaderProfileSyncStore.publishLocalProfiles(json)
    }

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeRaw) ?? .system }
    private var fontFamily: ReaderFontFamily { ReaderFontFamily(rawValue: fontFamilyRaw) ?? .newYork }
    private var mode: ReadingMode { ReadingMode(rawValue: modeRaw) ?? .continuous }
    private var fontSize: CGFloat { CGFloat(fontSizePt) / CGFloat(zoomScale) }
    private var lineSpacing: CGFloat { CGFloat(lineSpacingPt) / CGFloat(zoomScale) }
    private var paragraphSpacing: CGFloat { CGFloat(paragraphSpacingPt) / CGFloat(zoomScale) }
    private var kerning: CGFloat { CGFloat(kerningPt) / CGFloat(zoomScale) }
    /// Story text is bold: the Bold text setting, or the system's Bold Text.
    private var drawsBold: Bool { ReaderMetrics.drawsBold(boldText, legibilityWeight: legibilityWeight) }
    private var systemBoldText: Bool { legibilityWeight == .bold }

    init(title: String, author: String, chapters: [AO3ChapterPayload], summary: AO3WorkSummary? = nil) {
        ReaderProfile.migrateLegacySettingsIfNeeded()
        self.title = title
        self.author = author
        self.authorUsername = summary?.authorUsername ?? ""
        self.chapters = chapters.map(ReaderChapterText.cleaned)
        self.summary = summary
    }

    init(work: Work, currentChapter: Binding<Int>? = nil, newChapters: NewChaptersNotice? = nil) {
        ReaderProfile.migrateLegacySettingsIfNeeded()
        self.currentChapter = currentChapter
        self.newChapters = newChapters
        self.title = work.title
        self.author = work.authorName
        self.authorUsername = work.authorUsername
        self.chapters = work.chapters
            .sorted(by: { $0.index < $1.index })
            .map { ReaderChapterText.cleaned($0.payload) }
        self.summary = work.workSummary
    }

    init(payload: AO3WorkPayload, currentChapter: Binding<Int>? = nil) {
        ReaderProfile.migrateLegacySettingsIfNeeded()
        self.currentChapter = currentChapter
        self.title = payload.summary.title
        self.author = payload.summary.author
        self.authorUsername = payload.summary.authorUsername
        self.chapters = payload.chapters.map(ReaderChapterText.cleaned)
        self.summary = payload.summary
    }

    /// "Show images in stories", limited by the mature filter: with it on,
    /// Mature and Explicit works stay text-only (#172, see
    /// `ContentFilter.allowsStoryImages(rating:filterMature:)`).
    /// Every convertParagraphs/speechParagraphs call in the reader must pass
    /// this same flag or paragraph indices (anchors, TTS karaoke, progress)
    /// drift between modes.
    private var showImages: Bool {
        showImagesSetting && ContentFilter.allowsStoryImages(rating: summary?.rating, filterMature: filterMature)
    }

    /// The chapter the reader is actually on: the visible one in continuous
    /// scroll, the selected page in paginated / page-by-page.
    private var effectiveChapterIndex: Int {
        mode == .continuous ? visibleChapterIndex : selectedChapterIndex
    }

    /// Shows a chapter from its top (the Chapters menu, narration). The paged
    /// modes follow `selectedChapterIndex`. Continuous scroll jumps on
    /// `continuousJump`, so picking the chapter `selectedChapterIndex` still
    /// holds after you've scrolled away from it scrolls back to it (#163).
    private func jump(toChapter index: Int) {
        selectedChapterIndex = index
        visibleChapterIndex = index
        continuousJump &+= 1
    }

    /// Push the current chapter up to a parent (for its Comments action).
    private func reportCurrentChapter() {
        currentChapter?.wrappedValue = effectiveChapterIndex
    }

    /// The Aa menu's New Profile and Rename prompts and their error, presented from the
    /// reader itself rather than the menu's toolbar item: anchored there, the
    /// prompt never appeared on iPhone Duo's vertical toolbar strip. Kept off
    /// the main reader chain so the SwiftUI type-checker stays within budget.
    private struct ProfileAlertsModifier: ViewModifier {
        @Binding var showingNewProfile: Bool
        @Binding var newProfileName: String
        @Binding var showingError: Bool
        let errorMessage: String
        let save: (String) -> Void
        @Binding var renamingProfile: String?
        @Binding var renameText: String
        let rename: (String, String) -> Void
        /// ReaderLayoutTests' way to the prompt where the Aa menu won't open
        /// under XCUITest (Xcode Cloud's folded iPhone Duo, though it opens
        /// there by hand, on the simulator and a real Duo; #279): demo mode with
        /// -demoNewProfileButton only. Remove it once a newer iOS 27.x keeps
        /// the menu open under XCUITest.
        private static let testButton = FanficlyApp.isDemoMode
            && ProcessInfo.processInfo.arguments.contains("-demoNewProfileButton")
        func body(content: Content) -> some View {
            content
                // In the middle of the page, clear of the status bar's corner.
                .overlay {
                    if Self.testButton {
                        Button {
                            newProfileName = ""
                            showingNewProfile = true
                        } label: {
                            Color.clear
                                .frame(width: 60, height: 60)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("New Profile (test)")
                        .accessibilityIdentifier("reader.newProfileTestButton")
                    }
                }
                .alert("New Profile", isPresented: $showingNewProfile) {
                    TextField("Profile Name", text: $newProfileName)
                    Button("Cancel", role: .cancel) { }
                    Button("Save") { save(newProfileName) }
                } message: {
                    Text("Enter a name for this reader settings configuration profile.")
                }
                .alert("Rename Profile",
                       isPresented: Binding(get: { renamingProfile != nil },
                                            set: { if !$0 { renamingProfile = nil } }),
                       presenting: renamingProfile) { current in
                    TextField("Profile Name", text: $renameText)
                    Button("Cancel", role: .cancel) { }
                    Button("Rename") { rename(current, renameText) }
                } message: { current in
                    Text("Enter a new name for \"\(current)\".")
                }
                .alert(errorMessage, isPresented: $showingError) {
                    Button("OK", role: .cancel) { }
                }
        }
    }

    /// Reports the current chapter on change + first appearance, kept off the
    /// main reader chain so the SwiftUI type-checker stays within budget.
    private struct ChapterReportModifier: ViewModifier {
        let chapter: Int
        let report: () -> Void
        func body(content: Content) -> some View {
            content
                .onChange(of: chapter) { _, _ in report() }
                .onAppear { report() }
        }
    }

    /// Find in this work (#183): the sheet, and ⌘F from the Reader menu
    /// through a focused scene value. Owned by the reader, not the Aa menu,
    /// whose content is gone by the time a sheet would present.
    private struct FindPresentationModifier: ViewModifier {
        @Binding var showingFind: Bool
        @Binding var query: String
        let chapters: [AO3ChapterPayload]
        let includeImages: Bool
        let select: (WorkFind.Match) -> Void

        func body(content: Content) -> some View {
            content
                .onScreenSceneValue(\.findInWork, FindInWorkAction { showingFind = true })
                .sheet(isPresented: $showingFind) {
                    WorkFindView(chapters: chapters, includeImages: includeImages,
                                 query: $query, onSelect: select)
                }
        }
    }

    /// "Nothing to read aloud in this chapter" (#199), owned by the reader
    /// rather than the Aa menu that starts Listen, whose content is gone by
    /// the time an alert would present.
    private struct NothingToReadAloudAlert: ViewModifier {
        @Binding var isPresented: Bool

        func body(content: Content) -> some View {
            content
                .alert("Nothing to read aloud in this chapter", isPresented: $isPresented) {
                    Button("OK", role: .cancel) { }
                }
        }
    }

    /// Reader lifecycle, lifted out of the main body chain so it type-checks
    /// independently. Keeps the screen awake while reading, tears down speech on
    /// exit, and drives the Stats active-reading timer: start on appear and when
    /// the app returns to `.active` while this reader is visible, flush on
    /// disappear and when it leaves (`leaveActive` keeps timing narration that's
    /// still playing, #161).
    private struct ReaderLifecycleModifier: ViewModifier {
        let keepScreenAwake: Bool
        let scenePhase: ScenePhase
        let applyKeepScreenAwake: (Bool) -> Void
        let startTimer: () -> Void
        let flushTimer: () -> Void
        let leaveActive: () -> Void
        let scenePhaseChanged: (ScenePhase) -> Void
        let stopSpeech: () -> Void
        let readerClosed: () -> Void

        /// Whether this reader is actually on screen. A reader left in the
        /// NavigationStack under a pushed view (author page, another reader)
        /// still receives scenePhase changes; without this check every return
        /// to `.active` would restart its timer and record phantom reading
        /// time — two stacked readers double-counting the same wall-clock span.
        @State private var isVisible = false

        func body(content: Content) -> some View {
            content
                .onAppear {
                    isVisible = true
                    applyKeepScreenAwake(keepScreenAwake)
                    startTimer()
                }
                // Only while on screen: narration stopping as the reader
                // leaves flips this, and a hidden reader mustn't hold the
                // screen for the page pushed over it.
                .onChange(of: keepScreenAwake) { _, on in if isVisible { applyKeepScreenAwake(on) } }
                .onChange(of: scenePhase) { _, newPhase in
                    scenePhaseChanged(newPhase)
                    if newPhase == .active {
                        if isVisible { startTimer() }
                    } else {
                        leaveActive()
                    }
                }
                .onDisappear {
                    isVisible = false
                    stopSpeech()
                    applyKeepScreenAwake(false)
                    flushTimer()
                    readerClosed()
                }
        }
    }

    var body: some View {
        let scheme = theme.preferredColorScheme ?? systemColorScheme
        let fg = theme.foreground(for: scheme)
        let bg = theme.background(for: scheme)

        Group {
            switch mode {
            case .continuous: continuousBody(fg: fg, bg: bg)
            case .paginated:  paginatedBody(fg: fg, bg: bg)
            case .pageByPage: pageByPageBody(fg: fg, bg: bg)
            }
        }
        // Hiding or showing the controls doesn't slide the page about: while
        // they're hidden it keeps the place it had with them up, whatever the
        // status bar and the toolbar strip do to the space around it. In
        // page-by-page it also takes the empty bar's room at the top, so the
        // page grows into it (its first words stay put) instead of leaving a
        // blank band; the scrolling modes already run under it
        // (scrollClipDisabled). Not iPhone Duo's open book, whose pages are
        // pinned under the bar already (bookTopShift).
        // The narration bar coming or going changes the area for real.
        // With Page number in full screen off, the footer goes too and the
        // page grows into its room at the bottom the same way (fillsBottom).
        .modifier(HoldStillWhileHidden(hidden: isUIMinimized, layout: AnyHashable(speech.isActive),
                                       fillsTop: mode == .pageByPage && !duoBookLayout,
                                       fillsBottom: mode == .pageByPage && !fullScreenPageNumber,
                                       sidebarClosed: statusBar?.sidebarClosed ?? false))
        // Floating narration controls when "Listen" is active. With the page
        // footer dropped for full screen, no spacing either: an empty inset
        // still kept the system's default spacing (8 pt) above the bottom.
        .safeAreaInset(edge: .bottom,
                       spacing: mode == .pageByPage && isUIMinimized && !fullScreenPageNumber
                                && !speech.isActive ? 0 : nil) {
            Group {
                if speech.isActive {
                    narrationBar(fg: fg, bg: bg)
                } else if mode == .pageByPage && (fullScreenPageNumber || !isUIMinimized) {
                    // Kept in full screen too, showing only the page number (as
                    // Apple Books does), so its room never changes and the pages
                    // never re-flow when the controls toggle. With Page number
                    // in full screen off it goes with the other controls, and
                    // the page takes its room (HoldStillWhileHidden.fillsBottom).
                    pageFooterBar(fg: fg, bg: bg)
                }
            }
            .ignoresSafeArea(.container, edges: sideColumn.edges)
        }
        // The reader has no text input, so it must never reserve room for the
        // keyboard. Without this, focus landing on the page (it's
        // `.focusable()` for hardware arrow-key turns, see
        // ReaderKeyPressModifier), e.g. on returning from the background,
        // can leave iOS holding a phantom keyboard safe-area inset with no
        // keyboard on screen. Applied outside the bottom bars, not just the
        // page: inside, the page footer / narration bar still rode up on the
        // phantom inset, with a keyboard-high blank band under it, and
        // page-by-page measured its pages for the squashed area above it.
        // The home-indicator inset is unaffected.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        // On iPhone Duo the page runs under the side column of status bar
        // and toolbar strip, which floats over it, as in Apple Books (one page
        // on screen: see RunUnderSideColumn).
        .modifier(RunUnderSideColumn(controlsHidden: isUIMinimized, column: $sideColumn,
                                              reported: $reportedColumn))
        // Paint the nav bar with the reader's own background so it blends into
        // the page instead of showing the default translucent gray material.
        .toolbarColorScheme(theme.preferredColorScheme, for: .navigationBar)
        .toolbarBackground(bg, for: .navigationBar)
        // Full screen works as Apple Books does: one tap on the page's middle
        // shows or hides every control at once (the toolbar's items, the
        // system back button, the status bar, the page footer's details), and
        // with them hidden nothing is left on screen. The bar itself stays,
        // empty and see-through, and the text runs up under it (see
        // HoldStillWhileHidden). The hosting screen drops its own items via
        // ReaderFullScreenKey, and RootView the split view's sidebar button
        // (through StatusBarVisibility).
        .toolbarBackground(duoBookLayout || isUIMinimized ? .hidden : .visible,
                           for: .navigationBar)
        .navigationBarBackButtonHidden(isUIMinimized)
        .statusBarHidden(isUIMinimized)
        .onChange(of: isUIMinimized, initial: true) { _, hidden in statusBar?.hidden = hidden }
        .onAppear { statusBar?.hidden = isUIMinimized }
        .onDisappear { statusBar?.hidden = false }
        .preference(key: ReaderFullScreenKey.self, value: isUIMinimized)
        .toolbar {
            if !isUIMinimized {
                if chapters.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) { chaptersMenu }
                }
                ToolbarItem(placement: .topBarTrailing) { typographyMenu }
            }
        }
        // Chapters can arrive after narration started; the chapter-end
        // handler should see them (see narrate(chapter:from:)).
        .onChange(of: chapters.count) { _, _ in
            if speech.isActive { wireNarrationCallbacks() }
        }
        // Keep a parent informed of the chapter being read (for its Comments
        // action). A ViewModifier so its onChange/onAppear are type-checked
        // outside this already-long chain (which otherwise times out).
        .modifier(ChapterReportModifier(chapter: effectiveChapterIndex, report: reportCurrentChapter))
        // The Aa menu's New Profile prompt, owned here rather than by the menu.
        .modifier(ProfileAlertsModifier(
            showingNewProfile: $showingNewProfileAlert,
            newProfileName: $newProfileName,
            showingError: $showingErrorAlert,
            errorMessage: errorMessage,
            save: { saveNewProfile(name: $0) },
            renamingProfile: $renamingProfile,
            renameText: $renameText,
            rename: { renameProfile($0, to: $1) }
        ))
        // Screen-awake + speech teardown + the Stats active-reading timer, all
        // in one ViewModifier so this long body chain stays within the
        // type-checker's budget (see ChapterReportModifier for the same reason).
        .modifier(ReaderLifecycleModifier(
            keepScreenAwake: holdsScreenAwake,
            scenePhase: scenePhase,
            applyKeepScreenAwake: { applyKeepScreenAwake($0) },
            startTimer: { startReadingTimer() },
            flushTimer: { recordReadingSpan(restart: false) },
            // Listening goes on in the background and counts as reading time
            // (#161), so narration that's playing keeps the span going.
            leaveActive: { recordReadingSpan(restart: speech.isPlaying) },
            scenePhaseChanged: { currentScenePhase = $0 },
            stopSpeech: { speech.stop() },
            readerClosed: {
                ReviewPrompter.shared.readerClosed(stats: { ReadingStatsStore.snapshots(in: modelContext) })
            }
        ))
        .onChange(of: themeRaw) { _, _ in queueBackup() }
        .onChange(of: fontFamilyRaw) { _, _ in queueBackup() }
        .onChange(of: widthPercent) { _, _ in queueBackup() }
        .onChange(of: modeRaw) { _, _ in queueBackup() }
        .onChange(of: fontSizePt) { _, _ in queueBackup() }
        .onChange(of: lineSpacingPt) { _, _ in queueBackup() }
        .onChange(of: paragraphSpacingPt) { _, _ in queueBackup() }
        .onChange(of: pageTurnHaptics) { _, _ in queueBackup() }
        .onChange(of: pageTurnAnimations) { _, _ in queueBackup() }
        .onChange(of: kerningPt) { _, _ in queueBackup() }
        .onChange(of: boldText) { _, _ in queueBackup() }
        .modifier(ReaderKeyPressModifier(
            mode: mode,
            isReaderFocused: $isReaderFocused,
            perform: { performKeyAction($0) },
            showControls: {
                guard isUIMinimized else { return false }
                toggleChromeAccessibly()
                return true
            },
            find: { showingFind = true },
            command: { performCommandKey($0) }
        ))
        // The Reader menu's Previous / Next Chapter and Listen (iPad, Mac),
        // not while Find's sheet is up (its field keeps ⌘← / ⌘→).
        .onScreenSceneValue(\.readerMenu, showingFind ? nil : readerMenuActions)
        .modifier(FindPresentationModifier(
            showingFind: $showingFind,
            query: $findQuery,
            chapters: chapters,
            includeImages: showImages,
            select: { showFindMatch($0.anchor, offset: $0.offset) }
        ))
        .modifier(NothingToReadAloudAlert(isPresented: $showingNothingToReadAloud))
        #if !targetEnvironment(macCatalyst)
        .modifier(VolumeButtonPageTurnModifier(
            enabled: volumeButtonsTurnPages,
            speaking: speech.isActive,
            scenePhase: scenePhase,
            turn: { turnLikePageKeys(forward: $0) }
        ))
        #endif
    }

    /// A volume button press with "Volume buttons turn pages" on, or the
    /// Reader menu's Next / Previous Page: forward or back as Page Down /
    /// Page Up would (a page, a chapter's screenful, or a screen of
    /// continuous scroll).
    private func turnLikePageKeys(forward: Bool) {
        guard let action = ReaderKeyAction.action(for: forward ? .pageDown : .pageUp,
                                                  shift: false, otherModifiers: false, mode: mode)
        else { return }
        performKeyAction(action)
    }

    /// A turn or scroll key from a keyboard or a Bluetooth page turner.
    private func performKeyAction(_ action: ReaderKeyAction) {
        switch action {
        case .turnPage(let forward): turnPageByPage(forward: forward)
        case .turnChapter(let forward): turnPage(forward: forward)
        case .scrollScreen(let forward): keyScroll(forward: forward, screenful: true)
        case .scrollLine(let forward): keyScroll(forward: forward, screenful: false)
        case .chapterEdge(let end): goToChapterEdge(end: end)
        }
    }

    /// ⌘← / ⌘→ and ⌘L, from the reader's own keys on iPhone or the Reader
    /// menu on iPad and the Mac.
    private func performCommandKey(_ key: ReaderCommandKey) {
        switch key {
        case .chapter(let forward): turnChapterAnnounced(forward: forward)
        case .listen: toggleListening()
        }
    }

    private var readerMenuActions: ReaderMenuActions {
        let order = chapters.map(\.index)
        let current = effectiveChapterIndex
        return ReaderMenuActions(
            hasPreviousChapter: ChapterTracking.adjacentChapter(in: order, current: current, forward: false) != nil,
            hasNextChapter: ChapterTracking.adjacentChapter(in: order, current: current, forward: true) != nil,
            isListening: speech.isActive,
            turnChapter: { turnChapterAnnounced(forward: $0) },
            turnPage: { turnLikePageKeys(forward: $0) },
            toggleListening: { toggleListening() })
    }

    /// The next or previous chapter from its top, in every reading mode (as
    /// the Chapters menu does), announced for VoiceOver as on Windows.
    private func turnChapterAnnounced(forward: Bool) {
        guard let target = ChapterTracking.adjacentChapter(in: chapters.map(\.index),
                                                           current: effectiveChapterIndex, forward: forward)
        else { return }
        jump(toChapter: target)
        UIAccessibility.post(notification: .pageScrolled,
                             argument: "Chapter \(target) of \(chapters.count)")
    }

    /// Home / End: the first or last page of the chapter (page-by-page), or
    /// the top or bottom of it (the scrolling modes), as on Windows.
    private func goToChapterEdge(end: Bool) {
        switch mode {
        case .pageByPage:
            guard let target = ReaderChapterEdge.pageId(in: paginatedPages, selected: selectedPageId,
                                                        end: end, spreads: spreadLayout != nil)
            else { return }
            updatePageSelection(target)
        case .paginated:
            guard let scrollView = keyScrollViews[selectedChapterIndex] else { return }
            let inset = scrollView.adjustedContentInset
            let top = -inset.top
            let y = end ? max(scrollView.contentSize.height + inset.bottom - scrollView.bounds.height, top) : top
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: y), animated: pageTurnAnimations)
        case .continuous:
            if end {
                continuousEndChapter = visibleChapterIndex
                continuousEndJump &+= 1
            } else {
                jump(toChapter: visibleChapterIndex)
            }
        }
    }

    /// Listen to the chapter, or stop: the Aa menu's Listen item, ⌘L.
    private func toggleListening() {
        if speech.isActive {
            speech.stop()
            listeningChapter = nil
        } else {
            startNarration()
        }
    }

    /// Moves the visible scroll view: continuous scroll's, or swipe by
    /// chapter's current page, which turns the chapter when a screenful
    /// finds it already at its edge (as on Windows; a line scroll never turns).
    private func keyScroll(forward: Bool, screenful: Bool) {
        let paged = mode == .paginated
        let id = paged ? selectedChapterIndex : ReaderScrollViews.continuous
        guard let scrollView = keyScrollViews[id] else { return }
        let inset = scrollView.adjustedContentInset
        guard let target = ReaderKeyScroll.targetOffset(
            current: scrollView.contentOffset.y,
            viewportHeight: scrollView.bounds.height,
            contentHeight: scrollView.contentSize.height,
            insetTop: inset.top, insetBottom: inset.bottom,
            forward: forward, screenful: screenful)
        else {
            if paged && screenful { turnPage(forward: forward) }
            return
        }
        // Line steps are instant, as on Windows, so a held key scrolls smoothly.
        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target),
                                    animated: screenful && pageTurnAnimations)
    }

    private func queueBackup() {
        iCloudSyncManager.shared.queueBackup(context: modelContext)
    }

    /// "Keep screen awake", except while Listen plays (#182): bedtime
    /// listening lets the screen lock, and a chapter the sleep timer paused
    /// keeps it free to lock until you play again.
    private var holdsScreenAwake: Bool {
        keepScreenAwake && !speech.isPlaying && !speech.pausedBySleepTimer && !listenedToEnd
    }

    /// Disables the system idle timer so the display stays awake while reading.
    /// Always passes `false` on exit to hand control back to the OS.
    private func applyKeepScreenAwake(_ enabled: Bool) {
        UIApplication.shared.isIdleTimerDisabled = enabled
    }

    // MARK: - Narration (text-to-speech)

    /// Lives at the top of the typography (Aa) menu rather than as its own
    /// toolbar icon — the reader's nav bar already carries several actions and
    /// the live controls live in the bottom bar once playback starts.
    @ViewBuilder
    private var listenMenuButton: some View {
        Button {
            toggleListening()
        } label: {
            Label(speech.isActive ? "Stop listening" : "Listen to chapter",
                  systemImage: speech.isActive ? "stop.circle" : "headphones")
        }
    }

    private func startNarration() {
        // Speech paragraphs are index-aligned with the rendered ones, so pick up
        // from your live reading position. `currentAnchor` carries both the
        // chapter and paragraph you're on (across all three reading modes), so
        // prefer it; fall back to the effective chapter from the top when no
        // anchor has been sampled yet.
        if let anchor = currentAnchor {
            narrate(chapter: anchor.chapter, from: anchor.paragraph, byHand: true)
        } else {
            narrate(chapter: effectiveChapterIndex, from: 0, byHand: true)
        }
    }

    /// Jump narration to a specific chapter (from its top), keeping the visible
    /// page in sync so the reader follows along.
    private func narrate(toChapter index: Int) {
        guard index != listeningChapter else { return }
        // Picking a chapter isn't the chapter running out: a sleep pause
        // that's pending mustn't hold it paused at its start.
        if speech.sleepPausePending { speech.setSleepTimer(nil) }
        jump(toChapter: index)
        narrate(chapter: index, from: 0)
    }

    private func narrate(chapter index: Int, from paragraph: Int, byHand: Bool = false) {
        guard let chapter = chapters.first(where: { $0.index == index }) else { return }
        let paragraphs = HTMLToAttributed.speechParagraphs(chapter.bodyHTML, includeImages: showImages)
        // Started by hand on a chapter with nothing to speak (only images):
        // say so and stay on this page, rather than doing nothing or carrying
        // the reader off to a later chapter (#199).
        if byHand, HTMLToAttributed.spokenIndices(paragraphs).isEmpty {
            showingNothingToReadAloud = true
            return
        }
        let label = chapter.title.isEmpty ? "Chapter \(index)" : "Chapter \(index): \(chapter.title)"
        listenedToEnd = false
        listeningChapter = index
        wireNarrationCallbacks()
        // Reached while listening (the last chapter ran out, or picked from the
        // Listen bar), a chapter with nothing to speak (only images) rolls on
        // to the next, rather than leaving the last chapter's text loaded
        // under this chapter's number.
        if !speech.play(paragraphs: paragraphs,
                        workTitle: title, author: author, language: summary?.language ?? "",
                        chapterLabel: label, from: paragraph) {
            advanceNarration()
        }
    }

    /// The controller calls these directly, not through an observed change, so
    /// they run with the app in the background or the phone locked. Rewired
    /// when `chapters` grows, since each closure holds a copy of this view.
    private func wireNarrationCallbacks() {
        // When the chapter finishes, roll on to the next (or stop).
        speech.onChapterFinished = { advanceNarration() }
        speech.onParagraphStarted = { narrationStarted(paragraph: $0) }
        speech.onPlayingChanged = { narrationPlayingChanged($0) }
    }

    /// In the background the narrated paragraph is the reading place, so the
    /// widget, synced progress and a reader iOS relaunches after ending the
    /// app all follow listening (#161). On screen the page's own tracking
    /// saves it: the karaoke scroll follows narration, and swiping to another
    /// chapter to read there keeps that chapter as the place. Saves are
    /// throttled like scrolling's.
    private func narrationStarted(paragraph: Int) {
        // Only in the background: Control Center or the app switcher over
        // the reader (.inactive) leaves the page on screen as the place.
        guard currentScenePhase == .background, let chapter = listeningChapter else { return }
        let anchor = ReadingAnchor(chapter: chapter, paragraph: paragraph)
        currentAnchor = anchor
        saveProgress(anchor)
    }

    /// Listening counts as reading time (#161). In the foreground the reader's
    /// own timer runs, narration or not; in the background only narration
    /// that's playing is timed, so pausing it on the lock screen (or a call
    /// interrupting it) ends the span and playing again starts a new one.
    private func narrationPlayingChanged(_ playing: Bool) {
        guard currentScenePhase != .active else { return }
        if playing {
            startReadingTimer()
        } else {
            recordReadingSpan(restart: false)
            // The last paragraph heard may have fallen inside the save
            // throttle; iOS can end the app any time from here.
            persistNow()
        }
    }

    private func advanceNarration() {
        guard let current = listeningChapter,
              let target = ChapterTracking.adjacentChapter(in: chapters.map(\.index),
                                                           current: current, forward: true) else {
            listenedToEnd = true
            speech.stop()
            listeningChapter = nil
            return
        }
        // Follow along visually so the page tracks what's being read.
        jump(toChapter: target)
        narrate(chapter: target, from: 0)
    }

    private func narrationBar(fg: Color, bg: Color) -> some View {
        HStack(spacing: 16) {
            Button { speech.skipBackward() } label: { Image(systemName: "backward.fill") }
                .accessibilityLabel("Previous paragraph")
                .accessibilityInputLabels(["Previous paragraph", "Rewind"])
            Button { speech.togglePlayPause() } label: {
                Image(systemName: speech.isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
            }
            .accessibilityLabel(speech.isPlaying ? "Pause" : "Play")
            .accessibilityInputLabels(speech.isPlaying ? ["Pause", "Play pause"] : ["Play", "Play pause"])
            Button { speech.skipForward() } label: { Image(systemName: "forward.fill") }
                .accessibilityLabel("Next paragraph")
                .accessibilityInputLabels(["Next paragraph", "Skip"])

            if chapters.count > 1 {
                Menu {
                    Picker("Chapter", selection: chapterNarrationBinding) {
                        ForEach(chapters, id: \.index) { ch in
                            Text(ch.title.isEmpty ? "Chapter \(ch.index)"
                                                  : "Chapter \(ch.index): \(ch.title)")
                                .tag(ch.index)
                        }
                    }
                } label: {
                    narrationStatus(fg: fg, showChevron: true)
                }
                .foregroundStyle(fg)
                .accessibilityHint("Choose a chapter to listen to.")
            } else {
                narrationStatus(fg: fg, showChevron: false)
            }
            Spacer()

            // Speaking rate selection menu
            Menu {
                ForEach([0.5, 0.8, 1.0, 1.2, 1.5, 1.8, 2.0], id: \.self) { rate in
                    Button {
                        speech.rateMultiplier = rate
                    } label: {
                        HStack {
                            Text(String(format: "%.1f×", rate))
                            if abs(speech.rateMultiplier - rate) < 0.05 {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                Text(String(format: "%.1f×", speech.rateMultiplier))
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(fg.opacity(0.12))
                    .cornerRadius(5)
            }
            .accessibilityLabel("Speaking rate")
            // It shows only "1.0×": give Voice Control words to say.
            .accessibilityInputLabels(["Speaking rate", "Speed", "Rate"])
            .accessibilityValue(String(format: "%.1f times normal speed", speech.rateMultiplier))

            sleepTimerMenu

            Button {
                speech.stop()
                listeningChapter = nil
            } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(fg.opacity(0.45))
            }
            .accessibilityLabel("Stop listening")
            .accessibilityInputLabels(["Stop listening", "Stop"])
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(bg)
        .overlay(alignment: .top) {
            Rectangle().fill(fg.opacity(0.12)).frame(height: 0.5)
        }
    }

    /// The narration bar's sleep timer (#182): pause after the paragraph being
    /// spoken once 15, 30 or 60 minutes are up, or at the end of the chapter.
    private var sleepTimerMenu: some View {
        Menu {
            Section {
                Picker("Sleep timer", selection: Binding(
                    get: { speech.sleepTimer },
                    set: { speech.setSleepTimer($0) }
                )) {
                    Text("Off").tag(SleepTimer?.none)
                    ForEach(SleepTimer.choices, id: \.self) { timer in
                        Text(timer.title).tag(Optional(timer))
                    }
                }
                .pickerStyle(.inline)
            } header: {
                Text(sleepTimerStatus ?? "Pause listening after")
            }
        } label: {
            Image(systemName: speech.sleepTimer == nil ? "moon.zzz" : "moon.zzz.fill")
        }
        .accessibilityLabel("Sleep timer")
        .accessibilityInputLabels(["Sleep timer", "Timer"])
        .accessibilityValue(sleepTimerStatus ?? "Off")
    }

    /// When the sleep timer will pause narration, for the menu and VoiceOver.
    private var sleepTimerStatus: String? {
        if speech.sleepPausePending { return "Pausing after this paragraph" }
        if let deadline = speech.sleepDeadline {
            return "Pauses at \(deadline.formatted(date: .omitted, time: .shortened))"
        }
        if speech.sleepTimer == .endOfChapter { return "Pauses at the end of the chapter" }
        return nil
    }

    /// The chapter label + "¶ x / y" readout shown in the narration bar.
    /// `showChevron` hints that it's a tappable chapter picker.
    private func narrationStatus(fg: Color, showChevron: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Text(speech.chapterLabel)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if showChevron {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(fg.opacity(0.6))
                }
            }
            Text("¶ \(speech.spokenPosition) / \(speech.spokenCount)")
                .font(.caption2)
                .foregroundStyle(fg.opacity(0.6))
        }
        // "¶ 3 / 40" reads as "pilcrow sign" to VoiceOver — speak it properly.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Now reading")
        // Voice Control: the bar shows the chapter, so its label works too.
        .accessibilityInputLabels(["Now reading", speech.chapterLabel])
        .accessibilityValue("\(speech.chapterLabel), paragraph \(speech.spokenPosition) of \(speech.spokenCount)")
    }

    /// Drives the narration-bar chapter Picker: reads the chapter being read
    /// aloud, and on selection jumps narration to the picked chapter.
    private var chapterNarrationBinding: Binding<Int> {
        Binding(
            get: { listeningChapter ?? effectiveChapterIndex },
            set: { narrate(toChapter: $0) }
        )
    }

    // MARK: - Continuous

    private func continuousBody(fg: Color, bg: Color) -> some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.lg) {
                        titleHeader(fg: fg)
                            .id("__top")
                            .trackChapterOffset(index: 0, in: scrollSpace)

                        ForEach(chapters, id: \.index) { chapter in
                            VStack(alignment: .leading, spacing: Spacing.sm) {
                                if chapters.count > 1 {
                                    chapterHeader(chapter, fg: fg)
                                }
                                notesBefore(chapter, fg: fg)
                                chapterBlock(chapter, fg: fg)
                                    // End's target in continuous scroll.
                                    .overlay(alignment: .bottom) {
                                        Color.clear.frame(height: 1)
                                            .id(ChapterEndID(chapter: chapter.index))
                                            .accessibilityHidden(true)
                                    }
                                notesAfter(chapter, fg: fg)
                            }
                            .id(chapter.index)
                            .trackChapterOffset(index: chapter.index, in: scrollSpace)
                        }
                        if let newChapters {
                            NewChaptersBanner(notice: newChapters, foreground: fg)
                        }
                    }
                    .textColumn(placement(geo.size.width), in: geo.size.width)
                    .padding(.vertical, Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .background(ReaderScrollViewFinder(views: keyScrollViews, id: ReaderScrollViews.continuous))
                }
                .coordinateSpace(name: scrollSpace)
                // Full screen: the text runs edge to edge, past the home
                // indicator's inset, as it already does at the top. Clipped
                // there, it was cut off under a blank band at the bottom.
                // The scroll content still ends clear of the home indicator.
                // Not while narrating: the narration bar's background stops
                // above the home indicator, and text would show below it.
                .scrollClipDisabled(isUIMinimized && !speech.isActive)
                // Rotation, an iPhone Duo fold/unfold or a Split View resize
                // reflows the text, and the old offset would land on a
                // different paragraph — put the one you were on back on top.
                .onChange(of: geo.size.width) { old, new in
                    guard abs(old - new) > 1 else { return }
                    beginResize(width: new)
                    guard let anchor = currentAnchor else { return }
                    isRestoring = true
                    Task { await reanchor(to: anchor, proxy: proxy) }
                }
                // A one-chapter download updated with its second chapter
                // (#180) gains chapter headers above the text it shows: put
                // the paragraph you were on back on top.
                .onChange(of: chapters.count > 1) { _, _ in
                    guard let anchor = currentAnchor else { return }
                    isRestoring = true
                    Task { await reanchor(to: anchor, proxy: proxy) }
                }
                .onPreferenceChange(ChapterOffsetKey.self) { offsets in
                    if let current = ChapterTracking.currentChapter(offsets: offsets) {
                        visibleChapterIndex = current
                    }
                }
                .onPreferenceChange(ScrollAnchorKey.self) { offsets in
                    // A resize (rotation, iPhone Duo fold, Split View) reflows the
                    // text and moves every anchor without the reader scrolling;
                    // ignore it so `reanchor` restores the pre-resize paragraph.
                    if trailingAnchorSample.width == 0 { trailingAnchorSample.width = geo.size.width }
                    guard abs(trailingAnchorSample.width - geo.size.width) <= 1 else { return }
                    trailingAnchorSample.offsets = offsets
                    guard !isRestoring else { return }
                    // Reaching the very end always registers — bypassing the
                    // sample throttle — so a final flick to the bottom can't
                    // be dropped and progress can actually hit 100%.
                    if let end = endOfContentAnchor(offsets, viewportHeight: geo.size.height) {
                        lastAnchorSampleAt = Date()
                        currentAnchor = end
                        return
                    }
                    // Sample at most ~3x/sec so progress tracking never competes
                    // with the scroll for main-thread time.
                    let now = Date()
                    guard now.timeIntervalSince(lastAnchorSampleAt) > 0.35 else {
                        scheduleTrailingAnchorSample { currentAnchor = $0 }
                        return
                    }
                    lastAnchorSampleAt = now
                    if let anchor = ChapterTracking.topmostAnchor(offsets) {
                        currentAnchor = anchor
                    }
                }
                .background(bg)
                .foregroundStyle(fg)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        toggleChrome()
                    }
                )
                .accessibilityAction(named: chromeAccessibilityActionName()) {
                    toggleChromeAccessibly()
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    if chapters.count > 1 {
                        // Hidden, not removed, in full screen, so the text
                        // doesn't jump by its height when the controls toggle.
                        chapterIndicatorBar(fg: fg, bg: bg)
                            .opacity(isUIMinimized ? 0 : 1)
                            .accessibilityHidden(isUIMinimized)
                            .allowsHitTesting(!isUIMinimized)
                    }
                }
                .onChange(of: continuousJump) { _, _ in
                    let newIndex = selectedChapterIndex
                    proxy.scrollTo(newIndex, anchor: .top)
                    Task {
                        try? await Task.sleep(nanoseconds: 60_000_000)
                        proxy.scrollTo(newIndex, anchor: .top)
                    }
                }
                .onChange(of: continuousEndJump) { _, _ in
                    let target = ChapterEndID(chapter: continuousEndChapter)
                    withAnimation(pageTurnAnimations && !reduceMotion ? .default : nil) {
                        proxy.scrollTo(target, anchor: .bottom)
                    }
                    // Again once the layout settles, as a chapter jump does.
                    Task {
                        try? await Task.sleep(nanoseconds: 60_000_000)
                        proxy.scrollTo(target, anchor: .bottom)
                    }
                }
                .onChange(of: currentAnchor) { _, anchor in
                    if let anchor { saveProgress(anchor) }
                }
                .onChange(of: findJump) { _, _ in
                    guard let anchor = findTarget else { return }
                    isRestoring = true
                    let jump = findJump
                    Task { await scrollToFindMatch(anchor, jump: jump, proxy: proxy) }
                }
                // Karaoke: keep the paragraph being read aloud in view.
                .onChange(of: speech.currentParagraph) { _, _ in scrollToSpokenParagraph(proxy) }
                .onChange(of: listeningChapter) { _, _ in scrollToSpokenParagraph(proxy) }
                .task { await restoreContinuous(proxy: proxy) }
                .onDisappear { persistNow() }
            }
        }
    }

    /// Scrolls the currently-narrated paragraph toward the upper third of the
    /// viewport (continuous mode). No-op unless narration is running.
    private func scrollToSpokenParagraph(_ proxy: ScrollViewProxy) {
        guard speech.isActive, let chapter = listeningChapter else { return }
        let key = ChapterTracking.key(chapter: chapter, paragraph: speech.currentParagraph)
        withAnimation(.easeInOut(duration: 0.3)) {
            proxy.scrollTo(key, anchor: UnitPoint(x: 0.5, y: 0.32))
        }
    }

    /// Continuous scroll to a Find match. A chapter far off isn't laid out
    /// (the stack is lazy), so it's brought in first; its paragraphs render
    /// asynchronously, so the paragraph's scroll retries until it lands.
    private func scrollToFindMatch(_ anchor: ReadingAnchor, jump: Int, proxy: ScrollViewProxy) async {
        // A newer Find jump owns isRestoring from then on.
        defer { if findJump == jump { isRestoring = false } }
        if anchor.chapter != visibleChapterIndex {
            proxy.scrollTo(anchor.chapter, anchor: .top)
        }
        let key = ChapterTracking.key(chapter: anchor.chapter, paragraph: anchor.paragraph)
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard findJump == jump else { return }
            proxy.scrollTo(key, anchor: .top)
        }
    }

    private func restoreContinuous(proxy: ScrollViewProxy) async {
        let anchor = loadAnchorIfNeeded()
        guard let anchor, anchor.chapter > 1 || anchor.paragraph > 0 else { return }
        isRestoring = true
        // A Find jump meanwhile (⌘F right after opening) takes over the scroll.
        let jump = findJump
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard findJump == jump else { return }
        proxy.scrollTo(anchor.chapter, anchor: .top)
        // Paragraphs render asynchronously, so the exact paragraph id may
        // not exist yet — retry until it lands.
        let key = ChapterTracking.key(chapter: anchor.chapter, paragraph: anchor.paragraph)
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard findJump == jump else { return }
            proxy.scrollTo(key, anchor: .top)
        }
        isRestoring = false
    }

    /// Loads the saved anchor from disk the first time; afterwards returns
    /// the live in-memory anchor (so mode switches re-anchor correctly).
    private func loadAnchorIfNeeded() -> ReadingAnchor? {
        if !loadedFromDisk {
            loadedFromDisk = true
            if let id = summary?.id, let saved = ReadingProgressStore.openingAnchor(ao3Id: id, in: modelContext),
               let anchor = ChapterTracking.clampedAnchor(
                   saved, toChapters: chapters.map(\.index),
                   lastParagraph: { paragraphCount(ofChapter: $0) - 1 }) {
                if anchor != saved { clampedRestoreAnchor = anchor }
                openedAnchorGate = OpenedAnchorGate(openedAnchor: anchor)
                currentAnchor = anchor
                selectedChapterIndex = anchor.chapter
            }
        }
        return currentAnchor
    }

    private func persistNow() {
        if let currentAnchor { saveProgress(currentAnchor, force: true, syncWidgetImmediately: true) }
    }

    // MARK: - Reading-time stats

    /// Begin (or resume) timing an active reading span. A span still running
    /// (narration timed in the background, #161) is recorded first, so
    /// returning to the app doesn't drop the time listened.
    private func startReadingTimer() {
        if activeSpanStart != nil {
            recordReadingSpan(restart: true)
        } else {
            activeSpanStart = Date()
        }
    }

    /// Record the elapsed active-reading time since `activeSpanStart` into the
    /// reading-stats store, then either clear or restart the span. A single span
    /// is capped at 4 hours so a reader left foregrounded (e.g. overnight) can't
    /// inflate the totals.
    private func recordReadingSpan(restart: Bool) {
        guard let start = activeSpanStart else {
            if restart { activeSpanStart = Date() }
            return
        }
        let elapsed = Date().timeIntervalSince(start)
        activeSpanStart = restart ? Date() : nil
        guard elapsed >= 1, let summary else { return }
        let capped = min(elapsed, 4 * 3600)
        // Credit only as far as the reader has actually read, so words-read and
        // "finished" status track real progress rather than the work's length.
        let progress = currentAnchor.flatMap { anchor in
            anchor == clampedRestoreAnchor ? nil : readingProgressFraction(for: anchor)
        } ?? 0
        let justFinished = ReadingStatsStore.record(
            ao3Id: summary.id,
            title: title,
            author: author,
            fandoms: summary.fandoms,
            categories: summary.categories,
            relationships: summary.relationships,
            rating: summary.rating,
            wordCount: summary.wordCount,
            seconds: capped,
            progress: progress,
            isComplete: summary.isComplete,
            in: modelContext
        )
        if justFinished { ReviewPrompter.shared.storyFinished() }
    }

    /// Periodically persist the in-progress span so a force-quit doesn't lose a
    /// long uninterrupted session. Only flushes once the span exceeds two minutes.
    private func checkpointReadingTime() {
        guard let start = activeSpanStart, Date().timeIntervalSince(start) >= 120 else { return }
        recordReadingSpan(restart: true)
    }

    private func saveProgress(_ anchor: ReadingAnchor, force: Bool = false, syncWidgetImmediately: Bool = false) {
        // Reading on from the moved place: it's a real place again from now on.
        if anchor != clampedRestoreAnchor { clampedRestoreAnchor = nil }
        guard openedAnchorGate.allowsSave(of: anchor),
              let id = summary?.id, anchor != clampedRestoreAnchor,
              let progress = readingProgressFraction(for: anchor) else { return }
        let now = Date()
        if !force && now.timeIntervalSince(lastSaveAt) < 1.5 { return }
        lastSaveAt = now
        checkpointReadingTime()
        ReadingProgressStore.save(
            ao3Id: id,
            anchor: anchor,
            title: title,
            author: author,
            progress: progress,
            syncWidgetImmediately: syncWidgetImmediately,
            in: modelContext
        )
    }

    /// The final paragraph of the final chapter, when its top edge is on
    /// screen — i.e. the reader has reached the very end of the work — else
    /// nil. Reported as the anchor so `readingProgressFraction` reads 1.0;
    /// stride-sampled topmost anchors alone top out a viewport short of the
    /// end, leaving fully-read works stuck below the Finished threshold.
    private func endOfContentAnchor(_ offsets: [String: CGFloat], viewportHeight: CGFloat) -> ReadingAnchor? {
        guard let last = chapters.max(by: { $0.index < $1.index }) else { return nil }
        // Only count (memoized, but the first count converts the chapter)
        // once the last chapter's anchors are actually being laid out near
        // the viewport.
        let prefix = "c\(last.index)-p"
        guard offsets.keys.contains(where: { $0.hasPrefix(prefix) }) else { return nil }
        let lastParagraph = paragraphCount(ofChapter: last.index) - 1
        return ChapterTracking.endOfContentAnchor(
            offsets,
            lastChapter: last.index,
            lastParagraph: lastParagraph,
            viewportHeight: viewportHeight
        )
    }

    private func readingProgressFraction(for anchor: ReadingAnchor) -> Double? {
        ChapterTracking.progressFraction(for: anchor, chapters: chapters.map(\.index),
                                         paragraphCount: paragraphCount(ofChapter:))
    }

    /// Paragraphs in a loaded chapter as the reader renders them (0 if it
    /// isn't loaded); the conversion is cached.
    private func paragraphCount(ofChapter index: Int) -> Int {
        guard let chapter = chapters.first(where: { $0.index == index }) else { return 0 }
        return paragraphCounts.count(for: chapter, includeImages: showImages)
    }

    private func nearbyChapterIndexes(current: Int) -> Set<Int> {
        let order = chapters.map(\.index)
        var indexes: Set<Int> = [current]
        if let previous = ChapterTracking.adjacentChapter(in: order, current: current, forward: false) {
            indexes.insert(previous)
        }
        if let next = ChapterTracking.adjacentChapter(in: order, current: current, forward: true) {
            indexes.insert(next)
        }
        return indexes
    }

    private func nearbyPageIds(radius: Int) -> Set<String> {
        guard !paginatedPages.isEmpty else { return [] }
        guard let currentIndex = paginatedPages.firstIndex(where: { $0.id == selectedPageId }) else {
            return Set(paginatedPages.prefix(max(radius * 2 + 1, 1)).map(\.id))
        }

        let lower = max(0, currentIndex - radius)
        let upper = min(paginatedPages.count - 1, currentIndex + radius)
        return Set(paginatedPages[lower...upper].map(\.id))
    }

    private func chapterIndicatorBar(fg: Color, bg: Color) -> some View {
        let chapter = chapters.first(where: { $0.index == visibleChapterIndex })
        let label = chapter?.title.isEmpty == false
            ? "Chapter \(visibleChapterIndex) · \(chapter!.title)"
            : "Chapter \(visibleChapterIndex) of \(chapters.count)"
        return HStack {
            Text(label)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(fg.opacity(0.85))
            Spacer()
            Text("\(visibleChapterIndex)/\(chapters.count)")
                .font(.caption2.weight(.medium))
                .foregroundStyle(fg.opacity(0.5))
        }
        // Clear of the Duo's side column, which sits over the top of the
        // page (its camera hid the chapter count); the bar's background
        // still runs under it.
        .padding(.leading, 16 + sideColumn.leading)
        .padding(.trailing, 16 + sideColumn.trailing)
        .padding(.vertical, 7)
        .background(bg)
        .overlay(alignment: .bottom) {
            Rectangle().fill(fg.opacity(0.1)).frame(height: 0.5)
        }
        // One element instead of two loose Texts ("Chapter 3 · Title" + "3/12").
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), chapter \(visibleChapterIndex) of \(chapters.count)")
    }

    /// `notesButton`: page-by-page mode's "Notes" button under the heading
    /// (its height is in `ReaderPaginator.estimateChapterHeaderHeight`).
    private func chapterHeader(_ chapter: AO3ChapterPayload, fg: Color, notesButton: Bool = false) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Rectangle().fill(accent.opacity(0.3)).frame(height: 1)
                Text("CHAPTER \(chapter.index)")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(accent)
                    .fixedSize()
                Rectangle().fill(accent.opacity(0.3)).frame(height: 1)
            }
            if !chapter.title.isEmpty {
                Text(chapter.title)
                    .font(fontFamily.font(size: fontSize + 5, weight: .bold))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            if notesButton {
                pageNotesButton(chapter, fg: fg)
            }
        }
        .padding(.top, Spacing.xl)
        .padding(.bottom, Spacing.sm)
    }

    // MARK: - Paginated

    private func paginatedBody(fg: Color, bg: Color) -> some View {
        GeometryReader { geo in
            let activeChapterIndexes = nearbyChapterIndexes(current: selectedChapterIndex)
            TabView(selection: $selectedChapterIndex) {
                ForEach(chapters, id: \.index) { chapter in
                    if activeChapterIndexes.contains(chapter.index) {
                        paginatedPage(chapter, fg: fg)
                            // Runs under iPhone Duo's side column like the rest
                            // of the reader, as page-by-page's cells do: the page
                            // TabView is UIKit-hosted and offered each chapter
                            // only the room beside the column, so the wider
                            // page overflowed and SwiftUI centred it, drawing
                            // the text 42 pt to the left (22 pt from the edge
                            // with the controls up on the unfolded Duo).
                            .ignoresSafeArea(.container, edges: sideColumn.edges)
                            .background(PagingInsetsOff(active: !sideColumn.edges.isEmpty))
                            // Full screen: edge to edge, as continuous scroll
                            // runs (the page's own scrollClipDisabled isn't
                            // enough, since the TabView clips its pages).
                            .background(PagingClipsOff(active: isUIMinimized && !speech.isActive))
                            .tag(chapter.index)
                    } else {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .tag(chapter.index)
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: (chapters.count > 1 && !isUIMinimized) ? .automatic : .never))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .background(bg)
            .foregroundStyle(fg)
            // Tap-to-turn: tapping the left third goes to the
            // previous chapter, the right third to the next; the middle third is
            // a dead zone so taps on mid-page links/text don't flip the page. A
            // *simultaneous* spatial tap leaves the TabView's swipe paging and
            // each page's vertical scroll fully intact (a plain gesture would
            // swallow them). Disabled for single-chapter works (nothing to turn).
            .simultaneousGesture(
                TapGesture().onEnded {
                    toggleChrome()
                }
            )
            .accessibilityAction(named: "Next chapter") { accessibilityTurnChapter(forward: true) }
            .accessibilityAction(named: "Previous chapter") { accessibilityTurnChapter(forward: false) }
            .accessibilityAction(named: chromeAccessibilityActionName()) { toggleChromeAccessibly() }
            .task {
                isRestoring = true
                if let anchor = loadAnchorIfNeeded() {
                    selectedChapterIndex = anchor.chapter
                    if anchor.paragraph > 0 { pendingParagraphRestore = anchor }
                }
                let currentChapters = chapters
                let include = showImages
                Task.detached(priority: .background) {
                    for chapter in currentChapters {
                        _ = HTMLToAttributed.convertParagraphs(chapter.bodyHTML, includeImages: include)
                    }
                }
                try? await Task.sleep(nanoseconds: 200_000_000)
                isRestoring = false
            }
            .onChange(of: selectedChapterIndex) { _, chapter in
                visibleChapterIndex = chapter
                // Swiped on before a restore (a Find match's) reached its chapter.
                if let pending = pendingParagraphRestore, pending.chapter != chapter {
                    pendingParagraphRestore = nil
                }
                if !isRestoring && pendingParagraphRestore == nil {
                    let anchor = ReadingAnchor(chapter: chapter, paragraph: 0)
                    currentAnchor = anchor
                    saveProgress(anchor, force: true)
                }
            }
            // Optional light tap on a page turn (tap-to-turn or swipe), off by
            // default. Suppressed while restoring so opening a work doesn't buzz.
            .sensoryFeedback(trigger: selectedChapterIndex) { _, _ in
                (pageTurnHaptics && !isRestoring && pendingParagraphRestore == nil)
                    ? .impact(weight: .light) : nil
            }
            .onDisappear { persistNow() }
        }
    }

    /// Advances to the adjacent chapter (the unit of a "page" in paginated
    /// mode), clamped to the ends. Used by the tap-to-turn zones; the TabView
    /// animates the selection change into a page slide.
    private func turnPage(forward: Bool) {
        let order = chapters.map(\.index)
        guard let target = ChapterTracking.adjacentChapter(in: order, current: selectedChapterIndex, forward: forward)
        else { return }
        selectedChapterIndex = target
    }

    private func paginatedPage(_ chapter: AO3ChapterPayload, fg: Color) -> some View {
        GeometryReader { geo in
            ScrollViewReader { pageProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        if chapter.index == chapters.first?.index {
                            titleHeader(fg: fg)
                        }
                        if chapters.count > 1 {
                            chapterHeader(chapter, fg: fg)
                        }
                        notesBefore(chapter, fg: fg)
                        chapterBlock(chapter, fg: fg)
                        notesAfter(chapter, fg: fg)
                        if let newChapters, chapter.index == chapters.last?.index {
                            NewChaptersBanner(notice: newChapters, foreground: fg)
                        }
                    }
                    .textColumn(placement(geo.size.width), in: geo.size.width)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, chapters.count > 1 ? 56 : Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .background(ReaderScrollViewFinder(views: keyScrollViews, id: chapter.index))
                }
                // Each page has its own scroll space; the handler below only sees
                // this page's paragraph anchors.
                .coordinateSpace(name: scrollSpace)
                // Full screen: edge to edge, as in continuous mode.
                .scrollClipDisabled(isUIMinimized && !speech.isActive)
                .onPreferenceChange(ScrollAnchorKey.self) { offsets in
                    guard chapter.index == selectedChapterIndex else { return }
                    // A resize (rotation, iPhone Duo fold, Split View) reflows the
                    // text and moves every anchor without the reader scrolling;
                    // ignore it so `reanchor` restores the pre-resize paragraph.
                    if trailingAnchorSample.width == 0 { trailingAnchorSample.width = geo.size.width }
                    guard abs(trailingAnchorSample.width - geo.size.width) <= 1 else { return }
                    trailingAnchorSample.offsets = offsets
                    guard !isRestoring else { return }
                    // End of the work on screen registers immediately (no
                    // sample throttle) so the final scroll can't be dropped —
                    // same as continuous mode. This page's coordinate space
                    // only carries its own chapter's anchors, so this hits
                    // only on the last chapter's page.
                    if let end = endOfContentAnchor(offsets, viewportHeight: geo.size.height) {
                        lastAnchorSampleAt = Date()
                        currentAnchor = end
                        saveProgress(end)
                        return
                    }
                    let now = Date()
                    guard now.timeIntervalSince(lastAnchorSampleAt) > 0.35 else {
                        scheduleTrailingAnchorSample { anchor in
                            let updated = ReadingAnchor(chapter: chapter.index, paragraph: anchor.paragraph)
                            currentAnchor = updated
                            saveProgress(updated)
                        }
                        return
                    }
                    lastAnchorSampleAt = now
                    if let anchor = ChapterTracking.topmostAnchor(offsets) {
                        let updated = ReadingAnchor(chapter: chapter.index, paragraph: anchor.paragraph)
                        currentAnchor = updated
                        saveProgress(updated)
                    }
                }
                .task(id: [selectedChapterIndex, findJump]) {
                    await restorePaginatedParagraph(chapter: chapter, proxy: pageProxy)
                }
                .onChange(of: geo.size.width) { old, new in
                    guard abs(old - new) > 1, chapter.index == selectedChapterIndex else { return }
                    beginResize(width: new)
                    guard let anchor = currentAnchor else { return }
                    isRestoring = true
                    Task { await reanchor(to: anchor, proxy: pageProxy) }
                }
                // Karaoke: follow the narrated paragraph on this page.
                .onChange(of: speech.currentParagraph) { _, p in
                    guard speech.isActive, chapter.index == listeningChapter else { return }
                    withAnimation(.easeInOut(duration: 0.3)) {
                        pageProxy.scrollTo(ChapterTracking.key(chapter: chapter.index, paragraph: p),
                                           anchor: UnitPoint(x: 0.5, y: 0.32))
                    }
                }
            }
        }
    }

    /// Records the scroll position once updates go quiet. The ~3/sec sample
    /// throttle alone drops the last updates of a fling, so the spot it came
    /// to rest on was never recorded: the tracked anchor (and so saved
    /// progress, and the re-anchor after a resize) could sit a whole fling
    /// behind what's on screen.
    private func scheduleTrailingAnchorSample(_ apply: @escaping @MainActor (ReadingAnchor) -> Void) {
        guard trailingAnchorSample.task == nil else { return }
        trailingAnchorSample.task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            trailingAnchorSample.task = nil
            guard !isRestoring, let anchor = ChapterTracking.topmostAnchor(trailingAnchorSample.offsets) else { return }
            lastAnchorSampleAt = Date()
            apply(anchor)
        }
    }

    /// A resize starts: anchor samples resume at the new width, and a pending
    /// trailing sample (taken from the old layout) is dropped.
    private func beginResize(width: CGFloat) {
        trailingAnchorSample.width = width
        trailingAnchorSample.task?.cancel()
        trailingAnchorSample.task = nil
    }

    /// Phone settings get the line-length cap — see `ReaderMetrics.textColumnWidth`.
    @MainActor private static var limitsLineLength: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    /// A page's top and bottom margin, inside the area between the reader's
    /// bars. Pagination subtracts exactly this, so measured pages match drawn ones.
    static let pageVerticalMargin = CGFloat(ReaderMetrics.defaultPageMargin)

    /// Page-by-page's top and bottom margin now (the Top & bottom margins
    /// setting), in points as drawn under the app's zoom.
    private var pageMargin: CGFloat { pageMarginPt / zoomScale }

    /// The text column in a page `containerWidth` wide, clear of the Duo's
    /// side column (`column`; the reader's own unless given).
    /// In full screen one page's text (and the scrolling modes') keeps that
    /// width but moves as near the middle of the page as it can while it
    /// stays clear of the column (`ReaderMetrics.centredPlacement`): left
    /// centred beside the column, the unfolded Duo's text had a wide blank
    /// band where the strip had been (114 pt from the left edge, 197 pt from
    /// the right in landscape). Nothing reflows or re-paginates; the text only
    /// moves sideways at the tap. A spread's pages already keep the column on
    /// both outer sides.
    private func placement(_ containerWidth: CGFloat, widthPercent percent: Double? = nil,
                           column: SideColumn? = nil,
                           gutterSide: HorizontalEdge? = nil) -> (leading: CGFloat, width: CGFloat) {
        // The zoomed size, as performPagination caps the column with: the
        // unzoomed one drew a capped column narrower than it was paginated
        // at whenever the zoom was below 1, and pages ran a line past the end.
        let column = column ?? sideColumn
        let placed = ReaderMetrics.textColumnPlacement(containerWidth: containerWidth,
                                                       widthPercent: percent ?? widthPercent,
                                                       fontSize: Double(fontSize), limitLineLength: Self.limitsLineLength,
                                                       reservedLeading: column.leading, reservedTrailing: column.trailing,
                                                       gutterSide: gutterSide)
        guard isUIMinimized, gutterSide == nil, !sideColumn.edges.isEmpty else { return placed }
        let open = SideColumn.whileHidden(sideColumn, reported: reportedColumn)
        return ReaderMetrics.centredPlacement(width: placed.width, containerWidth: containerWidth,
                                              reservedLeading: open.leading, reservedTrailing: open.trailing)
    }

    /// Scrolls the paragraph that was on top back to the top once a resize
    /// has reflowed the text (the tracked anchor is always a rendered one).
    private func reanchor(to anchor: ReadingAnchor, proxy: ScrollViewProxy) async {
        defer { isRestoring = false }
        guard anchor.chapter > 1 || anchor.paragraph > 0 else { return }
        let key = ChapterTracking.key(chapter: anchor.chapter, paragraph: anchor.paragraph)
        for delay: UInt64 in [120, 280] {
            try? await Task.sleep(nanoseconds: delay * 1_000_000)
            proxy.scrollTo(key, anchor: .top)
        }
    }

    private func restorePaginatedParagraph(chapter: AO3ChapterPayload, proxy: ScrollViewProxy) async {
        guard chapter.index == selectedChapterIndex,
              let pending = pendingParagraphRestore,
              pending.chapter == chapter.index else { return }
        pendingParagraphRestore = nil  // consume — one shot
        isRestoring = true
        let key = ChapterTracking.key(chapter: chapter.index, paragraph: pending.paragraph)
        for _ in 0..<10 {
            try? await Task.sleep(nanoseconds: 180_000_000)
            proxy.scrollTo(key, anchor: .top)
        }
        isRestoring = false
    }

    // MARK: - Page-by-page mode

    private func pageByPageBody(fg: Color, bg: Color) -> some View {
        GeometryReader { geo in
            // Held while the controls are hidden, like the frame around it
            // (HoldStillWhileHidden): the status bar going can move the top inset.
            let liveTopShift = bookTopShift(geo)
            let topShift = isUIMinimized ? (heldTopShift?.shift(for: geo.size, narrating: speech.isActive) ?? liveTopShift) : liveTopShift
            let area = geo.size.height + topShift
            let areaSample = PageAreaSample(width: geo.size.width, height: area, controlsUp: !isUIMinimized)
            let readingHeight = pageArea.pageHeight > 0 ? pageArea.pageHeight : area
            // Two pages side by side when the window is wide enough; both are
            // paginated at the spread's page width, gutter on iPhone Duo's fold.
            // One page or two is decided on the controls-up height, so full
            // screen keeps the layout (see PageAreaTracker.controlsUpHeight).
            let decisionHeight = pageArea.spreadDecisionHeight > 0 ? pageArea.spreadDecisionHeight : area
            let spread = twoPageSpread
                ? ReaderSpread.layout(containerSize: CGSize(width: geo.size.width, height: decisionHeight),
                                      fold: foldFrame(geo))
                : nil
            let trigger = PaginationTrigger(
                chapter: selectedChapterIndex,
                fontSize: fontSizePt / zoomScale,
                fontFamily: fontFamilyRaw,
                widthPercent: spread == nil ? widthPercent : spreadWidthPercent,
                lineSpacing: lineSpacingPt / zoomScale,
                paragraphSpacing: paragraphSpacingPt / zoomScale,
                kerning: kerningPt / zoomScale,
                boldText: drawsBold,
                showImages: showImages,
                content: ChapterContentSignature(chapters),
                size: CGSize(
                    width: spread?.pageWidth ?? geo.size.width,
                    // The page area on screen: the controls and the narration
                    // bar (bottom insets) are already out of it. A change
                    // re-paginates, keeping the page on screen in place.
                    height: readingHeight
                ),
                sideColumn: pageTextColumn(containerWidth: spread?.pageWidth ?? geo.size.width,
                                           widthPercent: spread == nil ? widthPercent : spreadWidthPercent,
                                           spread: spread != nil),
                verticalMargin: pageMargin,
                spreadPage: spread != nil
            )
            
            let content = Group {
                if paginatedPages.isEmpty {
                    VStack {
                        Spacer()
                        ProgressView()
                            .tint(fg.opacity(0.5))
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Group {
                        if let spread {
                            spreadTabView(layout: spread, fg: fg)
                        } else {
                            let activePageIds = nearbyPageIds(radius: 2)
                            TabView(selection: $selectedPageId) {
                                ForEach(paginatedPages, id: \.id) { page in
                                    if activePageIds.contains(page.id) {
                                        makePageCell(page: page, fg: fg, containerWidth: geo.size.width)
                                    } else {
                                        Color.clear
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .tag(page.id)
                                    }
                                }
                            }
                            .tabViewStyle(.page(indexDisplayMode: .never))
                        }
                    }
                    .simultaneousGesture(
                        SpatialTapGesture().onEnded { value in
                            let x = value.location.x
                            let w = geo.size.width
                            if x < w / 3 {
                                turnPageByPage(forward: false)
                            } else if x > w * 2 / 3 {
                                turnPageByPage(forward: true)
                            } else {
                                toggleChrome()
                            }
                        }
                    )
                    .accessibilityAction(named: "Next page") { accessibilityTurnPage(forward: true) }
                    .accessibilityAction(named: "Previous page") { accessibilityTurnPage(forward: false) }
                    .accessibilityAction(named: chromeAccessibilityActionName()) { toggleChromeAccessibly() }
                }
            }
            .background(bg)
            .foregroundStyle(fg)
            
            content
                // Pin the pages' top (see bookTopShift).
                .frame(width: geo.size.width, height: geo.size.height + topShift)
                .offset(y: -topShift)
                .task(id: trigger) {
                    await handlePaginationTrigger(trigger)
                }
                .onChange(of: spread, initial: true) { _, layout in
                    spreadLayout = layout
                }
                .onChange(of: isDuoBook(geo), initial: true) { _, book in
                    duoBookLayout = book
                }
                .onChange(of: HeldTopShift(shift: liveTopShift, size: geo.size, narrating: speech.isActive), initial: true) { _, held in
                    if !isUIMinimized { heldTopShift = held }
                }
                .onChange(of: isUIMinimized) { _, hidden in
                    if !hidden { heldTopShift = HeldTopShift(shift: liveTopShift, size: geo.size, narrating: speech.isActive) }
                }
                .background(HostWindowFinder(window: hostWindow))
                .onChange(of: geo.size, initial: true) { _, newSize in
                    // Pages are measured for the page area on screen, with
                    // the controls (nav bar, page footer, narration bar) up or
                    // hidden. They shrink here at once, so text never runs
                    // under the controls; they grow in the settle task
                    // below. A genuine layout
                    // change — rotation, a split-view resize (both move the
                    // width), or the window's own height moving (iPhone Duo
                    // pins a picture-in-picture video above the app) — starts
                    // the measurement over.
                    let immersive = immersiveReadingHeight(fallback: newSize.height)
                    let area = newSize.height + topShift
                    let widthChanged = abs(stableWidth - newSize.width) > 1
                    let windowHeightChanged = abs(stableHeight - immersive) > 1
                    if widthChanged, !windowHeightChanged, stableWidth != 0, isUIMinimized {
                        // A new width in the same window with the controls
                        // hidden (RootView closed the sidebar for full
                        // screen): keep the controls-up height, which one page
                        // or two is decided on.
                        stableWidth = newSize.width
                        pageArea.newWidth(area)
                    } else if widthChanged || windowHeightChanged || stableWidth == 0 {
                        stableWidth = newSize.width
                        stableHeight = immersive
                        pageArea.reset(to: area, controlsUp: !isUIMinimized)
                    } else {
                        pageArea.observe(area, controlsUp: !isUIMinimized)
                    }
                }
                .task(id: areaSample) {
                    // Pages grow to fill the area once it has held still: the
                    // narration bar closing, or a moment's smaller area (a
                    // transition) passing. Hiding the controls fills their room
                    // at once, or the old pages sit over a blank band while the
                    // footer slides away; the short wait joins the steps of
                    // one toggle (the page footer, the bar's background).
                    let toggled = areaSample.controlsUp != settledControlsUp
                    try? await Task.sleep(nanoseconds: toggled ? 50_000_000 : 300_000_000)
                    guard !Task.isCancelled else { return }
                    settledControlsUp = areaSample.controlsUp
                    pageArea.settle(areaSample.height)
                }
                .onAppear {
                    isRestoring = true
                }
                .onDisappear {
                    persistNow()
                }
                .onChange(of: selectedPageId) { _, pageId in
                    handlePageIdChange(pageId)
                }
                .onChange(of: selectedChapterIndex) { _, newChapter in
                    handleChapterIndexChange(newChapter)
                }
                .onChange(of: speech.currentParagraph) { _, p in
                    handleSpeechParagraphChange(p)
                }
                .onChange(of: listeningChapter) { _, chapter in
                    handleListeningChapterChange(chapter)
                }
        }
    }

    private func makePageCell(page: ChapterPage, fg: Color, containerWidth: CGFloat) -> some View {
        pageCellContent(page: page, fg: fg, containerWidth: containerWidth, widthPercent: widthPercent,
                        column: drawnTextColumn(containerWidth: containerWidth, widthPercent: widthPercent, spread: false))
            .ignoresSafeArea(.container)  // see makeSpreadCell
            .background(PagingInsetsOff(active: !sideColumn.edges.isEmpty))
            .contentShape(Rectangle())
            .tag(page.id)
    }

    /// Page-by-page on an unfolded iPhone Duo wide enough for a spread: laid
    /// out like a printed book (see bookTopShift).
    private func isDuoBook(_ geo: GeometryProxy) -> Bool {
        twoPageSpread && geo.size.width >= ReaderSpread.minimumWidth && foldFrame(geo) != nil
    }

    /// How far to move the pages up (positive) or down (negative) so their top
    /// sits `duoTopMargin` below the top of the display, whatever the bars do.
    /// On iPhone Duo the top bar holds only the sidebar button (the reader's
    /// other controls sit in the vertical strip) and the left page's text
    /// starts well clear of it, so the pages use the bar's height instead of
    /// leaving it blank. The bar stays in full screen (only its background,
    /// items and buttons go, the sidebar button too, leaving it empty), so
    /// its inset is the same with the controls up or hidden.
    private func bookTopShift(_ geo: GeometryProxy) -> CGFloat {
        guard isDuoBook(geo) else { return 0 }
        return geo.safeAreaInsets.top - Self.duoTopMargin
    }

    /// bookTopShift with the controls up, and the page area it was for. It
    /// holds while HoldStillWhileHidden holds the frame: the same width and
    /// narration state (the hold's `layout`). A new width (a fold, a
    /// rotation, the sidebar closing), the narration bar coming or going, or
    /// a shorter area lets it go. A taller area keeps it: with Page number in
    /// full screen off the footer goes with the controls and the held frame
    /// grows downward into its room (fillsBottom), and letting go there
    /// dropped the open book's pages far down the screen (1.14.0).
    struct HeldTopShift: Equatable {
        let shift: CGFloat
        let size: CGSize
        let narrating: Bool

        func shift(for area: CGSize, narrating: Bool) -> CGFloat? {
            narrating == self.narrating && abs(area.width - size.width) < 1
                && area.height > size.height - 1 ? shift : nil
        }
    }

    /// Where an open-book spread's pages start on iPhone Duo: clear of the
    /// display's rounded corners and camera, with room to breathe.
    private static let duoTopMargin: CGFloat = 32

    /// iPhone Duo's fold (its division region) in the geometry's space, if any.
    /// Lying flat ("open") the fold is inactive — the display reads as one —
    /// but it's still where the gutter belongs, so inactive regions count too.
    private func foldFrame(_ geo: GeometryProxy) -> CGRect? {
        // reservedRegions is new in the iOS 27.1 SDK (SwiftUICore 8.0.85):
        // the #if keeps older Xcodes (CI) compiling, #available the older OSes.
        #if canImport(SwiftUICore, _version: 8.0.85)
        if #available(iOS 27.1, *) {
            let regions = geo.reservedRegions(kind: .division, options: .includeInactive)
            return (regions.first(where: \.isActive) ?? regions.first)?.frame
        }
        #endif
        return nil
    }

    /// Page-by-page as an open book: one TabView page per spread. Selection
    /// stays a page id (progress, restore and narration all work in pages);
    /// the TabView shows whichever spread contains it.
    private func spreadTabView(layout: ReaderSpread.Layout, fg: Color) -> some View {
        let spreads = ReaderSpread.spreads(from: paginatedPages)
        let active = nearbySpreadIds(spreads, radius: 1)
        return TabView(selection: Binding(
            get: { spreads.first(where: { $0.contains(selectedPageId) })?.id ?? selectedPageId },
            set: { selectedPageId = $0 }
        )) {
            ForEach(spreads) { spread in
                if active.contains(spread.id) {
                    makeSpreadCell(spread, layout: layout, fg: fg)
                } else {
                    Color.clear
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .tag(spread.id)
                }
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    private func makeSpreadCell(_ spread: ReaderSpread.Spread, layout: ReaderSpread.Layout, fg: Color) -> some View {
        let percent = spreadWidthPercent
        let column = drawnTextColumn(containerWidth: layout.pageWidth, widthPercent: percent, spread: true)
        // The pages hang from the cell's top-leading corner in an overlay, so
        // their fixed widths never set the cell's size. As a plain HStack the
        // row was wider than the 867 pt safe width the paging cell offers on
        // iPhone Duo's open book (the side column is 84 pt), and SwiftUI
        // centred the overflow: the whole spread drew 41.75 pt to the left,
        // clipping the left page and putting the right page's text on the fold.
        return Color.clear.overlay(alignment: .topLeading) { HStack(spacing: 0) {
            Color.clear.frame(width: max(0, layout.leftX))
            pageCellContent(page: spread.left, fg: fg, containerWidth: layout.pageWidth, widthPercent: percent,
                            column: Self.spreadTextColumn(column, gutterSide: .trailing), gutterSide: .trailing)
                .frame(width: layout.pageWidth)
            // The gutter: blank space on the fold. No drawn crease — the
            // hardware fold is the only seam, even lying flat.
            Color.clear.frame(width: layout.gutter.upperBound - layout.gutter.lowerBound)
            Group {
                if let right = spread.right {
                    pageCellContent(page: right, fg: fg, containerWidth: layout.pageWidth, widthPercent: percent,
                                    column: Self.spreadTextColumn(column, gutterSide: .leading), gutterSide: .leading)
                } else {
                    Color.clear
                }
            }
            .frame(width: layout.pageWidth)
        }
        .frame(maxHeight: .infinity, alignment: .top) }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The pages fill the TabView page they sit in, the area they were
        // paginated for, whatever safe area it overlaps. The TabView is
        // UIKit-hosted, so each page takes its safe area from where it really
        // is on screen, and on iPhone Duo's open book (bookTopShift moves it up
        // under the bar) that pushed the text down and ran the last line ~29 pt
        // past the page, where it was cut off (1.12.0, seen at 100% margins).
        .ignoresSafeArea(.container)
        // The open book runs under the Duo's side column too (see
        // spreadTextColumn), so the paging scroll view mustn't inset it.
        .background(PagingInsetsOff(active: !sideColumn.edges.isEmpty))
        // Blank areas (margins, gutter, below the text) take taps too, so the
        // tap-to-turn and show/hide-controls zones work anywhere on the page.
        .contentShape(Rectangle())
        .tag(spread.id)
    }

    private func nearbySpreadIds(_ spreads: [ReaderSpread.Spread], radius: Int) -> Set<String> {
        guard !spreads.isEmpty else { return [] }
        guard let i = spreads.firstIndex(where: { $0.contains(selectedPageId) }) else {
            return Set(spreads.prefix(radius * 2 + 1).map(\.id))
        }
        return Set(spreads[max(0, i - radius)...min(spreads.count - 1, i + radius)].map(\.id))
    }

    @ViewBuilder
    private func pageCellContent(page: ChapterPage, fg: Color, containerWidth: CGFloat, widthPercent requested: Double,
                                 column: SideColumn, gutterSide: HorizontalEdge? = nil) -> some View {
        // The title page holds only the work header (no story text, so nothing
        // is paginated against its width): keep it at least the standard width
        // so narrow margins don't crush its metadata row.
        let percent = page.paragraphIndices.isEmpty ? max(requested, ReaderSpread.defaultWidthPercent) : requested
        if let chapter = chapters.first(where: { $0.index == page.chapterIndex }),
           let atoms = parsedAtoms[page.chapterIndex] {
            
            ReaderPageCell(
                page: page,
                chapter: chapter,
                atoms: atoms,
                showTitleHeader: page.pageIndex == 0 && page.chapterIndex == chapters.first?.index,
                showChapterHeader: (page.pageIndex == 0 && page.chapterIndex != chapters.first?.index && chapters.count > 1) ||
                                   (page.pageIndex == 1 && page.chapterIndex == chapters.first?.index && chapters.count > 1),
                // The first chapter's notes button is on the title page, which
                // holds no story text; the others' under their heading.
                titleHeaderView: AnyView(VStack(alignment: .leading, spacing: Spacing.lg) {
                    titleHeader(fg: fg)
                    pageNotesButton(chapter, fg: fg)
                }),
                chapterHeaderView: AnyView(chapterHeader(chapter, fg: fg,
                                                         notesButton: chapter.index != chapters.first?.index)),
                font: fontFamily.font(size: fontSize),
                lineSpacing: lineSpacing,
                paragraphSpacing: paragraphSpacing,
                kerning: kerning,
                boldText: drawsBold,
                foreground: fg,
                highlightParagraph: highlightedParagraph(for: page.chapterIndex)
            )
            .textColumn(placement(containerWidth, widthPercent: percent, column: column, gutterSide: gutterSide),
                        in: containerWidth)
            .padding(.vertical, pageMargin)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else {
            ProgressView()
        }
    }

    private func handlePaginationTrigger(_ trigger: PaginationTrigger) async {
        await MainActor.run {
            _ = loadAnchorIfNeeded()
        }
        if trigger.chapter != selectedChapterIndex {
            return
        }

        // A live resize (dragging a Mac or Stage Manager window's edge) sends
        // a new width every frame: wait for it to rest before measuring a
        // thing, as every new size cancels this task (#164). A height change
        // (the controls or the narration bar) starts refitting at once; a
        // long one-shot's old pages stay up, turning, until it's done.
        let repaginating = !paginatedPages.isEmpty
        if repaginating, let width = paginatedWidth, abs(width - trigger.size.width) > 0.5 {
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
        }

        // The first pages of a story show a spinner until they're ready; a
        // re-pagination keeps the old pages up and turning meanwhile, so the
        // reader's place and progress keep up with them.
        if !repaginating {
            isRestoring = true
        }

        // Keep the page on screen in place, when it's in this chapter (a
        // chapter jump re-paginates from the new chapter's start).
        let start = !repaginating ? nil : pageStart.flatMap { $0.chapter == trigger.chapter ? $0 : nil }
        let startedFrom = pageStart
        // A long chapter whose page area changed (the controls, the narration
        // bar, a resize): refit the pages near the reader first, so the page
        // on screen fits at once, then paginate the whole chapter (#349).
        if let start, let previous = paginatedTrigger, previous.differsOnlyInPageArea(from: trigger) {
            let refit = await refitNearby(trigger: trigger, start: start)
            guard !Task.isCancelled else { return }
            if let refit {
                applyPagination(refit, trigger: trigger, repaginating: repaginating, startedFrom: startedFrom)
            }
        }
        // A newer trigger (a resize mid-pagination, e.g. the sidebar
        // collapsing) cancels this task; applying its now-stale pages after
        // the newer ones produced pages taller than the screen.
        guard let result = await performPagination(trigger: trigger, start: start), !Task.isCancelled else { return }
        applyPagination(result, trigger: trigger, repaginating: repaginating, startedFrom: startedFrom)
    }

    /// Puts new pages on screen, keeping the reader on the page kept in
    /// place, or the one they turned to since the pagination started.
    private func applyPagination(_ result: PaginationResult, trigger: PaginationTrigger, repaginating: Bool,
                                 startedFrom: PageStart?) {
        var activeChapters = Set<Int>()
        activeChapters.insert(selectedChapterIndex)
        if let prev = ChapterTracking.adjacentChapter(in: chapters.map(\.index), current: selectedChapterIndex, forward: false) {
            activeChapters.insert(prev)
        }
        if let next = ChapterTracking.adjacentChapter(in: chapters.map(\.index), current: selectedChapterIndex, forward: true) {
            activeChapters.insert(next)
        }

        // Pages turned while a long chapter re-paginated: stay on the page
        // reached, not the one the pagination started from.
        var kept = result.keptPageId
        let moved = repaginating && pageStart != startedFrom
        if moved {
            if let place = pageStart {
                kept = place.chapter == trigger.chapter
                    ? result.atoms[place.chapter].flatMap {
                        ReaderPaginator.page(containing: place, in: result.pages, atoms: $0)?.id
                    } ?? kept
                    : nil
            } else {
                // Back on the work's title page, which has no text to start at.
                kept = result.pages.first { $0.chapterIndex == trigger.chapter && $0.paragraphIndices.isEmpty }?.id
            }
        }

        isRestoring = true
        self.parsedAtoms = self.parsedAtoms.filter { activeChapters.contains($0.key) }
        self.parsedAtoms.merge(result.atoms) { _, new in new }
        self.paginatedPages = result.pages
        paginatedWidth = trigger.size.width
        paginatedTrigger = trigger

        restoreOrValidatePageSelection(keeping: kept)
        // A Find match in this chapter: the page with the words, which in a
        // paragraph over several pages needn't be the paragraph's first.
        if let target = pendingFindPage, target.chapter == trigger.chapter {
            pendingFindPage = nil
            if let page = findMatchPage(target), page.id != selectedPageId { selectedPageId = page.id }
        }
        // The page kept holds the place reached but needn't start there, and
        // with an unchanged id selecting it doesn't update pageStart: do it
        // here, or the next re-pagination breaks a page mid-way through it.
        if moved, let page = paginatedPages.first(where: { $0.id == selectedPageId }) {
            let shown = spreadLayout == nil ? page
                : ReaderSpread.spreads(from: paginatedPages).first(where: { $0.contains(page.id) })?.left ?? page
            pageStart = self.start(of: shown)
        }
    }

    private func handlePageIdChange(_ pageId: String) {
        guard mode == .pageByPage else { return }
        let pagesList = self.paginatedPages
        guard var page = pagesList.first(where: { $0.id == pageId }) else { return }
        // What a re-pagination keeps in place: the page on screen, or in a
        // spread its left page (restoring a position can select the right one).
        let shown = spreadLayout == nil ? page
            : ReaderSpread.spreads(from: pagesList).first(where: { $0.contains(pageId) })?.left ?? page
        pageStart = start(of: shown)
        // A spread selects its left page; when its right page ends the work,
        // anchor there instead so reading to the last line still reads 100%.
        if spreadLayout != nil,
           let right = ReaderSpread.spreads(from: pagesList).first(where: { $0.left.id == pageId })?.right,
           right.chapterIndex == chapters.map(\.index).max(),
           let atoms = parsedAtoms[right.chapterIndex],
           right.paragraphIndices.upperBound >= atoms.count {
            page = right
        }
        
        if page.chapterIndex != selectedChapterIndex {
            selectedChapterIndex = page.chapterIndex
            visibleChapterIndex = page.chapterIndex
        }
        
        if !isRestoring {
            if let atoms = parsedAtoms[page.chapterIndex], !page.paragraphIndices.isEmpty {
                // Landing on the work's final page puts the end of the content
                // on screen: anchor to its last paragraph, not its first, so
                // progress reads 100% (a first-paragraph anchor tops out a
                // page short of the Finished threshold). Restore still lands
                // on the same page — it matches pages by contained paragraph.
                let isFinalPage = page.chapterIndex == chapters.map(\.index).max()
                    && page.paragraphIndices.upperBound >= atoms.count
                let anchorAtomIndex = isFinalPage
                    ? page.paragraphIndices.upperBound - 1
                    : page.paragraphIndices.lowerBound
                if anchorAtomIndex < atoms.count {
                    let originalParaIndex = atoms[anchorAtomIndex].originalParagraphIndex
                    let anchor = ReadingAnchor(chapter: page.chapterIndex, paragraph: originalParaIndex)
                    landOpenedAnchorGate(on: anchor, pages: [shown, page])
                    currentAnchor = anchor
                    saveProgress(anchor)
                }
            } else {
                let anchor = ReadingAnchor(chapter: page.chapterIndex, paragraph: 0)
                landOpenedAnchorGate(on: anchor, pages: [shown, page])
                currentAnchor = anchor
                saveProgress(anchor)
            }
        }
    }

    /// Opening on the page that holds the opened place isn't a move (#160).
    private func landOpenedAnchorGate(on anchor: ReadingAnchor, pages: [ChapterPage]) {
        guard let opened = openedAnchorGate.openedAnchor else { return }
        let holdsOpened = pages.contains { page in
            guard page.chapterIndex == opened.chapter else { return false }
            if page.paragraphIndices.isEmpty { return opened.paragraph == 0 }
            guard let atoms = parsedAtoms[page.chapterIndex] else { return false }
            return page.paragraphIndices.contains { $0 < atoms.count && atoms[$0].originalParagraphIndex == opened.paragraph }
        }
        openedAnchorGate.landed(on: anchor, holdingOpened: holdsOpened)
    }

    private func handleChapterIndexChange(_ newChapter: Int) {
        guard mode == .pageByPage else { return }
        guard !isRestoring else { return }
        let pagesList = self.paginatedPages
        guard !pagesList.isEmpty else { return }
        let currentPage = pagesList.first { $0.id == selectedPageId }
        if currentPage?.chapterIndex != newChapter {
            let anchor = ReadingAnchor(chapter: newChapter, paragraph: 0)
            currentAnchor = anchor
            saveProgress(anchor, force: true)
        }
    }

    private func updatePageSelection(_ pageId: String) {
        if pageTurnAnimations && !reduceMotion {
            selectedPageId = pageId
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                selectedPageId = pageId
            }
        }
    }

    private func handleSpeechParagraphChange(_ p: Int) {
        guard mode == .pageByPage else { return }
        guard speech.isActive else { return }
        guard let chapter = listeningChapter else { return }
        
        let pagesList = self.paginatedPages
        if let atoms = parsedAtoms[chapter] {
            if let atomIndex = atoms.firstIndex(where: { $0.originalParagraphIndex == p }) {
                if let page = pagesList.first(where: { $0.chapterIndex == chapter && $0.paragraphIndices.contains(atomIndex) }) {
                    if selectedPageId != page.id {
                        updatePageSelection(page.id)
                    }
                }
            }
        }
    }

    private func handleListeningChapterChange(_ chapter: Int?) {
        guard mode == .pageByPage else { return }
        guard speech.isActive else { return }
        guard let targetChapter = chapter else { return }
        
        let pagesList = self.paginatedPages
        // Narration starting in the chapter on screen picks up from the page
        // you're on (handleSpeechParagraphChange follows it from there).
        if pagesList.first(where: { $0.id == selectedPageId })?.chapterIndex == targetChapter { return }
        // Moving to another chapter: its first page with text, not the work's
        // header-only title page.
        if let page = pagesList.first(where: { $0.chapterIndex == targetChapter && !$0.paragraphIndices.isEmpty }) {
            if selectedPageId != page.id {
                updatePageSelection(page.id)
            }
        }
    }

    private func turnPageByPage(forward: Bool) {
        let targetId: String
        if spreadLayout != nil {
            // A spread turns two pages at a time.
            let spreads = ReaderSpread.spreads(from: paginatedPages)
            guard let current = spreads.firstIndex(where: { $0.contains(selectedPageId) }) else { return }
            let target = forward ? current + 1 : current - 1
            guard spreads.indices.contains(target) else { return }
            targetId = spreads[target].id
        } else {
            guard let currentIndex = paginatedPages.firstIndex(where: { $0.id == selectedPageId }) else { return }
            let targetIndex = forward ? currentIndex + 1 : currentIndex - 1
            guard targetIndex >= 0 && targetIndex < paginatedPages.count else { return }
            targetId = paginatedPages[targetIndex].id
        }

        if pageTurnHaptics {
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
        }

        updatePageSelection(targetId)
    }

    // MARK: - VoiceOver equivalents for the invisible tap zones

    // The tap-to-turn thirds and the chrome-toggle tap are invisible targets
    // VoiceOver can never discover, so the same operations are exposed as
    // custom accessibility actions on the reader body (SwiftUI propagates them
    // to every focused element inside).

    /// Shows or hides the controls as Apple Books does: they go at once and
    /// come back with a short fade (none with Reduce Motion).
    private func toggleChrome() {
        let hiding = !isUIMinimized
        withTransaction(Transaction(animation: hiding || reduceMotion ? nil : .easeOut(duration: 0.2))) {
            isUIMinimized.toggle()
        }
    }

    private func toggleChromeAccessibly() {
        toggleChrome()
        UIAccessibility.post(notification: .announcement,
                             argument: isUIMinimized ? "Reader controls hidden" : "Reader controls shown")
    }

    private func accessibilityTurnChapter(forward: Bool) {
        let target = selectedChapterIndex + (forward ? 1 : -1)
        guard chapters.contains(where: { $0.index == target }) else { return }
        selectedChapterIndex = target
        UIAccessibility.post(notification: .pageScrolled,
                             argument: "Chapter \(target) of \(chapters.count)")
    }

    private func accessibilityTurnPage(forward: Bool) {
        turnPageByPage(forward: forward)
        if let page = paginatedPages.first(where: { $0.id == selectedPageId }) {
            let total = paginatedPages.filter { $0.chapterIndex == page.chapterIndex }.count
            UIAccessibility.post(notification: .pageScrolled,
                                 argument: "Page \(page.pageIndex + 1) of \(total), chapter \(page.chapterIndex)")
        }
    }

    /// The chrome toggle, as a custom action whose name tracks the state.
    private func chromeAccessibilityActionName() -> String {
        isUIMinimized ? "Show reader controls" : "Hide reader controls"
    }

    /// Where `page`'s text begins (nil for the work's title page).
    private func start(of page: ChapterPage) -> PageStart? {
        parsedAtoms[page.chapterIndex].flatMap { ReaderPaginator.start(of: page, atoms: $0) }
    }

    /// Picks the page to show after (re-)paginating: `kept`, the page that
    /// starts where the one on screen did, else the page holding the reading
    /// anchor.
    private func restoreOrValidatePageSelection(keeping kept: String? = nil) {
        let pagesList: [ChapterPage] = paginatedPages
        guard !pagesList.isEmpty else { return }

        if let kept, pagesList.contains(where: { $0.id == kept }) {
            selectedPageId = kept
            isRestoring = false
            return
        }
        
        if let anchor = currentAnchor {
            let targetChapter: Int = anchor.chapter
            let targetParagraph: Int = anchor.paragraph
            func holdsAnchor(_ page: ChapterPage) -> Bool {
                guard page.chapterIndex == targetChapter, let atoms = parsedAtoms[targetChapter] else { return false }
                return page.paragraphIndices.contains { $0 < atoms.count && atoms[$0].originalParagraphIndex == targetParagraph }
            }
            // The work's header-only title page also stands for paragraph 0.
            func isTitlePageForAnchor(_ page: ChapterPage) -> Bool {
                page.chapterIndex == targetChapter && page.paragraphIndices.isEmpty && targetParagraph == 0
            }
            // Re-paginating (a resize, the narration bar appearing) keeps the
            // page you're on while it still holds the anchor. Otherwise prefer
            // the page with the paragraph over the title page: matching the
            // title page first sent a reader on the first page of text back to
            // the cover every time the layout changed.
            let current = pagesList.first { $0.id == selectedPageId }
            if let current, holdsAnchor(current) || isTitlePageForAnchor(current) {
                isRestoring = false
                return
            }
            if let matchingPage = pagesList.first(where: holdsAnchor) ?? pagesList.first(where: isTitlePageForAnchor) {
                selectedPageId = matchingPage.id
                isRestoring = false
                return
            }
            
            let chapterPages = pagesList.filter { $0.chapterIndex == targetChapter }
            if !chapterPages.isEmpty {
                guard let atoms = parsedAtoms[targetChapter] else { return }
                let closest = chapterPages.first { page in
                    guard !page.paragraphIndices.isEmpty else { return false }
                    let firstIdx = page.paragraphIndices.lowerBound
                    return firstIdx < atoms.count && atoms[firstIdx].originalParagraphIndex >= targetParagraph
                } ?? chapterPages.last!
                selectedPageId = closest.id
                isRestoring = false
                return
            }
        }
        
        let targetPageId = selectedPageId
        if !pagesList.contains(where: { (page: ChapterPage) -> Bool in page.id == targetPageId }) {
            let targetChapter = selectedChapterIndex
            if let firstPage = pagesList.first(where: { (page: ChapterPage) -> Bool in
                page.chapterIndex == targetChapter
            }) {
                selectedPageId = firstPage.id
            } else if let firstPage = pagesList.first {
                selectedPageId = firstPage.id
            }
        }
        isRestoring = false
    }

    @ViewBuilder
    private func pageFooterBar(fg: Color, bg: Color) -> some View {
        let pagesList: [ChapterPage] = paginatedPages
        let targetId = selectedPageId
        if let currentPage = pagesList.first(where: { (page: ChapterPage) -> Bool in
            page.id == targetId
        }) {
            let chapterPages = pagesList.filter { $0.chapterIndex == currentPage.chapterIndex }
            let totalPagesInChapter = chapterPages.count
            // A spread shows two pages: "Pages 3–4 of 12".
            let onScreen = spreadLayout == nil ? nil
                : ReaderSpread.spreads(from: pagesList).first(where: { $0.contains(targetId) })
            let firstNum = (onScreen?.left ?? currentPage).pageIndex + 1
            let pageLabel = onScreen?.right.map { "Pages \(firstNum)–\($0.pageIndex + 1) of \(totalPagesInChapter)" }
                ?? "Page \(firstNum) of \(totalPagesInChapter)"
            
            let chapter = chapters.first(where: { $0.index == currentPage.chapterIndex })
            let label = chapter?.title.isEmpty == false
                ? "Chapter \(currentPage.chapterIndex) · \(chapter!.title)"
                : "Chapter \(currentPage.chapterIndex) of \(chapters.count)"
                
            // The page number alone, for full screen: "3", or "3–4" in a spread.
            let pageNumber = onScreen?.right.map { "\(firstNum)–\($0.pageIndex + 1)" } ?? "\(firstNum)"
            // The work's last page with AO3 ahead of the saved copy (#180):
            // the footer offers the update in the chapter label's place, in
            // the same row, so the page area (and the pages) never change.
            let lastOnScreen = onScreen?.right ?? onScreen?.left ?? currentPage
            let notice = (currentPage.chapterIndex == chapters.map(\.index).max()
                          && chapterPages.last?.id == lastOnScreen.id) ? newChapters : nil

            let row = HStack {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(fg.opacity(0.85))
                Spacer()
                Text(pageLabel)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(fg.opacity(0.5))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 7)

            if isUIMinimized {
                // Full screen: the bar keeps its height (the row, hidden) and
                // shows only the page number, as Apple Books does.
                row.hidden()
                    .background(bg)
                    .overlay {
                        Text(pageNumber)
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(fg.opacity(0.5))
                            .accessibilityLabel("\(label), \(pageLabel.lowercased())")
                            .accessibilityIdentifier("reader.pageNumber")
                    }
            } else if let notice {
                // The plain row, hidden, keeps the bar's height exactly.
                row.hidden()
                    .overlay {
                        HStack {
                            if notice.isUpdating {
                                ProgressView()
                                    .controlSize(.mini)
                                    .accessibilityLabel("Updating download")
                            } else {
                                // The action first, so a narrow footer at
                                // a large text size never cuts it off.
                                Button(action: notice.update) {
                                    Text("Update · \(notice.text)")
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(accent)
                                .accessibilityLabel("\(notice.text). Update download")
                                .accessibilityHint("Saves the new chapters on this device. You stay where you are.")
                                .accessibilityIdentifier("reader.newChapters.update")
                            }
                            Spacer()
                            Text(pageLabel)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(fg.opacity(0.5))
                                .accessibilityLabel("\(label), \(pageLabel.lowercased())")
                        }
                        .padding(.horizontal, 16)
                    }
                    .background(bg)
                    .overlay(alignment: .top) {
                        Rectangle().fill(fg.opacity(0.1)).frame(height: 0.5)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("reader.pageFooter")
                    .contentShape(Rectangle())
            } else {
                row
                    .background(bg)
                    .overlay(alignment: .top) {
                        Rectangle().fill(fg.opacity(0.1)).frame(height: 0.5)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(label), \(pageLabel.lowercased())")
                    // ReaderLayoutTests finds the footer (and reads the page
                    // number) by this. The content shape keeps its frame to the
                    // bar itself; without it the frame takes in the background
                    // under the home indicator.
                    .accessibilityIdentifier("reader.pageFooter")
                    .contentShape(Rectangle())
            }
        }
    }

    // MARK: - Pagination algorithm helpers

    /// The height a page fills once the reader chrome is hidden: the device
    /// window minus only its hardware safe-area insets (status bar / home
    /// indicator). It does not change when the nav bar or page footer toggle,
    /// so pinning pagination to it keeps the page count stable as the user
    /// shows/hides the chrome. Falls back to the supplied live height when no
    /// window is reachable (SwiftUI previews / unit tests).
    /// The window's own height, to tell a genuine window resize from the page
    /// area changing inside it. Not less its safe area: an iPad's status bar
    /// hides with the controls, and full screen would read as a new window
    /// (clearing `PageAreaTracker.controlsUpHeight`, so two pages could turn
    /// into one).
    private func immersiveReadingHeight(fallback: CGFloat) -> CGFloat {
        guard let window = hostWindow.window ?? ReaderView.activeKeyWindow() else { return fallback }
        let height = window.bounds.height
        return height > 100 ? height : fallback
    }

    private static func activeKeyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }

    /// The text column's width and the page's height for text that pages
    /// are measured for. Must match `makePageCell`'s column, or pages are
    /// measured at one width and drawn at another.
    private func pageTextArea(_ trigger: PaginationTrigger) -> (width: CGFloat, height: CGFloat) {
        // A spread page: either page gives the same width (spreadTextColumn).
        let column = trigger.spreadPage ? Self.spreadTextColumn(trigger.sideColumn, gutterSide: .leading)
                                        : trigger.sideColumn
        let w = ReaderMetrics.textColumnPlacement(containerWidth: trigger.size.width,
                                                  widthPercent: trigger.widthPercent,
                                                  fontSize: trigger.fontSize,
                                                  limitLineLength: Self.limitsLineLength,
                                                  reservedLeading: column.leading,
                                                  reservedTrailing: column.trailing,
                                                  gutterSide: trigger.spreadPage ? .leading : nil).width
        return (w, max(trigger.size.height - 2 * trigger.verticalMargin, 1))
    }

    /// The pages on screen with only the ones near the reader refitted for
    /// the new page area (NearbyRefit), or nil when the chapter is short
    /// enough to paginate in full straight away or the page on screen isn't
    /// one of its page breaks.
    private func refitNearby(trigger: PaginationTrigger, start: PageStart) async -> PaginationResult? {
        let oldPages = paginatedPages.filter { $0.chapterIndex == trigger.chapter }
        guard oldPages.count >= NearbyRefit.minimumPages,
              let oldAtoms = parsedAtoms[trigger.chapter],
              let chapter = chapters.first(where: { $0.index == trigger.chapter }) else { return nil }
        let (w, h) = pageTextArea(trigger)
        guard w > 50 && h > 100 else { return nil }
        let fontSize = CGFloat(trigger.fontSize)
        let drawnHeight = ReaderPaginator.drawnHeightMeasure(
            width: w, fontSize: fontSize, fontFamily: fontFamily,
            lineSpacing: CGFloat(trigger.lineSpacing), paragraphSpacing: CGFloat(trigger.paragraphSpacing),
            kerning: CGFloat(trigger.kerning), boldText: trigger.boldText)
        guard var refit = NearbyRefit(
            chapterIndex: trigger.chapter, oldPages: oldPages, oldAtoms: oldAtoms,
            sourceAtoms: sourceAtoms.atoms(for: chapter, includeImages: trigger.showImages), start: start,
            width: w, viewportHeight: h,
            chapterHeaderHeight: ReaderPaginator.estimateChapterHeaderHeight(
                title: chapter.title, width: w, fontSize: fontSize, fontFamily: fontFamily),
            isFirstChapter: trigger.chapter == chapters.first?.index, showChapterHeader: chapters.count > 1,
            fontSize: fontSize, fontFamily: fontFamily, lineSpacing: CGFloat(trigger.lineSpacing),
            paragraphSpacing: CGFloat(trigger.paragraphSpacing), kerning: CGFloat(trigger.kerning),
            boldText: trigger.boldText, drawnHeight: drawnHeight)
        else { return nil }
        var pacer = PaginationPacer()
        while refit.packNextPage() {
            guard await pacer.pause() else { return nil }
        }
        // The chapters either side keep their pages.
        let refitted = refit.pages
        var pages: [ChapterPage] = []
        for page in paginatedPages {
            if page.chapterIndex != trigger.chapter {
                pages.append(page)
            } else if page.id == oldPages.first?.id {
                pages.append(contentsOf: refitted)
            }
        }
        return PaginationResult(pages: pages, atoms: [trigger.chapter: refit.atoms], keptPageId: refit.keptPageId)
    }

    private func performPagination(trigger: PaginationTrigger, start: PageStart?) async -> PaginationResult? {
        let (w, h) = pageTextArea(trigger)
        
        guard w > 50 && h > 100 else {
            return PaginationResult(pages: [], atoms: [:])
        }
        
        var targetChapters: [Int] = [trigger.chapter]
        if let prev = ChapterTracking.adjacentChapter(in: chapters.map(\.index), current: trigger.chapter, forward: false) {
            targetChapters.append(prev)
        }
        if let next = ChapterTracking.adjacentChapter(in: chapters.map(\.index), current: trigger.chapter, forward: true) {
            targetChapters.append(next)
        }
        
        var allPages: [ChapterPage] = []
        var allAtoms: [Int: [ParagraphAtom]] = [:]
        // The chapter being read is checked page by page against SwiftUI's
        // own layout (see fitPage); see checksAdjacentChapters for the others.
        let drawnHeight = ReaderPaginator.drawnHeightMeasure(
            width: w, fontSize: CGFloat(trigger.fontSize), fontFamily: fontFamily,
            lineSpacing: CGFloat(trigger.lineSpacing), paragraphSpacing: CGFloat(trigger.paragraphSpacing),
            kerning: CGFloat(trigger.kerning), boldText: trigger.boldText)
        
        // Measuring runs on the main actor (it lays pages out in SwiftUI), so
        // it runs in slices with a pause between them: a long one-shot is a
        // thousand pages, seconds of work, and in one go it froze the reader
        // whenever the controls toggled or the window resized (#164). A
        // newer trigger cancels this one at the next pause.
        var pacer = PaginationPacer()
        sourceAtoms.keep(only: Set(targetChapters))

        for chIndex in targetChapters.sorted() {
            guard let chapter = chapters.first(where: { $0.index == chIndex }) else { continue }

            let atoms = sourceAtoms.atoms(for: chapter, includeImages: trigger.showImages)
            guard await pacer.pause() else { return nil }
            let chapterHeaderHeight = ReaderPaginator.estimateChapterHeaderHeight(
                title: chapter.title,
                width: w,
                fontSize: CGFloat(trigger.fontSize),
                fontFamily: fontFamily,
                hasNotesButton: chapter.hasNotes && chIndex != chapters.first?.index
            )
            
            let isFirstChapter = chIndex == chapters.first?.index
            let showChapterHeader = chapters.count > 1
            
            // Pagination may split a sentence at a line end (see splitAtomToFit),
            // so the atoms are stored after it — pages index into the split list.
            var run = ChapterPagination(
                chapterIndex: chIndex,
                atoms: atoms,
                width: w,
                viewportHeight: h,
                chapterHeaderHeight: chapterHeaderHeight,
                isFirstChapter: isFirstChapter,
                showChapterHeader: showChapterHeader,
                fontSize: CGFloat(trigger.fontSize),
                fontFamily: fontFamily,
                lineSpacing: CGFloat(trigger.lineSpacing),
                paragraphSpacing: CGFloat(trigger.paragraphSpacing),
                kerning: CGFloat(trigger.kerning),
                boldText: trigger.boldText,
                drawnHeight: chIndex == trigger.chapter || ReaderPaginator.checksAdjacentChapters ? drawnHeight : nil,
                startingAt: start?.chapter == chIndex ? start : nil
            )
            while run.packNextPage() {
                guard await pacer.pause() else { return nil }
            }

            allAtoms[chIndex] = run.atoms
            allPages.append(contentsOf: run.pages)
        }
        
        let kept = start.flatMap { start in
            allPages.first { page in
                page.chapterIndex == start.chapter
                    && allAtoms[page.chapterIndex].flatMap { ReaderPaginator.start(of: page, atoms: $0) } == start
            }?.id
        }
        return PaginationResult(pages: allPages, atoms: allAtoms, keptPageId: kept)
    }

    private func titleHeader(fg: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(fontFamily.font(size: fontSize + 14, weight: .bold))
            if !author.isEmpty {
                if authorUsername.isEmpty {
                    Text("by \(author)").foregroundStyle(fg.opacity(0.65))
                        .blockTermMenu(.author, author)
                } else {
                    // Tappable byline → the author's other works.
                    NavigationLink(value: AuthorRef(username: authorUsername, displayName: author)) {
                        HStack(spacing: 4) {
                            Text("by \(author)")
                            Image(systemName: "chevron.right").font(.caption2)
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    .accessibilityHint("Shows this author's other works.")
                    .blockTermMenu(.author, authorUsername)
                }
            }
            if let summary {
                WorkHeaderMetadata(summary: summary, foreground: fg)
                if !summary.summary.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Summary")
                            .font(.caption.smallCaps())
                            .foregroundStyle(fg.opacity(0.55))
                        HTMLText(html: summary.summary)
                            .font(fontFamily.font(size: fontSize - 1))
                            .foregroundStyle(fg.opacity(0.85))
                    }
                }
            }
            Divider().overlay(fg.opacity(0.2))
        }
    }

    private func chapterBlock(_ chapter: AO3ChapterPayload, fg: Color) -> some View {
        ChapterContentView(
            chapterIndex: chapter.index,
            html: chapter.bodyHTML,
            font: fontFamily.font(size: fontSize),
            lineSpacing: lineSpacing,
            paragraphSpacing: paragraphSpacing,
            foreground: fg,
            scrollSpace: scrollSpace,
            kerning: kerning,
            boldText: drawsBold,
            highlightParagraph: highlightedParagraph(for: chapter.index),
            showImages: showImages
        )
        .padding(.vertical, Spacing.sm)
    }

    // MARK: - Author's notes (#181)

    private var notesFont: Font { fontFamily.font(size: fontSize - 1) }

    /// Whether a chapter's notes section (`"<chapter>-before"` / `-after`) is open.
    private func notesExpanded(_ key: String) -> Binding<Bool> {
        Binding(get: { openNotes.contains(key) },
                set: { open in if open { openNotes.insert(key) } else { openNotes.remove(key) } })
    }

    /// The chapter's summary and notes, collapsed, above its text.
    @ViewBuilder
    private func notesBefore(_ chapter: AO3ChapterPayload, fg: Color) -> some View {
        let notes = chapter.notesBefore
        if !notes.isEmpty {
            ReaderNotesDisclosure(title: notes.count == 1 ? notes[0].label : "Notes",
                                  notes: notes, foreground: fg, font: notesFont,
                                  isExpanded: notesExpanded("\(chapter.index)-before"))
                .padding(.top, Spacing.sm)
        }
    }

    /// The chapter's end notes, collapsed, below its text.
    @ViewBuilder
    private func notesAfter(_ chapter: AO3ChapterPayload, fg: Color) -> some View {
        let notes = chapter.notesAfter
        if !notes.isEmpty {
            ReaderNotesDisclosure(title: "End Notes", notes: notes, foreground: fg, font: notesFont,
                                  isExpanded: notesExpanded("\(chapter.index)-after"))
                .padding(.bottom, Spacing.sm)
        }
    }

    /// Page-by-page mode's "Notes" button for a chapter with notes.
    @ViewBuilder
    private func pageNotesButton(_ chapter: AO3ChapterPayload, fg: Color) -> some View {
        if chapter.hasNotes {
            let scheme = theme.preferredColorScheme ?? systemColorScheme
            ReaderNotesButton(chapter: chapter,
                              title: chapters.count > 1 ? Text("Chapter \(chapter.index) Notes") : Text("Notes"),
                              foreground: fg, background: theme.background(for: scheme),
                              colorScheme: scheme, font: notesFont)
        }
    }

    /// The paragraph to karaoke-highlight in `chapterIndex`, or nil when that
    /// chapter isn't the one currently being narrated.
    private func highlightedParagraph(for chapterIndex: Int) -> Int? {
        // Find's landing, for a moment (#183).
        if let findHighlight, findHighlight.chapter == chapterIndex { return findHighlight.paragraph }
        guard speech.isActive, listeningChapter == chapterIndex else { return nil }
        return speech.currentParagraph
    }

    // MARK: - Find in this work (#183)

    /// Shows a Find match in whichever mode is on screen. The match becomes
    /// the reading place (saved at once), and its paragraph is lit briefly
    /// with the Listen highlight.
    private func showFindMatch(_ anchor: ReadingAnchor, offset: Int = 0) {
        findTarget = anchor
        findOffset = offset
        currentAnchor = anchor
        saveProgress(anchor, force: true)
        flashFindHighlight(anchor)
        switch mode {
        case .continuous:
            findJump &+= 1
        case .paginated:
            // The chapter's page scrolls to it (restorePaginatedParagraph),
            // keyed on findJump too, for a match in the chapter on screen.
            pendingParagraphRestore = anchor
            selectedChapterIndex = anchor.chapter
            findJump &+= 1
        case .pageByPage:
            showFindMatchPageByPage(anchor)
        }
        let chapterName = chapters.first { $0.index == anchor.chapter }
            .map { WorkFind.chapterLabel(index: $0.index, title: $0.title) } ?? "Chapter \(anchor.chapter)"
        UIAccessibility.post(notification: .announcement, argument: "Showing match in \(chapterName)")
    }

    /// Page by page: the page holding the paragraph when its chapter is
    /// paginated already, else the chapter is paginated around the place
    /// (`restoreOrValidatePageSelection` picks the page holding `currentAnchor`).
    private func showFindMatchPageByPage(_ anchor: ReadingAnchor) {
        pendingFindPage = nil
        if let page = findMatchPage(anchor) {
            if selectedPageId != page.id { updatePageSelection(page.id) }
            return
        }
        guard anchor.chapter != selectedChapterIndex else { return }
        // Not a chapter jump to its top: keeps handleChapterIndexChange from
        // replacing the place with the chapter's first paragraph.
        pendingFindPage = anchor
        isRestoring = true
        selectedChapterIndex = anchor.chapter
    }

    /// The page showing a Find match: a long paragraph runs over several
    /// pages, so the one whose atoms cover the words' offset (the speech text
    /// Find searched is the rendered text, give or take a trimmed space).
    private func findMatchPage(_ anchor: ReadingAnchor) -> ChapterPage? {
        guard let atoms = parsedAtoms[anchor.chapter] else { return nil }
        var covering: Int?
        var end = 0
        for (index, atom) in atoms.enumerated() where atom.originalParagraphIndex == anchor.paragraph {
            covering = index
            end += atom.text.characters.count
            if end > findOffset { break }
        }
        guard let atomIndex = covering else { return nil }
        return paginatedPages.first { $0.chapterIndex == anchor.chapter && $0.paragraphIndices.contains(atomIndex) }
    }

    private func flashFindHighlight(_ anchor: ReadingAnchor) {
        findHighlight = anchor
        Task { @MainActor in
            // Long enough to outlast a chapter's pagination or the sheet closing.
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if findHighlight == anchor { findHighlight = nil }
        }
    }

    private var chaptersMenu: some View {
        Menu {
            // Buttons, not a Picker: they tick the chapter you're on (the
            // visible one in continuous scroll), and picking that chapter
            // still jumps back to its top (#163).
            let current = effectiveChapterIndex
            ForEach(chapters, id: \.index) { chapter in
                let label = chapter.title.isEmpty
                    ? "Chapter \(chapter.index)"
                    : "Chapter \(chapter.index): \(chapter.title)"
                Button { jump(toChapter: chapter.index) } label: {
                    if chapter.index == current {
                        Label(label, systemImage: "checkmark")
                    } else {
                        Text(label)
                    }
                }
                .accessibilityAddTraits(chapter.index == current ? .isSelected : [])
            }
        } label: {
            Label("Chapters", systemImage: "list.bullet")
        }
        .accessibilityLabel("Chapters")
        .accessibilityInputLabels(["Chapters", "Contents", "Table of contents"])
    }

    private var typographyMenu: some View {
        Menu {
            listenMenuButton
            Button {
                showingFind = true
            } label: {
                Label("Find in This Work", systemImage: "text.magnifyingglass")
            }
            .accessibilityIdentifier("reader_find_button")
            Divider()

            Menu {
                ForEach(profiles) { profile in
                    Menu {
                        Button("Select Profile") {
                            selectProfile(profile)
                        }
                        if profile.name != "Default" {
                            Button("Save Current Settings Here") {
                                overwriteProfile(profile.name)
                            }
                            Button("Rename...") {
                                renameText = profile.name
                                renamingProfile = profile.name
                            }
                            Button("Delete", role: .destructive) {
                                deleteProfile(profile.name)
                            }
                        }
                    } label: {
                        HStack {
                            Text(profile.name)
                            if profile.name == activeProfileName {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                
                Divider()
                
                Button("Save Current as New Profile...") {
                    newProfileName = ""
                    showingNewProfileAlert = true
                }
            } label: {
                Label("Profile · \(activeProfileName)", systemImage: "person.crop.circle")
            }

            Divider()

            Menu {
                Picker("Reading mode", selection: $modeRaw) {
                    ForEach(ReadingMode.allCases) {
                        Label($0.displayName, systemImage: $0.symbol).tag($0.rawValue)
                    }
                }

            } label: {
                Label("Reading mode · \(mode.displayName)", systemImage: "book.pages")
            }

            if mode == .pageByPage {
                // One or two pages side by side (two only on a wide window:
                // iPhone Duo unfolded, iPad in landscape, the Mac).
                Picker(selection: $twoPageSpread) {
                    Label("One page", systemImage: "rectangle.portrait").tag(false)
                    Label("Two pages", systemImage: "book.pages").tag(true)
                } label: {
                    Label("Pages on screen · \(twoPageSpread ? "Two" : "One")", systemImage: "book.pages")
                }
                .pickerStyle(.menu)
            }

            Menu {
                Picker("Theme", selection: $themeRaw) {
                    ForEach(ReaderTheme.allCases) { Text($0.displayName).tag($0.rawValue) }
                }
            } label: {
                Label("Theme · \(theme.displayName)", systemImage: "paintpalette")
            }

            Menu {
                Picker("Font", selection: $fontFamilyRaw) {
                    ForEach(ReaderFontFamily.allCases) { Text($0.displayName).tag($0.rawValue) }
                }
            } label: {
                Label("Font · \(fontFamily.displayName)", systemImage: "character")
            }

            // On, and locked on, while the system's Bold Text is on.
            Toggle(isOn: systemBoldText ? .constant(true) : $boldText) {
                Label("Bold text", systemImage: "bold")
            }
            .disabled(systemBoldText)

            presetMenu("Text size", value: $fontSizePt, presets: ReaderMetrics.fontSizePresets,
                       icon: "textformat.size")
            presetMenu("Line spacing", value: $lineSpacingPt, presets: ReaderMetrics.lineSpacingPresets,
                       icon: "arrow.up.and.down.text.horizontal")
            presetMenu("Paragraph spacing", value: $paragraphSpacingPt, presets: ReaderMetrics.paragraphSpacingPresets,
                       icon: "text.justify.left")
            presetMenu("Character spacing", value: $kerningPt, presets: ReaderMetrics.kerningPresets,
                       icon: "character.textbox")
            if mode == .pageByPage {
                presetMenu("Top & bottom margins", value: $pageMarginPt, presets: ReaderMetrics.pageMarginPresets,
                           icon: "arrow.up.and.down.square")
                Toggle(isOn: $fullScreenPageNumber) {
                    Label("Page number in full screen", systemImage: "number")
                }
            }

            // Margins adjust whichever layout is on screen: a two-page spread
            // has its own width, so tuning one never disturbs the other.
            if spreadLayout != nil {
                presetMenu("Page margins", value: $spreadWidthPercent, presets: ReaderSpread.widthPresets,
                           icon: "arrow.left.and.right.square")
            } else {
                presetMenu("Margins", value: $widthPercent, presets: [
                    (name: "Narrow (50%)", value: 50.0),
                    (name: "Medium (70%)", value: 70.0),
                    (name: "Wide (85%)", value: 85.0),
                    (name: "Full (100%)", value: 100.0)
                ], icon: "arrow.left.and.right.square")
            }
        } label: {
            Label("Reader settings", systemImage: "textformat")
        }
        .accessibilityLabel("Reader settings")
        // The button draws "Aa"; Voice Control takes that too (#439).
        .accessibilityInputLabels(["Reader settings", "Aa", "Text settings"])
        .accessibilityIdentifier("reader_settings_button")
    }

    /// Quick-pick submenu of named presets that set a numeric reader metric.
    /// (The continuous slider for the same value lives in Settings → Reader.)
    private func presetMenu(_ title: String, value: Binding<Double>,
                            presets: [(name: String, value: Double)], icon: String) -> some View {
        // Mark only the single nearest preset, and only when the value sits
        // essentially on it — so closely-spaced presets (e.g. character
        // spacing, which steps by 0.2) never light up two checkmarks, and
        // slider-tuned values correctly read as "Custom".
        let nearest = presets.min { abs($0.value - value.wrappedValue) < abs($1.value - value.wrappedValue) }
        let current = nearest.flatMap { abs($0.value - value.wrappedValue) < 0.05 ? $0.name : nil }
        return Menu {
            ForEach(presets, id: \.name) { preset in
                Button {
                    value.wrappedValue = preset.value
                } label: {
                    if preset.name == current {
                        Label(preset.name, systemImage: "checkmark")
                    } else {
                        Text(preset.name)
                    }
                }
            }
        } label: {
            Label("\(title) · \(current ?? "Custom")", systemImage: icon)
        }
    }
}

struct PaginationTrigger: Equatable {
    let chapter: Int
    let fontSize: Double
    let fontFamily: String
    let widthPercent: Double
    let lineSpacing: Double
    let paragraphSpacing: Double
    let kerning: Double
    let boldText: Bool
    let showImages: Bool
    /// The chapters loaded: updating a download adds some or changes their
    /// text (#180), and the pages must be made again.
    let content: ChapterContentSignature
    let size: CGSize
    /// The Duo's side column the text keeps clear of (`pageTextColumn`).
    let sideColumn: SideColumn
    /// The page's top and bottom margin (the Top & bottom margins setting),
    /// inside `size`. Part of the page area, like the side margins.
    var verticalMargin: CGFloat = CGFloat(ReaderMetrics.defaultPageMargin)
    /// A page of a two-page spread, whose text keeps `minimumGutter` only on
    /// its outer side (ReaderMetrics.textColumnPlacement's `gutterSide`).
    var spreadPage: Bool = false

    /// Whether `other` lays out the same text in the same type, so only the
    /// page area (the controls, the narration bar, a resize, the margins)
    /// changed: the old page breaks are then still places in the text, and a
    /// long chapter can refit the pages near the reader first (#349).
    func differsOnlyInPageArea(from other: PaginationTrigger) -> Bool {
        chapter == other.chapter && fontSize == other.fontSize && fontFamily == other.fontFamily
            && lineSpacing == other.lineSpacing && paragraphSpacing == other.paragraphSpacing
            && kerning == other.kerning && boldText == other.boldText && showImages == other.showImages
            && content == other.content
    }
}

/// Which chapters are loaded and how long each one's text is: cheap to
/// compute (a native string's UTF-8 count is stored), and it changes when a
/// download update adds chapters or brings edited text.
struct ChapterContentSignature: Equatable {
    let indices: [Int]
    let lengths: [Int]

    init(_ chapters: [AO3ChapterPayload]) {
        indices = chapters.map(\.index)
        lengths = chapters.map { $0.bodyHTML.utf8.count }
    }
}

/// What page-by-page's settle task waits on: any change restarts the wait.
private struct PageAreaSample: Equatable {
    let width: CGFloat
    let height: CGFloat
    let controlsUp: Bool
}

/// Mutable holder for the reader's trailing scroll-anchor sample.
@MainActor
final class TrailingAnchorSample {
    var offsets: [String: CGFloat] = [:]
    /// The container width the samples belong to; updates at any other width
    /// are a resize reflowing the text, not the reader scrolling.
    var width: CGFloat = 0
    var task: Task<Void, Never>?
}
