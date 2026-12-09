import SwiftUI

/// Posted (as the notification's `object`) after a bookmark saves, so the
/// Bookmarks tab can show the new note without refetching.
struct AO3BookmarkSaved: Sendable {
    let workId: Int
    let notes: String
    let isPrivate: Bool
}

extension Notification.Name {
    static let ao3BookmarkSaved = Notification.Name("Fanficly.ao3BookmarkSaved")
}

/// Creates or edits the signed-in user's AO3 bookmark for a work: notes,
/// their own tags, rec and private. Loads AO3's own form from the work page
/// (prefilled when the work is already bookmarked) and posts it back, so the
/// field names and CSRF token come from AO3 rather than being hardcoded.
struct AO3BookmarkSheet: View {
    let workId: Int
    let workTitle: String
    @Environment(\.ao3Client) private var client
    @Environment(AuthState.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var form: AO3BookmarkForm?
    @State private var isLoading = false
    @State private var loadError: String?
    /// The load failed because the AO3 session expired (#131).
    @State private var loadSessionExpired = false
    @State private var isSaving = false
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            Group {
                if auth.username == nil {
                    ContentUnavailableView {
                        Label("Log in to bookmark", systemImage: "person.crop.circle.badge.questionmark")
                    } description: {
                        Text("Log in to AO3 to bookmark this work on AO3.")
                    } actions: {
                        NavigationLink { LoginView() } label: {
                            Text("Log In to AO3").font(.callout)
                        }
                    }
                } else if let binding = Binding($form) {
                    editor(binding)
                } else if let loadError, loadSessionExpired, !auth.hasSession {
                    SessionExpiredView(message: loadError)
                } else if let loadError {
                    ContentUnavailableView {
                        Label("Couldn't load your bookmark", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("Retry") { Task { await load() } }
                    }
                } else {
                    VStack { Spacer(); ProgressView("Loading…"); Spacer() }
                }
            }
            .navigationTitle(form?.isExisting == true ? "Edit Bookmark" : "Bookmark on AO3")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                if form != nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            Task { await save() }
                        } label: {
                            if isSaving { ProgressView() } else { Text("Save") }
                        }
                        .disabled(isSaving)
                        .accessibilityLabel("Save bookmark")
                        .accessibilityInputLabels(["Save bookmark", "Save"])
                    }
                }
            }
            // Again after logging in from the prompt above.
            .task(id: auth.username) { await load() }
        }
    }

    private func editor(_ form: Binding<AO3BookmarkForm>) -> some View {
        Form {
            Section {
                Text(workTitle).font(.headline)
            }
            Section {
                TextEditor(text: form.notes)
                    .frame(minHeight: 120)
                    .accessibilityLabel("Notes")
            } header: {
                Text("Notes")
            } footer: {
                Text("The creator's summary is added automatically.")
            }
            Section {
                TextField("Your tags", text: form.tags, axis: .vertical)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Your tags")
            } footer: {
                Text("Comma separated. The creator's tags are added automatically.")
            }
            Section {
                Toggle("Rec", isOn: form.isRec)
                Toggle("Private bookmark", isOn: form.isPrivate)
            } footer: {
                Text("A rec is a bookmark you recommend. A private bookmark is only visible to you.")
            }
            if let saveError {
                Section {
                    Text(saveError).foregroundStyle(.red)
                }
            }
        }
        .disabled(isSaving)
    }

    private func load() async {
        guard auth.username != nil, form == nil, !isLoading else { return }
        isLoading = true
        loadError = nil
        defer { isLoading = false }
        do {
            form = try await client.fetchBookmarkForm(workId: workId)
        } catch {
            loadSessionExpired = auth.noteFailure(error)
            loadError = Self.message(for: error)
        }
    }

    private func save() async {
        guard let form, !isSaving else { return }
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            try await client.saveBookmark(form)
            NotificationCenter.default.post(
                name: .ao3BookmarkSaved,
                object: AO3BookmarkSaved(workId: workId,
                                         notes: SearchResultsParser.bookmarkNotes(typed: form.notes),
                                         isPrivate: form.isPrivate))
            UIAccessibility.post(notification: .announcement,
                                 argument: form.isExisting ? "Bookmark updated" : "Bookmarked on AO3")
            dismiss()
        } catch {
            auth.noteFailure(error)
            saveError = "Couldn't save: \(Self.message(for: error))"
            // Not when AO3 asked us to slow down or the session is gone.
            if case AO3Error.rateLimited = error { return }
            if case AO3Error.unauthorized = error { return }
            await refreshForm(keeping: form)
        }
    }

    /// After a failed save, reload AO3's form but keep the user's edits, so a
    /// second Save posts with a fresh token and, if the first one did land
    /// (a lost response), updates that bookmark instead of creating another.
    private func refreshForm(keeping edited: AO3BookmarkForm) async {
        guard var fresh = try? await client.fetchBookmarkForm(workId: workId) else { return }
        fresh.notes = edited.notes
        fresh.tags = edited.tags
        fresh.isPrivate = edited.isPrivate
        fresh.isRec = edited.isRec
        form = fresh
    }

    private static func message(for error: Error) -> String {
        switch error {
        case AO3Error.unauthorized: return "Your AO3 session has expired. Log in again in Settings."
        case AO3Error.parseFailed(let reason): return reason
        default: return error.localizedDescription
        }
    }
}
