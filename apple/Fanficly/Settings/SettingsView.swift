import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    private enum SettingsRoute: Hashable {
        case login
        case cloud
        case appearance
        case reader
        case hiddenWorks
        case blockedTerms
        case contentPolicy
        case privacy
        case whatsNew
        case support
    }

    @Environment(AuthState.self) private var auth
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    @AppStorage(ContentControl.filterMatureKey) private var filterMature: Bool = true
    @AppStorage("settings.iCloudSyncEnabled") private var iCloudSyncEnabled: Bool = false
    @AppStorage("library.showReadingProgress") private var showReadingProgress = true
    @AppStorage(ColorTheme.storageKey) private var colorThemeRaw: String = ColorTheme.defaultTheme.rawValue
    @AppStorage(ReadingStatsSetting.storageKey) private var readingStatsEnabled = true
    @State private var lastSync: Date? = nil
    @State private var lastBackupFailure: String? = nil
    @State private var showingRestoreSuccess = false
    @State private var showingRestoreFailure = false
    /// Why the last Restore didn't work, for the Restore Failed alert.
    @State private var restoreFailure: RestoreFailure?
    @State private var isRestoring = false
    @State private var isSyncing = false
    /// What the last Sync Now did, shown under "Last synced" until the
    /// screen goes away.
    @State private var syncResult: String? = nil
    /// The Sync Now line is a partial success (a warning, not a checkmark).
    @State private var syncResultIsWarning = false
    @State private var showingClearConfirmation = false
    @State private var clearResult: ClearResultAlert? = nil
    @State private var exportItem: ShareItem? = nil
    @State private var showingImporter = false
    @State private var fileAlert: LibraryFileAlert? = nil
    private let syncManager = iCloudSyncManager.shared

    var body: some View {
        List {
            Section("Account") {
                NavigationLink(value: SettingsRoute.login) {
                    if let username = auth.username {
                        // An expired session (#131): the sign-in form is one tap away.
                        LabeledContent("AO3 Login", value: auth.isSessionExpired
                                       ? String(localized: "Session expired for \(username)") : username)
                    } else {
                        Text("AO3 Login")
                    }
                }
                NavigationLink(value: SettingsRoute.cloud) {
                    LabeledContent("Fanficly Cloud") {
                        if CloudSync.shared.isSignedIn {
                            Text(CloudSync.shared.email ?? String(localized: "Signed in"))
                        } else {
                            Text("Off")
                        }
                    }
                }
            }
            Section("Appearance") {
                NavigationLink(value: SettingsRoute.appearance) {
                    LabeledContent("App Color & Icon") {
                        Text(CloudPlus.effective(ColorTheme.stored(colorThemeRaw),
                                                 unlocked: CloudPlusStore.shared.isUnlocked).title)
                    }
                }
            }
            Section("Reader") {
                NavigationLink("Theme & typography", value: SettingsRoute.reader)
            }
            Section {
                Toggle("Show reading progress", isOn: $showReadingProgress)
            } header: {
                Text("Library")
            } footer: {
                Text("Shows a progress bar and percentage on works you've started. Your reading position is always saved — this only hides the display.")
            }
            Section {
                Toggle("Keep reading stats", isOn: $readingStatsEnabled)
            } header: {
                Text("Reading Stats")
            } footer: {
                Text("Records your reading time and the stories you finish for the Stats tab. Turned off, nothing new is recorded, Stats is hidden and your reading streak pauses. What's already recorded is kept, and comes back if you turn this on again.")
            }
            NotificationsSettingsSection()
            Section("iCloud Sync") {
                Toggle("Sync Library to iCloud", isOn: $iCloudSyncEnabled)
                    .onChange(of: iCloudSyncEnabled) { _, newValue in
                        if newValue {
                            let worksCount = (try? context.fetchCount(FetchDescriptor<Work>())) ?? 0
                            if worksCount == 0 && syncManager.isBackupAvailable {
                                isRestoring = true
                                Task {
                                    restoreFailure = await syncManager.restore(context: context)
                                    let success = restoreFailure == nil
                                    isRestoring = false
                                    if success {
                                        lastSync = syncManager.lastBackupDate
                                        showingRestoreSuccess = true
                                        RestoreDownloadCenter.shared.proposeRedownload(context: context)
                                    } else {
                                        showingRestoreFailure = true
                                    }
                                }
                            }
                        }
                    }
                    .disabled(isRestoring || isSyncing)
                
                if iCloudSyncEnabled {
                    if let date = lastSync {
                        LabeledContent("Last synced", value: date.formatted())
                    } else {
                        // A backup that's in iCloud but not on this device yet has no date here.
                        LabeledContent("Last synced") {
                            Text(syncManager.isBackupAvailable ? "Not downloaded yet" : "Never")
                        }
                    }
                    
                    if let lastBackupFailure {
                        Label {
                            Text("Last backup didn't run: \(lastBackupFailure)")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.secondary)
                    }

                    if let syncResult {
                        Label {
                            Text(syncResult)
                        } icon: {
                            Image(systemName: syncResultIsWarning ? "exclamationmark.triangle" : "checkmark.circle")
                                .accessibilityHidden(true)
                        }
                        .foregroundStyle(.secondary)
                    }

                    Button {
                        isSyncing = true
                        syncResult = nil
                        Task {
                            let result = await syncManager.syncNow(context: context)
                            isSyncing = false
                            lastSync = syncManager.lastBackupDate
                            lastBackupFailure = syncManager.backupProblem
                            syncResult = Self.syncResultMessage(result)
                            syncResultIsWarning = result.restoreFailed || !result.backup.succeeded
                            if let message = syncResult ?? lastBackupFailure {
                                announce(message)
                            }
                            if result.restored {
                                RestoreDownloadCenter.shared.proposeRedownload(context: context)
                            }
                        }
                    } label: {
                        if isSyncing {
                            HStack {
                                Text("Syncing...")
                                Spacer()
                                ProgressView()
                            }
                        } else {
                            Text("Sync Now")
                        }
                    }
                    .disabled(isRestoring || isSyncing)
                    
                    if syncManager.isBackupAvailable || isRestoring {
                        Button {
                            isRestoring = true
                            Task {
                                restoreFailure = await syncManager.restore(context: context)
                                let success = restoreFailure == nil
                                isRestoring = false
                                if success {
                                    lastSync = syncManager.lastBackupDate
                                    showingRestoreSuccess = true
                                    RestoreDownloadCenter.shared.proposeRedownload(context: context)
                                } else {
                                    showingRestoreFailure = true
                                }
                            }
                        } label: {
                            if isRestoring {
                                HStack {
                                    Text("Restoring...")
                                    Spacer()
                                    ProgressView()
                                }
                            } else {
                                Text("Restore from iCloud")
                            }
                        }
                        .disabled(isRestoring || isSyncing)
                    }
                    
                    Button("Clear iCloud Data", role: .destructive) {
                        showingClearConfirmation = true
                    }
                    .disabled(isRestoring || isSyncing)
                    .confirmationDialog("Clear iCloud Data?", isPresented: $showingClearConfirmation,
                                        titleVisibility: .visible) {
                        Button("Clear and Turn Off Sync", role: .destructive) {
                            cleariCloudData(turnOffSync: true)
                        }
                        Button("Clear and Keep Syncing", role: .destructive) {
                            cleariCloudData(turnOffSync: false)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This deletes your library backup from iCloud. Your other devices that sync use the same backup, so they won't get changes from it until one of them backs up again. Your library on this device isn't affected. If sync stays on, this device starts a new backup with its next change.")
                    }
                } else {
                    Button {
                        isRestoring = true
                        Task {
                            restoreFailure = await syncManager.restore(context: context)
                            let success = restoreFailure == nil
                            isRestoring = false
                            if success {
                                iCloudSyncEnabled = true
                                lastSync = syncManager.lastBackupDate
                                showingRestoreSuccess = true
                                RestoreDownloadCenter.shared.proposeRedownload(context: context)
                            } else {
                                showingRestoreFailure = true
                            }
                        }
                    } label: {
                        if isRestoring {
                            HStack {
                                Text("Restoring...")
                                Spacer()
                                ProgressView()
                            }
                        } else {
                            Text("Restore Library from iCloud")
                        }
                    }
                    .disabled(isRestoring || isSyncing)
                }
            }
            Section {
                Button("Export Library File…") {
                    do {
                        exportItem = ShareItem(url: try syncManager.exportLibraryFile(context: context))
                    } catch {
                        fileAlert = .exportFailed
                    }
                }
                .disabled(isRestoring || isSyncing)
                Button("Import Library File…") {
                    showingImporter = true
                }
                .disabled(isRestoring || isSyncing)
                Button("Export Spreadsheet (CSV)…") {
                    do {
                        exportItem = ShareItem(url: try LibraryCSV.writeTemporaryFile(context: context))
                        announce(String(localized: "The spreadsheet is ready to share."))
                    } catch {
                        fileAlert = .spreadsheetFailed
                    }
                }
            } header: {
                Text("Library File")
            } footer: {
                Text("The library file saves your library, reading progress, stats and settings as a file you can keep anywhere, or opens one from another device, including Fanficly for Windows. Importing adds the file's works to your library without moving reading progress backwards. The spreadsheet lists every work with its AO3 link and details, for Numbers, Excel, Google Sheets or a reading tracker; it can't be imported back.")
            }
            EPUBStorageSection()
            Section {
                Toggle("Filter mature & explicit works", isOn: $filterMature)
                NavigationLink("Hidden works", value: SettingsRoute.hiddenWorks)
                NavigationLink("Blocked tags & authors", value: SettingsRoute.blockedTerms)
                NavigationLink("Content policy", value: SettingsRoute.contentPolicy)
            } header: {
                Text("Content & Safety")
            } footer: {
                Text("Fanficly shows works from Archive of Our Own, which are created by other users. Filtering hides Mature- and Explicit-rated works; hiding removes individual works from your results; blocking a tag or author removes every work that has it.")
            }
            Section("Privacy") {
                NavigationLink("What this app sees and stores", value: SettingsRoute.privacy)
            }
            Section("About") {
                LabeledContent("Version", value: Bundle.main.shortVersionString)
                // Every release's highlights (#422), the same text the
                // pop-up after an update shows.
                NavigationLink(value: SettingsRoute.whatsNew) {
                    Label("What's New", systemImage: "sparkles")
                }
                Link(destination: URL(string: "https://github.com/yennster/fanficly")!) {
                    Label("Source on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                NavigationLink(value: SettingsRoute.support) {
                    Label("Get Help", systemImage: "questionmark.circle")
                }
                .accessibilityIdentifier("settings.support")
                Link(destination: ReviewPrompter.writeReviewURL) {
                    Label("Rate Fanficly on the App Store", systemImage: "star")
                }
                // Opening the review page also stops the automatic rating
                // prompt, but only once the system has accepted the link.
                .environment(\.openURL, OpenURLAction { url in
                    openURL(url) { accepted in
                        if accepted { ReviewPrompter.shared.openedReviewPage() }
                    }
                    return .handled
                })
            }
        }
        .navigationTitle("Settings")
        // A widget, Spotlight or notification tap opens the reader over this
        // tab, and its byline, series and tag links push these.
        .workAndAuthorDestinations()
        .navigationDestination(for: SettingsRoute.self) { route in
            switch route {
            case .login:
                LoginView()
            case .cloud:
                CloudSettingsView()
            case .appearance:
                AppearanceSettingsView()
            case .reader:
                ReaderSettingsView()
            case .hiddenWorks:
                HiddenWorksView()
            case .blockedTerms:
                BlockedTermsView()
            case .contentPolicy:
                ContentPolicyView()
            case .privacy:
                PrivacyTransparencyView()
            case .whatsNew:
                WhatsNewHistoryView()
            case .support:
                SupportView()
            }
        }
        .onAppear {
            lastSync = syncManager.lastBackupDate
            lastBackupFailure = syncManager.backupProblem
            syncResult = nil
        }
        .onChange(of: filterMature) { _, _ in
            syncManager.queueBackup(context: context)
        }
        .alert("Library Restored", isPresented: $showingRestoreSuccess) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your library and settings have been successfully restored from iCloud.")
        }
        .alert("Restore Failed", isPresented: $showingRestoreFailure) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(restoreFailure?.message
                 ?? String(localized: "Could not restore backup from iCloud. Please make sure you are logged into iCloud and try again."))
        }
        .sheet(item: $exportItem) { ShareSheet(items: [$0.url]) }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            do {
                try syncManager.importLibraryFile(at: url, context: context)
                fileAlert = .imported
                RestoreDownloadCenter.shared.proposeRedownload(context: context)
            } catch {
                fileAlert = .importFailed
            }
        }
        .alert(
            fileAlert?.title ?? "",
            isPresented: Binding(get: { fileAlert != nil }, set: { if !$0 { fileAlert = nil } }),
            presenting: fileAlert
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { alert in
            Text(alert.message)
        }
        .alert(clearResult?.title ?? "", isPresented: Binding(
            get: { clearResult != nil },
            set: { if !$0 { clearResult = nil } }
        ), presenting: clearResult) { _ in
            Button("OK", role: .cancel) {}
        } message: { result in
            Text(result.message)
        }
    }

    /// The line Sync Now leaves under "Last synced". When the backup didn't
    /// write, `backupProblem` says why, so this only mentions a restore that
    /// still brought changes in.
    static func syncResultMessage(_ result: SyncNowResult) -> String? {
        guard result.backup.succeeded else {
            return result.restored
                ? String(localized: "Changes from your other devices were added to your library, but this device's backup didn't run.")
                : nil
        }
        if result.restored {
            return String(localized: "Synced. Changes from your other devices were added to your library.")
        }
        if result.restoreFailed {
            return String(localized: "Backed up, but changes from your other devices couldn't be brought in. Fanficly will try again the next time it opens.")
        }
        return String(localized: "Synced. Your library is backed up to iCloud.")
    }

    private func cleariCloudData(turnOffSync: Bool) {
        // The clear cancels a queued backup and nothing backs up in between
        // (both run on the main actor), so sync goes off after it, and only
        // when it worked: otherwise Clear iCloud Data must stay on screen to
        // try again.
        let outcome = syncManager.clearFromiCloud()
        let turnedOff = turnOffSync && (outcome == .cleared || outcome == .nothingToClear)
        if turnedOff { iCloudSyncEnabled = false }
        lastSync = syncManager.lastBackupDate
        lastBackupFailure = syncManager.backupProblem
        syncResult = nil
        let alert = ClearResultAlert(outcome, syncTurnedOff: turnedOff)
        clearResult = alert
        announce(alert.message)
    }

    private func announce(_ message: String) {
        #if os(iOS)
        UIAccessibility.post(notification: .announcement, argument: message)
        #endif
    }
}

