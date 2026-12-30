import SwiftUI
import SwiftData

@main
struct FanficlyApp: App {
    /// True when launched for App Store screenshots / manual demos. Swaps in a
    /// fully offline, curated, all-ages client and an in-memory store so nothing
    /// touches the network or real storage. See `DemoAO3Client` / `DemoSeed`.
    static var isDemoMode: Bool { ProcessInfo.processInfo.arguments.contains("-demoMode") }
    static var isTestMode: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    private let client: any AO3ClientProtocol = FanficlyApp.isDemoMode ? DemoAO3Client() : AO3Client()
    @State private var auth = AuthState(forgetAccount: {
        // The next account mustn't see this one's subscriptions (#159); the
        // backup refreshes the widgets' copy of them too.
        let context = FanficlyApp.sharedModelContainer.mainContext
        AccountData.forget(in: context)
        iCloudSyncManager.shared.queueBackup(context: context)
    })
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Before launch finishes, so a tap that cold-launches the app still
        // opens the work/author it's about.
        NotificationTapHandler.install()

        if Self.isDemoMode {
            let defaults = UserDefaults.standard
            let demoReaderWidthKey = ReaderProfile.deviceKey("reader.widthPercent")
            defaults.removeObject(forKey: "reader.theme")
            defaults.removeObject(forKey: "reader.fontFamily")
            defaults.removeObject(forKey: "reader.width")
            defaults.removeObject(forKey: "reader.widthPercent")
            defaults.removeObject(forKey: "reader.mode")
            defaults.removeObject(forKey: "reader.fontSizePt")
            defaults.removeObject(forKey: "reader.lineSpacingPt")
            defaults.removeObject(forKey: "reader.paragraphSpacingPt")
            defaults.removeObject(forKey: "reader.pageTurnHaptics")
            defaults.removeObject(forKey: "reader.pageTurnAnimations")
            defaults.removeObject(forKey: "settings.iCloudSyncEnabled")
            // Recent searches and the Library sort persist across launches;
            // clear them so every demo run (screenshots, previews) starts
            // from the same defaults.
            defaults.removeObject(forKey: RecentSearches.storageKey)
            defaults.removeObject(forKey: LibrarySort.keyStorageKey)
            defaults.removeObject(forKey: LibrarySort.ascendingStorageKey)
            
            // Clean up device-specific keys too
            let deviceKeys = [
                ReaderProfile.deviceKey("reader.theme"),
                ReaderProfile.deviceKey("reader.fontFamily"),
                demoReaderWidthKey,
                ReaderProfile.deviceKey("reader.mode"),
                ReaderProfile.deviceKey("reader.fontSizePt"),
                ReaderProfile.deviceKey("reader.lineSpacingPt"),
                ReaderProfile.deviceKey("reader.paragraphSpacingPt"),
                ReaderProfile.deviceKey("reader.pageTurnHaptics"),
                ReaderProfile.deviceKey("reader.pageTurnAnimations")
            ]
            for key in deviceKeys {
                defaults.removeObject(forKey: key)
            }
            
            #if !targetEnvironment(macCatalyst)
            if UIDevice.current.userInterfaceIdiom == .phone {
                defaults.set(90.0, forKey: demoReaderWidthKey)
            }
            #endif
        } else if !Self.isTestMode {
            CrashReportReceiver.shared.install()
            WidgetProgressStore.installCloudSyncObserver()
            ReaderProfileSyncStore.installCloudSyncObserver()
            StreakStore.installCloudSyncObserver()
        }

