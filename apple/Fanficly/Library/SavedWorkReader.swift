import SwiftUI
import SwiftData
import UIKit // UIAccessibility announcements

/// Opens a story the way the Library does when it's saved there (the saved
/// reader: offline text, or fetched on demand for a bookmark-only save), and
/// the live work page when it isn't. Recently Viewed and Subscriptions push
/// it (#175), so a downloaded story opens offline from them too. Resolved when
/// the screen is built, like `ResumeWorkRoute`, so a story saved or removed
/// since the list drew opens the right way. Notification routes stay live on
/// purpose: a saved copy lacks the new chapter the alert is about.
struct SavedFirstWorkRoute: Hashable {
    let workId: Int
}

extension View {
    /// The destination for `SavedFirstWorkRoute`. Apply once per
    /// `NavigationStack` root that pushes the route.
    func savedFirstWorkDestination() -> some View {
        navigationDestination(for: SavedFirstWorkRoute.self) { route in
            SavedFirstWorkView(workId: route.workId)
        }
    }
}

private struct SavedFirstWorkView: View {
    @Environment(\.modelContext) private var context
    let workId: Int

    var body: some View {
        // A story waiting behind the Library's Undo toast is about to be
        // deleted: the reader would be left on a deleted Work, so it opens live.
        if !UndoCenter.shared.isPending(UndoCenter.Key.work(workId)),
           let work = WorkPersistence.savedWork(ao3Id: workId, in: context) {
            SavedWorkReader(work: work)
        } else {
            WorkDetailView(workId: workId)
        }
    }
}

/// Reader for a work in the Library.
/// - Downloaded works (chapters saved on device) read fully offline.
/// - Bookmarked-only works have no saved chapter text, so we fetch it from
///   AO3 on demand. From here you can also download it for offline reading.
/// - A download behind AO3 (a work in progress with new chapters the app
///   knows of) shows "3 new chapters on AO3 · Update" after its last saved
///   chapter, and the More menu's "Update Download" refreshes it any time
///   (#180): one fetch, saved over the old copy, the reader staying put.
struct SavedWorkReader: View {
    @Environment(\.ao3Client) private var client
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var systemColorScheme
    @AppStorage(ReaderProfile.deviceKey("reader.theme")) private var themeRaw: String = ReaderTheme.system.rawValue
    let work: Work

    @State private var payload: AO3WorkPayload?
    /// The reader is in full screen: no toolbar items at all.
    @State private var readerFullScreen = false
    @State private var isLoading = false
    @State private var errorMessage: String?
    /// Why Save Offline failed, shown in an alert: the reader covers the
    /// screen, so `errorMessage`'s placeholder never shows while reading.
    @State private var saveError: String?
    @State private var isSavingOffline = false
    @State private var isDownloaded = false
    /// An update of the saved copy is running (the banner's or the menu's).
    @State private var isUpdating = false
    /// Chapters AO3 has beyond the saved ones, as far as the app knows.
    @State private var newChapterCount = 0
    @State private var showingComments = false
    @State private var showingBookmark = false
    @State private var currentChapterIndex = 1
    @State private var isResolvingComments = false
    @State private var exporter = WorkExporter()
    @State private var kudos = KudosGiver()
    @State private var subscriber = WorkSubscriber()

    private var hasOfflineText: Bool { !work.chapters.isEmpty }
    /// An imported book that isn't on AO3: no comments, kudos or downloads.
    private var isLocalBook: Bool { EPUBImport.isLocalWork(work.ao3Id) }

    /// AO3 chapter id for the chapter currently on screen (per-chapter comments).
    /// nil → CommentsView falls back to the work-level thread.
    private var currentChapterAoId: Int? {
        if hasOfflineText {
            return work.chapters.first(where: { $0.index == currentChapterIndex })?.aoId
        }
        return payload?.chapters.first(where: { $0.index == currentChapterIndex })?.aoId
    }