/// Settings → Storage (#173): how much room the saved EPUB files take, and a
/// button that removes them all. The saved chapter text stays, so every story
/// still reads offline, still shows as Downloaded and still exports as EPUB
/// (built from the text).
struct EPUBStorageSection: View {
    @Environment(\.modelContext) private var context
    @State private var storage = WorkPersistence.EPUBStorage(count: 0, bytes: 0)
    @State private var confirming = false
    @State private var exporter = BulkEPUBExporter()
    @State private var exportPlan: BulkEPUBExporter.Plan?

    var body: some View {
        Section {
            LabeledContent("Saved EPUB files", value: Self.summary(storage))
                .confirmationDialog(Self.exportTitle(exportPlan), isPresented: Binding(
                    get: { exportPlan != nil }, set: { if !$0 { exportPlan = nil } }),
                                    titleVisibility: .visible, presenting: exportPlan) { plan in
                    Button("Export") { exporter.start(plan, context: context) }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("Makes one EPUB file per story from what's saved on this device, without going online, then opens the share sheet so you can save them to Files, AirDrop them or open them in Books.")
                }
                .sheet(isPresented: Binding(
                    get: { exporter.shareURLs != nil }, set: { if !$0 { exporter.shareURLs = nil } })) {
                    ShareSheet(items: exporter.shareURLs ?? [])
                }
                .alert("Export Failed", isPresented: Binding(
                    get: { exporter.errorMessage != nil }, set: { if !$0 { exporter.errorMessage = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(exporter.errorMessage ?? "")
                }
            if let progress = exporter.progress {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))) {
                        Text("Exporting EPUBs… \(progress.done) of \(progress.total)")
                    }
                    Button("Cancel Export", role: .cancel) { exporter.cancel() }
                        .buttonStyle(.borderless)
                }
            } else {
                Button("Export All Downloaded EPUBs…") {
                    let plan = BulkEPUBExporter.plan(in: context)
                    if plan.count == 0 {
                        exporter.errorMessage = String(localized: "There were no downloaded stories to export.")
                    } else {
                        exportPlan = plan
                    }
                }
            }
            Button("Remove Saved EPUB Files…", role: .destructive) {
                confirming = true
            }
            .disabled(storage.count == 0)
            .confirmationDialog("Remove \(storage.count) saved EPUB \(storage.count == 1 ? "file" : "files")?",
                                isPresented: $confirming, titleVisibility: .visible) {
                Button("Remove EPUB Files", role: .destructive) {
                    let removed = WorkPersistence.removeAllSavedEPUBs()
                    refresh()
                    #if os(iOS)
                    UIAccessibility.post(notification: .announcement,
                                         argument: "Removed \(removed) EPUB \(removed == 1 ? "file" : "files").")
                    #endif
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your stories stay saved and still read offline. Export can still make an EPUB of any saved story.")
            }
        } header: {
            Text("Storage")
        } footer: {
            Text("Save Offline keeps AO3's EPUB file of each story as well as its text, so you can export it to another app even when you're offline. Removing the files frees up space; your stories, reading progress and Downloaded badges stay. Books you imported keep their original files.")
        }
        .onAppear(perform: refresh)
    }