        // Open the store now, so a problem it hit shows on this launch.
        _ = Self.sharedModelContainer
        let defaults = UserDefaults.standard
        _storeProblem = State(initialValue: defaults.bool(forKey: AppSchema.openFailedKey) ? .inMemory
                              : defaults.string(forKey: AppSchema.movedAsideKey) != nil ? .movedAside : nil)
    }

    /// The launch work in the window's `.task` has started (see there).
    @MainActor private static var launchWorkStarted = false

    static let sharedModelContainer: ModelContainer = {
        let config = ModelConfiguration(isStoredInMemoryOnly: isDemoMode, cloudKitDatabase: .none)
        return AppSchema.openContainer(config)
    }()

    @AppStorage(ReaderProfile.deviceKey("reader.theme")) private var themeRaw: String = ReaderTheme.system.rawValue
    @AppStorage(ReaderProfile.deviceKey("reader.mode")) private var modeRaw: String = ReadingMode.continuous.rawValue
    @AppStorage("app.zoomScale") private var zoomScale: Double = UIZoom.actualSize
    @AppStorage(ColorTheme.storageKey) private var colorThemeRaw: String = ColorTheme.defaultTheme.rawValue
    /// Fanficly Cloud+ (#271): purple until a subscription is current.
    @State private var cloudPlus = CloudPlusStore.shared
    /// The store couldn't be opened at launch (AppSchema.openContainer): moved
    /// aside for a new one, or the library is in memory this run.
    @State private var storeProblem: StoreProblem?
    @AppStorage(ReaderProfile.deviceKey("reader.fontSizePt")) private var fontSizePt: Double = ReaderMetrics.systemFontSize

    var body: some Scene {
        WindowGroup {
            RootView()
                .readingSpeedFromStats()
                .environment(\.ao3Client, client)
                .environment(auth)
                // The color theme (#271): purple unless the reader picked
                // another in Settings → App Color & Icon. Screenshots use the
                // standard system blue for controls (cleaner for the App
                // Store) and the default purple accent everywhere else, and
                // force light mode so they're deterministic regardless of the
                // simulator's appearance. Demo mode only — the shipped app
                // follows the reader's theme and the system light/dark setting.
                .colorTheme(Self.isDemoMode ? .defaultTheme
                                : CloudPlus.effective(ColorTheme.stored(colorThemeRaw), unlocked: cloudPlus.isUnlocked),
                          controlTint: Self.isDemoMode ? Color.blue : nil)
                .preferredColorScheme(Self.isDemoMode ? .light : nil)
                .alert("Your library couldn't be opened",
                       isPresented: Binding(get: { storeProblem != nil }, set: { if !$0 { storeProblem = nil } }),
                       presenting: storeProblem) { _ in
                    Button("OK") { UserDefaults.standard.removeObject(forKey: AppSchema.movedAsideKey) }
                } message: { problem in
                    switch problem {
                    case .movedAside: Text("Fanficly started a new, empty library and kept the old file aside.")
                    case .inMemory: Text("Nothing you change is saved this time. Try restarting Fanficly.")
                    }
                }
                .onChange(of: cloudPlus.isUnlocked) { _, unlocked in
                    if !Self.isDemoMode && !Self.isTestMode {
                        AppIconChanger.applyDockIcon(unlocked: unlocked)
                    }
                }
                .task {
                    // Demo mode: present a signed-in state so the login-gated
                    // screens (Bookmarks tab, the comment composer) render with
                    // the curated offline data for App Store screenshots. The
                    // DemoAO3Client serves all of this offline. Never ships.
                    if Self.isDemoMode { auth.username = "demo_reader" }

                    // Once per launch, not once per window: every window
                    // (iPad, the Mac, iPhone Duo) runs this task, and the
                    // restore and migrations below mustn't run twice at once.
                    guard !Self.launchWorkStarted else { return }
                    Self.launchWorkStarted = true

                    // Not this window's own task: closing the window would
                    // cancel it, and no other window runs it again.
                    Task {
                        // The Mac's Dock forgets a picked icon when the app quits
                        // (a theme icon only while Fanficly Cloud+ is current).
                        if !Self.isDemoMode && !Self.isTestMode {
                            cloudPlus.start()
                            if cloudPlus.isUnlocked { AppIconChanger.applySavedDockIcon() }
                        }

                        // Older builds stored the email address a reader signed
                        // in with; swap it for the AO3 login name (#144) before a
                        // restored Bookmarks or Subscriptions screen loads with it.
                        // Costs a request only when an email is stored.
                        if !Self.isDemoMode {
                            await auth.repairStoredLogin(using: client)
                        }

                        let context = Self.sharedModelContainer.mainContext

                        // Migrate legacy single folder to folders array if needed
                        if let works = try? context.fetch(FetchDescriptor<Work>()) {
                            var migratedAny = false
                            for work in works {
                                if let legacyFolder = work.folder {
                                    if !work.folders.contains(where: { $0.name == legacyFolder.name }) {
                                        work.folders.append(legacyFolder)
                                    }
                                    work.folder = nil
                                    migratedAny = true
                                }
                            }
                            if migratedAny {
                                try? context.save()
                            }
                        }

                        // One-time: drop login or error pages older builds saved
                        // as EPUBs, so those works stop showing as Downloaded.
                        if !Self.isDemoMode {
                            WorkPersistence.removeInvalidEPUBsIfNeeded()
                        }

                        let iCloudEnabled = UserDefaults.standard.bool(forKey: "settings.iCloudSyncEnabled")
                        if iCloudEnabled && !Self.isDemoMode {
                            let sync = iCloudSyncManager.shared
                            // Adopt the newest cloud backup automatically, not just
                            // on an empty library: restore is a conservative merge
                            // (positions and flags only advance, chapters only
                            // grow), so pulling at every launch is safe and keeps
                            // iPhone and Mac in step without a manual Restore. The
                            // stamp skips the work when the cloud file is unchanged
                            // since this device last applied or wrote it.
                            if sync.isBackupAvailable && sync.cloudBackupHasUnappliedChanges {
                                if await sync.restoreFromiCloud(context: context) {
                                    RestoreDownloadCenter.shared.proposeRedownload(context: context)
                                }
                            }
                        }

                        // One-time: seed Stats from reading history that predates the
                        // feature (and any history just restored from iCloud) so the
                        // Stats tab isn't empty for existing readers. Runs after the
                        // restore above; demo mode seeds its own stats.
                        if !Self.isDemoMode {
                            // Works hidden before the last-read widget honoured hiding (#209).
                            let hidden = (try? context.fetch(FetchDescriptor<HiddenWork>())) ?? []
                            WidgetProgressStore.matchHidden(Set(hidden.map(\.ao3Id)))
                            ReadingStatsBackfill.runIfNeeded(in: context)
                            // One-time: index works saved before every library work
                            // was indexed (only followed ones were). Not every launch:
                            // a rebuild empties Fanficly's Spotlight results while
                            // it runs and drops what Spotlight learned about them.
                            if !UserDefaults.standard.bool(forKey: WorkPersistence.spotlightReindexedKey) {
                                WorkPersistence.reindexLibrary(context: context)
                                UserDefaults.standard.set(true, forKey: WorkPersistence.spotlightReindexedKey)
                            }
                        }
                    }
                }
        }
        .modelContainer(Self.sharedModelContainer)
        .commands {
            SidebarCommands()

            // File → Open AO3 Link… (⇧⌘O): imports a work from its link, as
            // dropping or pasting one does (`OpenAO3LinkModifier`).
            CommandGroup(after: .newItem) {
                OpenAO3LinkMenuButton()
            }

            // Edit → Find (⌘F): Find in this work in the reader, otherwise
            // the Search or Library search field.
            CommandGroup(after: .pasteboard) {
                Divider()
                FindMenuButton()
            }

            // In the system View menu, after Show/Hide Sidebar. ⌘+ / ⌘− are
            // the reader's text size (the Reader menu). RootView keeps the
            // other spellings of these keys (⇧⌘=, ⇧⌘_) as hidden shortcuts,
            // since a menu item shows only one.
            CommandGroup(after: .sidebar) {
                RefreshMenuButton()

                Divider()

                Button("Zoom In") {
                    zoomScale = UIZoom.stepped(zoomScale, in: true)
                }
                .keyboardShortcut("+", modifiers: [.command, .shift])

                Button("Zoom Out") {
                    zoomScale = UIZoom.stepped(zoomScale, in: false)
                }
                .keyboardShortcut("-", modifiers: [.command, .shift])

                Button("Actual Size") {
                    zoomScale = UIZoom.actualSize
                }
                .keyboardShortcut("0", modifiers: [.command])
            }

            GoCommands()

            CommandMenu("Reader") {
                // ⌘← / ⌘→ and ⌘L. Home / End and the turn keys are the
                // reader's own (`ReaderKeyPressModifier`).
                ReaderMenuCommands()

                Divider()

                FindInWorkMenuButton()

                Divider()

                Menu("Reading Mode") {
                    ForEach(ReadingMode.allCases) { mode in
                        Button(action: {
                            modeRaw = mode.rawValue
                        }) {
                            HStack {
                                Text(mode.displayName)
                                if modeRaw == mode.rawValue {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                
                Menu("Theme") {
                    ForEach(ReaderTheme.allCases) { theme in
                        Button(action: {
                            themeRaw = theme.rawValue
                        }) {
                            HStack {
                                Text(theme.displayName)
                                if themeRaw == theme.rawValue {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }

                Divider()

                // The same text size the Aa menu and Settings → Reader set on
                // this device. Bigger Text is ⌘=, not ⌘+: on a US layout ⌘+ is
                // typed as ⇧⌘=, which is Zoom In's key, so "+" here would
                // claim the same keystroke as Zoom In.
                Button("Bigger Text") {
                    fontSizePt = ReaderMetrics.steppedFontSize(fontSizePt, bigger: true)
                }
                .keyboardShortcut("=", modifiers: [.command])

                Button("Smaller Text") {
                    fontSizePt = ReaderMetrics.steppedFontSize(fontSizePt, bigger: false)
                }
                .keyboardShortcut("-", modifiers: [.command])
            }
        }
        .backgroundTask(.appRefresh(BackgroundRefresh.identifier)) {
            BackgroundRefresh.scheduleNext()
            await BackgroundRefresh.runPoll(client: client, container: Self.sharedModelContainer)
        }
        .onChange(of: scenePhase, initial: true) { oldPhase, newPhase in
            updateInAppPolling(for: newPhase)
            // Fanficly Cloud (when signed in) syncs on coming back, every ten
            // minutes while open, and once more on the way out.
            if newPhase == .active {
                CloudSync.shared.becameActive(context: Self.sharedModelContainer.mainContext)
            }
            // A real move to the background, not the initial value: a launch
            // into the background for a refresh mustn't back up meanwhile.
            if newPhase == .background, oldPhase != newPhase {
                // A delete waiting behind its Undo toast runs now, before the
                // backup snapshot, so a suspended app doesn't hold it (#169).
                UndoCenter.shared.commitPending()
                BackgroundRefresh.scheduleNext()
                
                let iCloudEnabled = UserDefaults.standard.bool(forKey: "settings.iCloudSyncEnabled")
                CloudSync.shared.enteredBackground(context: Self.sharedModelContainer.mainContext)
                if iCloudEnabled && !Self.isDemoMode {
                    // The snapshot and a background-task assertion now, the
                    // write off the main actor; it leaves the file alone when
                    // nothing changed, so backgrounding doesn't re-upload the
                    // library every time (#137).
                    iCloudSyncManager.shared.startBackgroundBackup(context: Self.sharedModelContainer.mainContext)
                }
            }
        }
    }

    /// Checks for new chapters while the app is open (#185), never in demo
    /// mode or unit tests. On iPhone and iPad the schedule stops in the
    /// background, where iOS suspends the app and background refresh takes
    /// over. A Mac app keeps running with its window minimized or behind
    /// others, and background refresh isn't something to count on there, so
    /// on the Mac it runs for as long as the app does, like on Windows.
    private func updateInAppPolling(for phase: ScenePhase) {
        guard !Self.isDemoMode, !Self.isTestMode else { return }
        #if !targetEnvironment(macCatalyst)
        if phase == .background {
            InAppPolling.shared.stop()
            return
        }
        #endif
        let client = client
        InAppPolling.shared.start {
            await BackgroundRefresh.runPoll(client: client, container: Self.sharedModelContainer)
        }
    }
}

/// View → Refresh (⌘R): reloads Subscriptions, Bookmarks, Marked for Later
/// or AO3 History, whichever is on screen (F5 on Windows).
private struct RefreshMenuButton: View {
    @FocusedValue(\.refreshList) private var refresh

    var body: some View {
        Button("Refresh") { refresh?() }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(refresh?.isEnabled != true)
    }
}

private struct OpenAO3LinkMenuButton: View {
    @FocusedValue(\.openAO3Link) private var openLink

    var body: some View {
        Button("Open AO3 Link…") { openLink?() }
            .keyboardShortcut("o", modifiers: [.command, .shift])
            .disabled(openLink?.isEnabled != true)
    }
}

/// The Go menu. Each item switches tabs through `RootView`'s own `select(_:)`,
/// as a sidebar click does, so it also clears what's pushed on the old tab;
/// setting `app.selectedTabRaw` alone left the reader (or any other pushed
/// screen) on top of the new tab. Through a focused scene value, so with two
/// windows open it acts on the one in front.
private struct GoCommands: Commands {
    @FocusedValue(\.selectTab) private var selectTab
    @AppStorage(ReadingStatsSetting.storageKey) private var readingStatsEnabled = true

    var body: some Commands {
        CommandMenu("Go") {
            item(.search, key: "1")
            item(.browse, key: "2")
            item(.popular, key: "3")
            item(.library, key: "4")
            item(.recentlyViewed, key: "5")
            item(.authors, key: "6")
            item(.bookmarks, key: "7")
            // ⌘1–⌘9 are all taken, so these two have no ⌘-number shortcut
            // (the Windows app's Ctrl+number list matches).
            item(.markedForLater, key: nil)
            item(.ao3History, key: nil)
            item(.subscriptions, key: "8")
            if readingStatsEnabled {
                item(.stats, key: "9")
            }
            item(.settings, key: ",")
        }
    }

    @ViewBuilder
    private func item(_ tab: SidebarItem, key: KeyEquivalent?) -> some View {
        let button = Button(tab.title) { selectTab?(tab) }
            .disabled(selectTab == nil)
        if let key {
            button.keyboardShortcut(key, modifiers: [.command])
        } else {
            button
        }
    }
}

/// Why the library couldn't be opened at launch, for the one alert that says so.
enum StoreProblem: Hashable {
    case movedAside
    case inMemory
}