    private var totalChapterCount: Int {
        if hasOfflineText { return work.chapters.count }
        return payload?.chapters.count ?? work.totalChapters ?? work.chapterCount
    }

    /// The reader's themed page colour (same derivation as `ReaderView`), so the
    /// screen is opaque from the first frame instead of letting the Library list
    /// show through while a bookmarked work loads on demand.
    private var readerBackground: Color {
        let theme = ReaderTheme(rawValue: themeRaw) ?? .system
        let scheme = theme.preferredColorScheme ?? systemColorScheme
        return theme.background(for: scheme)
    }

    var body: some View {
        Group {
            // A fetched payload wins over saved text, so saving it offline
            // mid-read keeps this one reader: switching branches would be a
            // new view, stopping narration and re-paginating. Both hold the
            // same chapters.
            if let payload {
                ReaderView(payload: payload, currentChapter: $currentChapterIndex)
            } else if hasOfflineText {
                ReaderView(work: work, currentChapter: $currentChapterIndex, newChapters: newChaptersNotice)
            } else if isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading from AO3…").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Couldn't load", systemImage: "wifi.exclamationmark")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Retry") { Task { await load() } }
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(readerBackground.ignoresSafeArea())
        .onPreferenceChange(ReaderFullScreenKey.self) { readerFullScreen = $0 }
        .toolbar {
            if !readerFullScreen && !isLocalBook {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        Task {
                            isResolvingComments = true
                            await ensureChapterIds()
                            isResolvingComments = false
                            showingComments = true
                        }
                    } label: {
                        if isResolvingComments {
                            ProgressView()
                        } else {
                            Label("Comments", systemImage: "bubble.left.and.bubble.right")
                        }
                    }
                    .disabled(isResolvingComments)
                    .accessibilityLabel("Comments")

                    // Kudos, share and save-offline live in one More menu so this plus the
                    // reader's own items (chapters, Aa, minimize) stay within the
                    // ~5 trailing icons the iPhone nav bar fits before it spills
                    // into its own overflow. Not an ellipsis symbol: Apple keeps
                    // that for the system overflow (iPhone Duo's vertical strip).
                    Menu {
                        KudosMenuButton(workId: work.ao3Id, giver: kudos)
                        Button {
                            showingBookmark = true
                        } label: {
                            Label("Bookmark on AO3", systemImage: "bookmark.square")
                        }
                        WorkExportButton(workId: work.ao3Id, title: work.title,
                                         exporter: exporter, useTextLabel: true)
                        if canUpdate {
                            // Saved: refresh it from AO3 rather than a
                            // disabled "Downloaded" (#180).
                            Button {
                                Task { await updateDownload() }
                            } label: {
                                Label(newChapterCount > 0 ? "Update Download (\(newChapterCount) new)" : "Update Download",
                                      systemImage: "arrow.triangle.2.circlepath")
                            }
                            .disabled(isUpdating)
                        } else {
                            // Downloaded with a fetched payload: that is
                            // AO3's current copy, so there's nothing to update.
                            Button {
                                Task { await saveOffline() }
                            } label: {
                                Label(isDownloaded ? "Downloaded" : "Download",
                                      systemImage: isDownloaded ? "checkmark.circle.fill" : "arrow.down.circle")
                            }
                            .disabled(isSavingOffline || isDownloaded)
                        }
                        SubscribeMenuButton(workId: work.ao3Id, title: work.title, author: work.authorName,
                                            chapterCount: payload?.summary.chapterCount,
                                            subscriber: subscriber)
                    } label: {
                        if isSavingOffline || isUpdating || exporter.isExporting || kudos.isSending || subscriber.isSending {
                            ProgressView()
                        } else {
                            Label("More", systemImage: "book.circle")
                        }
                    }
                    .accessibilityLabel("More")
                    .accessibilityInputLabels(["More", "Work options", "Options"])
                }
            }
        }
        .sheet(isPresented: $showingComments) {
            CommentsView(workId: work.ao3Id, workTitle: work.title,
                         chapterId: currentChapterAoId,
                         chapterNumber: currentChapterIndex,
                         totalChapters: totalChapterCount)
        }
        .sheet(isPresented: $showingBookmark) {
            AO3BookmarkSheet(workId: work.ao3Id, workTitle: work.title)
        }
        // On the screen view, NOT inside the menu — see WorkExporter's docs.
        .workExportPresentation(exporter)
        .kudosPresentation(kudos, workId: work.ao3Id)
        .subscribePresentation(subscriber, workId: work.ao3Id)
        .saveOfflineAlert($saveError)
        .task { await load() }
        .onAppear {
            isDownloaded = WorkPersistence.isDownloaded(work)
            refreshNewChapterCount()
            WorkPersistence.recordView(work: work, into: context)
        }
    }

    /// Saved text read from the device: the menu offers an update instead
    /// of Save Offline (which would only fetch the EPUB and leave stale
    /// chapters). A fetched payload is AO3's current copy.
    private var canUpdate: Bool {
        hasOfflineText && payload == nil
    }

    /// The banner after the last saved chapter, while AO3 is known to be ahead.
    private var newChaptersNotice: NewChaptersNotice? {
        guard newChapterCount > 0, !isLocalBook else { return nil }
        return NewChaptersNotice(count: newChapterCount, isUpdating: isUpdating) {
            Task { await updateDownload() }
        }
    }

    private func refreshNewChapterCount() {
        newChapterCount = isLocalBook ? 0 : DownloadUpdate.newChapterCount(for: work, in: context)
    }

    /// Brings the saved copy up to date: one throttled fetch of the whole
    /// work, saved over the old chapters (the reader stays on this view and
    /// keeps its place; new chapters join the end), then the EPUB again.
    /// When the fetch fails, or AO3 now has fewer chapters than are saved,
    /// the old copy stays as it was.
    private func updateDownload() async {
        guard !isUpdating else { return }
        isUpdating = true
        defer { isUpdating = false }
        let fetched: AO3WorkPayload
        do {
            fetched = try await client.fetchWork(id: work.ao3Id)
        } catch let error where WorkPersistence.isGoneFromAO3(error) {
            saveError = "AO3 doesn't have this work anymore, so there's nothing to update. Your saved copy stays as it is."
            return
        } catch {
            saveError = "Couldn't get the new chapters from AO3, so the saved copy is unchanged: \(error.localizedDescription)"
            return
        }
        // Deleted while the fetch ran (its Undo toast gone): don't bring it back.
        guard work.modelContext != nil, !work.isDeleted else { return }
        // Updating a work whose delete is still behind Undo keeps it, like Save Offline (#169).
        UndoCenter.shared.cancel(UndoCenter.Key.work(work.ao3Id))
        let outcome = DownloadUpdate.apply(fetched, to: work, in: context)
        iCloudSyncManager.shared.queueBackup(context: context)
        newChapterCount = 0
        switch outcome {
        case .keptLonger(let saved, let onAO3):
            saveError = "AO3 now has \(onAO3) \(onAO3 == 1 ? "chapter" : "chapters"), fewer than the \(saved) saved on this device, so the saved copy was kept as it is."
            return
        case .updated(let added):
            announce(added > 0
                ? "Download updated: \(added) new \(added == 1 ? "chapter" : "chapters")"
                : "Download updated")
        }
        do {
            try await WorkPersistence.downloadEPUBIfOnAO3(workId: work.ao3Id, client: client)
            isDownloaded = true
        } catch {
            saveError = "The new chapters are saved for offline reading, but the EPUB download failed: \(error.localizedDescription)"
        }
    }

    /// Tells VoiceOver how an update ended: its button has gone by then.
    private func announce(_ message: String) {
        UIAccessibility.post(notification: .announcement, argument: NSAttributedString(
            string: message, attributes: [.accessibilitySpeechQueueAnnouncement: true]))
    }

    /// Downloaded works saved before per-chapter comments have no chapter ids,
    /// so the reader can't tell which chapter's thread to load (it falls back to
    /// the work/first-chapter thread, often empty). Resolve them once from the
    /// work page and persist — a one-time fetch per old download; new downloads
    /// already carry ids. No-op (and silent on failure) when ids are present or
    /// the work isn't downloaded.
    private func ensureChapterIds() async {
        guard hasOfflineText, currentChapterAoId == nil else { return }
        guard let fetched = try? await client.fetchWork(id: work.ao3Id) else { return }
        var changed = false
        for ch in fetched.chapters {
            guard let id = ch.aoId,
                  let local = work.chapters.first(where: { $0.index == ch.index }),
                  local.aoId == nil else { continue }
            local.aoId = id
            changed = true
        }
        if changed { try? context.save() }
    }

    private func load() async {
        guard !hasOfflineText, !isLocalBook, payload == nil else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            payload = try await client.fetchWork(id: work.ao3Id)
        } catch let error where WorkPersistence.isGoneFromAO3(error) {
            // Gone from AO3 (deleted after it was imported from an EPUB on
            // another device): read the text that device put in the iCloud
            // backup, unless this device's download was removed on purpose.
            if !WorkPersistence.removedDownloads().contains(work.ao3Id),
               let chapters = await WorkPersistence.backedUpChapters(workId: work.ao3Id),
               work.modelContext != nil, !work.isDeleted {
                WorkPersistence.saveBackedUpText(chapters, to: work, in: context)
                iCloudSyncManager.shared.queueBackup(context: context)
                isDownloaded = true
                return
            }
            errorMessage = WorkPersistence.removedDownloads().contains(work.ao3Id)
                ? "AO3 doesn't have this work anymore, and its download was removed from this device. Choose Download in the More menu to bring its text back from your iCloud backup."
                : "AO3 doesn't have this work anymore, and its text isn't on this device. If another device has it downloaded, turn on iCloud Sync on both, then choose Download in the More menu."
        } catch {
            errorMessage = "This bookmarked work loads on demand. Connect to the internet to read it, then choose Download in the More menu to keep it on this device."
        }
    }

    /// Saves the chapter text (when it isn't stored yet), then AO3's EPUB.
    /// Downloaded means the text is saved (#173), so the work is marked
    /// Downloaded once the text is in, even if the EPUB then fails: Export
    /// builds an EPUB from the saved text when AO3's file isn't there.
    private func saveOffline() async {
        isSavingOffline = true
        defer { isSavingOffline = false }
        // Saving a work deleted a moment ago keeps it: its delete, still
        // behind the Undo toast, never runs (#169).
        UndoCenter.shared.cancel(UndoCenter.Key.work(work.ao3Id))
        if let payload {
            _ = WorkPersistence.upsert(payload: payload, into: context)
            iCloudSyncManager.shared.queueBackup(context: context)
        } else if !hasOfflineText {
            do {
                // AO3's text, or the iCloud backup's when AO3 no longer has
                // the work (one imported from an EPUB on another device).
                let text = try await WorkPersistence.offlineText(workId: work.ao3Id, client: client)
                guard work.modelContext != nil, !work.isDeleted else { return }
                WorkPersistence.save(text, to: work, in: context)
                iCloudSyncManager.shared.queueBackup(context: context)
                if case .backedUp = text {
                    // AO3 has no EPUB for it; Export builds one from the text.
                    isDownloaded = true
                    return
                }
            } catch let error as WorkPersistence.GoneFromAO3Error {
                saveError = error.localizedDescription
                return
            } catch {
                saveError = "Couldn't get the story's text from AO3, so nothing was saved: \(error.localizedDescription)"
                return
            }
        }
        isDownloaded = true
        do {
            try await WorkPersistence.downloadEPUBIfOnAO3(workId: work.ao3Id, client: client)
        } catch {
            saveError = "The text is saved for offline reading, but the EPUB download failed: \(error.localizedDescription)"
        }
    }
}