    /// "Export 12 EPUB files (about 4.5 MB)?"
    static func exportTitle(_ plan: BulkEPUBExporter.Plan?) -> String {
        guard let plan else { return "" }
        let size = ByteCountFormatter.string(fromByteCount: plan.estimatedBytes, countStyle: .file)
        return String(localized: "Export \(plan.count) EPUB \(plan.count == 1 ? "file" : "files") (about \(size))?")
    }

    private func refresh() {
        storage = WorkPersistence.savedEPUBStorage()
    }

    static func summary(_ storage: WorkPersistence.EPUBStorage) -> String {
        guard storage.count > 0 else { return String(localized: "None") }
        let size = ByteCountFormatter.string(fromByteCount: storage.bytes, countStyle: .file)
        return String(localized: "\(storage.count) \(storage.count == 1 ? "file" : "files"), \(size)")
    }
}

/// The alert Clear iCloud Data ends with, saying what really happened.
struct ClearResultAlert {
    let title: String
    let message: String

    init(_ outcome: ClearOutcome, syncTurnedOff: Bool) {
        let syncNote = syncTurnedOff
            ? String(localized: "Sync is now off on this device.")
            : String(localized: "Sync is still on, so this device starts a new backup with its next change.")
        switch outcome {
        case .cleared:
            title = String(localized: "iCloud Data Cleared")
            message = String(localized: "Your library backup was deleted from iCloud.") + " " + syncNote
        case .nothingToClear:
            title = String(localized: "Nothing to Clear")
            message = String(localized: "There's no library backup in iCloud.") + " " + syncNote
        case .waitingForDownload:
            title = String(localized: "Not Cleared Yet")
            message = String(localized: "The backup in iCloud is still downloading to this device, so it couldn't be deleted yet. Try again in a minute.")
        case .iCloudUnavailable:
            title = String(localized: "Couldn't Clear iCloud Data")
            message = BackupOutcome.iCloudUnavailable.failureMessage ?? ""
        case .failed(let reason):
            title = String(localized: "Couldn't Clear iCloud Data")
            message = reason
        }
    }
}

