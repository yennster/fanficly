import SwiftUI
import SwiftData

/// AO3-style filter panel that edits an `AO3SearchFilters`: ratings,
/// warnings, categories, status, word count, tags, etc. Browse fixes the
/// fandom, so the sheet keeps it; Search passes `editsFandom` and gets a
/// Fandom section to pick fandoms from AO3's list.
///
/// It edits a draft and writes it back only on Apply, so Cancel (or a swipe
/// down with nothing changed) leaves the caller's filters, and the chips and
/// results they drive, as they were (#156).
struct WorkFilterSheet: View {
    @Binding var filters: AO3SearchFilters
    /// Shows the Fandom picker, and lets Reset clear the fandom (Search).
    let editsFandom: Bool
    let onApply: () -> Void
    @State private var draft: AO3SearchFilters
    /// The caller's filters as the fields would write them back unchanged
    /// (an exact "5000" reads back as "5000-5000"), for `hasChanges`.
    private let original: AO3SearchFilters
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \SavedFilter.savedAt, order: .reverse) private var allSavedFilters: [SavedFilter]
    /// Without a filter deleted a moment ago, still behind its Undo toast (#169).
    private var savedFilters: [SavedFilter] {
        allSavedFilters.filter { !UndoCenter.shared.isPending(UndoCenter.Key.filter($0.name)) }
    }

    // Editable text mirrors for the comma-separated tag fields.
    @State private var relationshipsText: String = ""
    @State private var charactersText: String = ""
    @State private var freeformsText: String = ""
    @State private var excludeText: String = ""
    @State private var wordsFrom: String = ""
    @State private var wordsTo: String = ""
    @State private var showingSaveDialog = false
    @State private var saveName = ""
    /// Words typed in the Fandom field and not yet added: Apply adds them, as
    /// Return would, so a typed fandom isn't silently dropped.
    @State private var fandomTerm = ""

    init(filters: Binding<AO3SearchFilters>, editsFandom: Bool = false, onApply: @escaping () -> Void) {
        _filters = filters
        self.editsFandom = editsFandom
        let f = filters.wrappedValue
        _draft = State(initialValue: f)
        self.onApply = onApply
        // Seed the text mirrors here, not in onAppear, so the first frame's
        // `hasChanges` already sees them.
        _relationshipsText = State(initialValue: f.relationshipNames.joined(separator: ", "))
        _charactersText = State(initialValue: f.characterNames.joined(separator: ", "))
        _freeformsText = State(initialValue: f.freeformNames.joined(separator: ", "))
        _excludeText = State(initialValue: f.excludedFreeforms.joined(separator: ", "))
        let words = Self.wordFields(f.wordCount)
        _wordsFrom = State(initialValue: words.from)
        _wordsTo = State(initialValue: words.to)
        var normalized = f
        normalized.wordCount = Self.wordCount(from: words.from, to: words.to)
        original = normalized
    }

    /// The draft as Apply would write it: toggles plus the text fields.
    private var committedDraft: AO3SearchFilters {
        var f = draft
        f.relationshipNames = splitTags(relationshipsText)
        f.characterNames = splitTags(charactersText)
        f.freeformNames = splitTags(freeformsText)
        f.excludedFreeforms = splitTags(excludeText)
        f.wordCount = Self.wordCount(from: wordsFrom, to: wordsTo)
        if editsFandom { f.fandomNames = SearchSuggestions.addingFandom(fandomTerm, to: f.fandomNames) }
        return f
    }

    private var hasChanges: Bool { committedDraft != original }

    var body: some View {
        NavigationStack {
            Form {
                if editsFandom {
                    FandomPickerSection(fandoms: $draft.fandomNames, term: $fandomTerm)
                }
                savedFiltersSection
                sortSection
                ratingsSection
                warningsSection
                categoriesSection
                statusSection
                wordCountSection
                tagsSection
                languageSection
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            // Swiping down would silently drop the edits; Cancel is explicit.
            .interactiveDismissDisabled(hasChanges)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset", role: .destructive) { reset() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        commitText()
                        filters = draft
                        onApply()
                        dismiss()
                    }
                    .bold()
                }
            }
            .alert("Save filter", isPresented: $showingSaveDialog) {
                TextField("Name", text: $saveName)
                Button("Save") { saveCurrentFilter() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(saveDialogMessage)
            }
        }
        // A saved filter's Undo toast, over the sheet rather than behind it (#169).
        .undoToastHost()
    }

    private var savedFiltersSection: some View {
        Section("Saved filters") {
            ForEach(savedFilters) { saved in
                Button {
                    applySaved(saved)
                } label: {
                    Label(saved.name, systemImage: "line.3.horizontal.decrease.circle")
                        .foregroundStyle(.primary)
                }
                .swipeActions {
                    SavedFilterDeleteButton(saved: saved)
                }
                // A mouse can't swipe (#189).
                .contextMenu {
                    SavedFilterDeleteButton(saved: saved)
                }
            }
            Button {
                commitText()
                saveName = draft.suggestedName()
                showingSaveDialog = true
            } label: {
                Label("Save current filters…", systemImage: "plus.circle")
            }
        }
    }

    /// Names what the saved filter leaves out, so a fandom picked as a
    /// search tag isn't saved by surprise (#157).
    private var saveDialogMessage: String {
        let intro = "Saves these filters (rating, tags, status, etc.) so you can apply them to any fandom later."
        guard !draft.otherTagNames.isEmpty else { return intro + " The fandom itself isn't saved." }
        return intro + " The fandom and the tags picked in Search aren't saved: \(draft.otherTagNames.joined(separator: ", "))."
    }

    private func applySaved(_ saved: SavedFilter) {
        guard let loaded = AO3SearchFilters.from(savedJSON: saved.filtersJSON) else { return }
        draft = draft.applyingSaved(loaded)  // keeps the fandom and search tags
        seedText()
    }

    private func saveCurrentFilter() {
        let name = saveName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let json = draft.savedJSON()
        // Saving under a name deleted a moment ago keeps it (#169).
        UndoCenter.shared.cancel(UndoCenter.Key.filter(name))
        let descriptor = FetchDescriptor<SavedFilter>(predicate: #Predicate { $0.name == name })
        if let existing = (try? context.fetch(descriptor))?.first {
            existing.filtersJSON = json
            existing.savedAt = .now
        } else {
            context.insert(SavedFilter(name: name, filtersJSON: json))
        }
        try? context.save()
        iCloudSyncManager.shared.queueBackup(context: context)
    }

    // MARK: - Sections

    private var sortSection: some View {
        Section("Sort") {
            Picker("Sort by", selection: $draft.sortColumn) {
                ForEach(AO3SearchFilters.SortColumn.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
            Picker("Direction", selection: $draft.sortDirection) {
                ForEach(AO3SearchFilters.SortDirection.allCases, id: \.self) {
                    Text($0.displayName).tag($0)
                }
            }
        }
    }

    private var ratingsSection: some View {
        Section("Rating") {
            ForEach(AO3SearchFilters.Rating.allCases, id: \.self) { rating in
                toggleRow(rating.displayName, in: $draft.ratings, element: rating)
            }
        }
    }

    private var warningsSection: some View {
        Section("Archive warnings") {
            ForEach(AO3SearchFilters.ArchiveWarning.allCases, id: \.self) { warning in
                toggleRow(warning.displayName, in: $draft.warnings, element: warning)
            }
        }
    }

    private var categoriesSection: some View {
        Section("Category") {
            ForEach(AO3SearchFilters.Category.allCases, id: \.self) { category in
                toggleRow(category.displayName, in: $draft.categories, element: category)
            }
        }
    }

    private var statusSection: some View {
        Section("Status") {
            Picker("Completion", selection: $draft.complete) {
                Text("Any").tag(AO3SearchFilters.TriState.any)
                Text("Complete only").tag(AO3SearchFilters.TriState.yes)
                Text("Work in progress").tag(AO3SearchFilters.TriState.no)
            }
            Picker("Crossovers", selection: $draft.crossover) {
                Text("Include").tag(AO3SearchFilters.TriState.any)
                Text("Only crossovers").tag(AO3SearchFilters.TriState.yes)
                Text("Exclude crossovers").tag(AO3SearchFilters.TriState.no)
            }
            Toggle("Single chapter / oneshot", isOn: $draft.singleChapter)
        }
    }

    private var wordCountSection: some View {
        Section("Word count") {
            HStack {
                TextField("From", text: $wordsFrom)
                    .keyboardType(.numberPad)
                Text("–").foregroundStyle(.secondary)
                TextField("To", text: $wordsTo)
                    .keyboardType(.numberPad)
            }
        }
    }

    private var tagsSection: some View {
        Section {
            tagField("Relationships", text: $relationshipsText, example: "Hermione Granger/Draco Malfoy")
            tagField("Characters", text: $charactersText, example: "Hermione Granger")
            tagField("Additional tags", text: $freeformsText, example: "Slow Burn, Fluff")
            tagField("Exclude tags", text: $excludeText, example: "Angst, Major Character Death")
        } header: {
            Text("Tags")
        } footer: {
            Text("Separate multiple tags with commas. Use the AO3 canonical name for best results.")
        }
    }

    private var languageSection: some View {
        Section("Language") {
            Picker("Language", selection: $draft.languageId) {
                Text("Any").tag("")
                Text("English").tag("en")
                Text("Spanish").tag("es")
                Text("French").tag("fr")
                Text("German").tag("de")
                Text("Chinese").tag("zh")
                Text("Russian").tag("ru")
                Text("Portuguese").tag("pt")
                Text("Italian").tag("it")
                Text("Japanese").tag("ja")
                Text("Korean").tag("ko")
            }
        }
    }

    // MARK: - Helpers

    private func toggleRow<Element: Hashable & Sendable>(
        _ title: String,
        in set: Binding<Set<Element>>,
        element: Element
    ) -> some View {
        Toggle(title, isOn: Binding(
            get: { set.wrappedValue.contains(element) },
            set: { on in
                if on { set.wrappedValue.insert(element) } else { set.wrappedValue.remove(element) }
            }
        ))
    }

    private func tagField(_ label: String, text: Binding<String>, example: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            TextField(example, text: text, axis: .vertical)
                .textInputAutocapitalization(.words)
        }
    }

    private func seedText() {
        relationshipsText = draft.relationshipNames.joined(separator: ", ")
        charactersText = draft.characterNames.joined(separator: ", ")
        freeformsText = draft.freeformNames.joined(separator: ", ")
        excludeText = draft.excludedFreeforms.joined(separator: ", ")
        (wordsFrom, wordsTo) = Self.wordFields(draft.wordCount)
    }

    private func commitText() {
        draft = committedDraft
    }

    private func splitTags(_ s: String) -> [String] {
        s.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Parses a "from-to" / ">n" / "<n" / exact "n" word count into the two
    /// fields. Both start empty, so a count with only one bound (or none)
    /// never keeps the other field's old value.
    nonisolated static func wordFields(_ wc: String) -> (from: String, to: String) {
        if wc.contains("-") {
            let parts = wc.split(separator: "-")
            return (parts.first.map(String.init) ?? "", parts.count > 1 ? String(parts[1]) : "")
        } else if wc.hasPrefix(">") {
            return (String(wc.dropFirst()), "")
        } else if wc.hasPrefix("<") {
            return ("", String(wc.dropFirst()))
        } else if !wc.isEmpty, wc.allSatisfy({ $0.isASCII && $0.isNumber }) {
            return (wc, wc)  // an exact count
        }
        return ("", "")
    }

    /// Builds the count from the two fields (an exact count comes back as "n-n").
    nonisolated static func wordCount(from rawFrom: String, to rawTo: String) -> String {
        let from = rawFrom.trimmingCharacters(in: .whitespaces)
        let to = rawTo.trimmingCharacters(in: .whitespaces)
        switch (from.isEmpty, to.isEmpty) {
        case (false, false): return "\(from)-\(to)"
        case (false, true):  return ">\(from)"
        case (true, false):  return "<\(to)"
        case (true, true):   return ""
        }
    }

    private func reset() {
        var fresh = AO3SearchFilters()
        if !editsFandom { fresh.fandomNames = draft.fandomNames }
        fandomTerm = ""
        draft = fresh
        seedText()
    }
}

/// The Filters sheet's Fandom section (Search only): pick fandoms from AO3's
/// own list instead of having to know a fandom's exact name. Typing asks
/// AO3's fandom autocomplete (debounced, one throttled request, memoized);
/// an empty field offers the popular fandoms. Only a tapped row (or Return,
/// which keeps the typed words for `TagResolver` to canonicalize on search)
/// adds a fandom, and Apply adds words left in the field the same way:
/// nothing is guessed from the search box. Picked fandoms go in
/// `work_search[fandom_names]`, so a work must be in every one.
struct FandomPickerSection: View {
    @Environment(\.appAccent) private var accent
    @Binding var fandoms: [String]
    /// The field's text; the sheet adds it on Apply.
    @Binding var term: String
    @Environment(\.ao3Client) private var client
    @State private var matches: [String] = []
    @State private var isLooking = false
    @State private var lookupFailed = false
    /// Read once: the live Popular snapshot, else the curated seed.
    @State private var popular: [String] = {
        let live = PopularStore.cached()?.fandoms ?? []
        return live.isEmpty ? PopularTags.fandoms : live
    }()

    private var trimmedTerm: String { term.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Section {
            anyFandomRow
            ForEach(fandoms, id: \.self) { name in
                HStack {
                    Label {
                        Text(name).foregroundStyle(.primary)
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                    }
                    Spacer(minLength: 8)
                    Button {
                        fandoms.removeAll { $0 == name }
                        UIAccessibility.post(notification: .announcement, argument: "Removed fandom: \(name)")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .tint(.secondary)
                    .accessibilityLabel("Remove \(name)")
                }
                .accessibilityElement(children: .contain)
            }
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(fandoms.isEmpty ? "Search for a fandom" : "Add another fandom", text: $term)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit { pick(trimmedTerm, fromAO3: false) }
                    .accessibilityIdentifier("filters.fandom.field")
                if isLooking {
                    ProgressView().controlSize(.small)
                }
            }
            // Debounced AO3 lookups; restarts (cancelling the last) on every
            // edit. On the field's row, which is always there: a modifier on
            // the Section itself would reach every row.
            .task(id: trimmedTerm) { await lookUp() }
            ForEach(rows, id: \.self) { name in
                Button {
                    // Only AO3's own answers are known canonical; the curated
                    // names still go through TagResolver.
                    pick(name, fromAO3: matches.contains(name))
                } label: {
                    Label(name, systemImage: "plus.circle")
                        .foregroundStyle(.primary)
                }
                .accessibilityLabel("Add fandom: \(name)")
            }
        } header: {
            Text("Fandom")
        } footer: {
            Text(footer)
        }
    }

    /// No fandom is a choice too: ticked while nothing is picked or typed
    /// (Apply adds typed words), and a one-tap way back to every fandom
    /// otherwise.
    @ViewBuilder private var anyFandomRow: some View {
        if fandoms.isEmpty && trimmedTerm.isEmpty {
            Label {
                Text("Any fandom").foregroundStyle(.primary)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Any fandom")
            .accessibilityAddTraits(.isSelected)
            .accessibilityIdentifier("filters.fandom.any")
        } else {
            Button {
                fandoms = []
                term = ""
                matches = []
                UIAccessibility.post(notification: .announcement, argument: "Searching any fandom")
            } label: {
                Label("Any fandom", systemImage: "circle")
                    .foregroundStyle(.primary)
            }
            .accessibilityLabel("Any fandom")
            .accessibilityHint("Removes the picked fandoms")
            .accessibilityIdentifier("filters.fandom.any")
        }
    }

    /// Matches while typing; popular fandoms when the field is empty.
    private var rows: [String] {
        if trimmedTerm.isEmpty {
            return SearchSuggestions.popularFandomPicks(popular,
                                                        excluding: fandoms,
                                                        limit: fandoms.isEmpty ? 6 : 0)
        }
        return SearchSuggestions.fandomPicks(for: trimmedTerm, from: matches, excluding: fandoms)
    }

    private var footer: String {
        if fandoms.isEmpty && trimmedTerm.isEmpty {
            return "Searching every fandom. Pick one below or type to search AO3's list of fandoms."
        }
        if !trimmedTerm.isEmpty && rows.isEmpty {
            if lookupFailed { return "Couldn't reach AO3's fandom list. Press Return to use what you typed." }
            if isLooking { return "Looking up fandoms on AO3…" }
            return trimmedTerm.count < 2
                ? "Keep typing to search AO3's list of fandoms."
                : "No AO3 fandom matches. Press Return to use what you typed."
        }
        return "Works must be tagged with every fandom you pick. Choose Any fandom to search them all."
    }

    /// `fromAO3`: a row from AO3's own autocomplete answer, so
    /// already canonical; typed words still go through `TagResolver`.
    private func pick(_ name: String, fromAO3: Bool) {
        let updated = SearchSuggestions.addingFandom(name, to: fandoms)
        guard updated != fandoms else { return }
        if fromAO3 { Task { await TagResolver.noteCanonical(name, field: .fandom) } }
        fandoms = updated
        term = ""
        matches = []
        UIAccessibility.post(notification: .announcement, argument: "Added fandom: \(name)")
    }

    private func lookUp() async {
        matches = []
        isLooking = false
        lookupFailed = false
        let phrase = trimmedTerm
        guard phrase.count >= 2 else { return }
        isLooking = true
        defer { if !Task.isCancelled { isLooking = false } }
        // Wait for a pause in typing: every lookup is a throttled AO3 request.
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        let key = "fandom:" + phrase
        if let cached = await TagSuggestionCache.shared.value(for: key) {
            guard !Task.isCancelled else { return }
            matches = cached
            return
        }
        let fetched: [String]
        do {
            fetched = try await client.autocomplete(field: .fandom, term: phrase)
        } catch {
            if !Task.isCancelled { lookupFailed = true }
            return
        }
        await TagSuggestionCache.shared.set(fetched, for: key)
        guard !Task.isCancelled else { return }
        matches = fetched
    }
}