/// The outcome alerts for exporting and importing a library file.
private enum LibraryFileAlert: String, Identifiable {
    case imported, importFailed, exportFailed, spreadsheetFailed

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .imported: "Library Imported"
        case .importFailed: "Import Failed"
        case .exportFailed, .spreadsheetFailed: "Export Failed"
        }
    }

    var message: LocalizedStringKey {
        switch self {
        case .imported: "The file's works, reading progress and stats have been added to your library."
        case .importFailed: "That file couldn't be imported. Make sure it's a Fanficly library file and try again."
        case .exportFailed: "Your library couldn't be written to a file. Please try again."
        case .spreadsheetFailed: "The spreadsheet couldn't be written. Please try again."
        }
    }
}

struct PrivacyTransparencyView: View {
    /// The full policy, the one the App Store listing links to: the repository's
    /// PRIVACY.md, published on the website (.github/scripts/website-docs.py).
    static let policyURL = URL(string: "https://fanficly.app/privacy")!

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What this app sees and stores")
                    .font(.title2).bold()

                Text("Fanficly works on your device. Besides AO3, the only server it talks to is Fanficly Cloud, and only if you sign in to it.")

                section(
                    "What we collect",
                    "Nothing. No analytics, no automatic crash reports, no device IDs, no telemetry."
                )
                section(
                    "What's stored on your device",
                    """
                    • Your AO3 username and AO3's sign-in cookies (in the Keychain), so you stay logged in. Your password is never stored.
                    • Your Fanficly Cloud sign-in (in the Keychain), if you signed in.
                    • Works you've saved offline, your notes and tags on them, and your reading position (in app storage).
                    • Your preferences (theme, font size).
                    • What the widgets show: the story you read last, your reading streak, and short lists of saved searches, folders, subscriptions and recommendations.
                    • The title, author, summary and tags of works in your Library, in your device's on-device Spotlight index so system search can find them. Removing a work removes it.
                    • A short record of recent app crashes (when, which build and what kind), only ever added to a message you send from Settings → About → Get Help.
                    """
                )
                section(
                    "What goes off your device",
                    """
                    • Requests to archiveofourown.org so you can read, search and log in, and so Fanficly can check works, authors and saved searches you follow for new chapters, sometimes in the background.
                    • Your reader profiles, last-read progress and reading days, synced automatically through your own iCloud.
                    • An optional backup of your library and settings in your private iCloud storage, if Sync Library to iCloud is on.
                    • Images in stories, fetched from the author's image host, only if you turn on Show images in stories.
                    • Your library's works with their AO3 details, your notes, tags, folders, stars and pins, reading places and reading time, to Fanficly Cloud, only if you sign in to it in Settings → Fanficly Cloud. Chapter text never leaves your device.
                    • The diagnostics in Settings → About → Get Help (versions, settings and counts, never names or titles), only when you send them yourself by email or in GitHub Discussions, where you can read and edit them first.
                    Without a Fanficly Cloud account, nothing is ever sent to us.
                    """
                )
                section(
                    "How to delete everything",
                    "Log out of AO3 first, clear your iCloud backup in Settings → iCloud Sync if you turned it on, then delete the app. Your device's own iCloud backups can still hold a copy until they're replaced. If you signed in to Fanficly Cloud, delete your account on cloud.fanficly.app (Account → Delete account), which erases everything it holds."
                )
                Link(destination: Self.policyURL) {
                    Label("Read the full privacy policy", systemImage: "arrow.up.right.square")
                }
            }
            .padding()
        }
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func section(_ title: LocalizedStringKey, _ body: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(body).foregroundStyle(.secondary)
        }
    }
}

extension Bundle {
    var shortVersionString: String {
        (object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.1.0"
    }
}

#Preview {
    NavigationStack { SettingsView() }
        .environment(AuthState())
}
