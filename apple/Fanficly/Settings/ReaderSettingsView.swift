import AVFoundation
import Combine
import SwiftUI
import SwiftData

struct ReaderSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.undoToastHost) private var undoHost
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(ReaderProfile.deviceKey("reader.theme")) private var themeRaw: String = ReaderTheme.system.rawValue
    @AppStorage(ReaderProfile.deviceKey("reader.fontFamily")) private var fontFamilyRaw: String = ReaderFontFamily.newYork.rawValue
    @AppStorage(ReaderProfile.deviceKey("reader.widthPercent")) private var widthPercent: Double = 70.0
    @AppStorage(ReaderProfile.deviceKey("reader.mode")) private var modeRaw: String = ReadingMode.continuous.rawValue
    @AppStorage(ReaderProfile.deviceKey("reader.fontSizePt")) private var fontSizePt: Double = ReaderMetrics.systemFontSize
    @AppStorage(ReaderProfile.deviceKey("reader.lineSpacingPt")) private var lineSpacingPt: Double = ReaderMetrics.defaultLineSpacing
    @AppStorage(ReaderProfile.deviceKey("reader.paragraphSpacingPt")) private var paragraphSpacingPt: Double = ReaderMetrics.defaultParagraphSpacing
    @AppStorage(ReaderProfile.deviceKey("reader.pageTurnHaptics")) private var pageTurnHaptics: Bool = false
    @AppStorage(ReaderProfile.deviceKey("reader.pageTurnAnimations")) private var pageTurnAnimations: Bool = true
    @AppStorage(ReaderProfile.deviceKey("reader.twoPageSpread")) private var twoPageSpread: Bool = true
    @AppStorage(ReaderProfile.deviceKey("reader.spreadWidthPercent")) private var spreadWidthPercent: Double = ReaderSpread.defaultWidthPercent
    @AppStorage(ReaderProfile.deviceKey("reader.pageMarginPt")) private var pageMarginPt: Double = ReaderMetrics.defaultPageMargin
    @AppStorage(ReaderProfile.deviceKey("reader.fullScreenPageNumber")) private var fullScreenPageNumber: Bool = false
    @AppStorage(ReaderProfile.deviceKey("reader.kerningPt")) private var kerningPt: Double = ReaderMetrics.defaultKerning
    @AppStorage(ReaderProfile.deviceKey("reader.boldText")) private var boldText: Bool = false
    @Environment(\.legibilityWeight) private var legibilityWeight
    @AppStorage("reader.keepScreenAwake") private var keepScreenAwake: Bool = true
    @AppStorage(VolumeButtonTurn.settingKey) private var volumeButtonsTurnPages: Bool = false
    // Global (not per-device / not part of reader profiles): a content &
    // privacy choice, not typography. Matches ReaderView's key.
    @AppStorage("reader.showImages") private var showImages: Bool = false
    @AppStorage(SpeechController.rateKey) private var ttsRate: Double = Double(SpeechController.defaultRate)
    @AppStorage(SpeechController.voiceKey) private var ttsVoiceId: String = ""
    @Environment(\.colorScheme) private var systemColorScheme

    // Profile Management
    @AppStorage("app.zoomScale") private var zoomScale: Double = 1.0
    @AppStorage(ReaderProfile.deviceActiveProfileKey) private var activeProfileName: String = "Default"
    @AppStorage("reader.profiles") private var profilesJSON: String = ""
    @State private var showingNewProfileAlert = false
    @State private var newProfileName = ""
    @State private var showingErrorAlert = false
    @State private var errorMessage = ""
    @State private var renamingProfile: String?
    @State private var renameText = ""
    /// Made on the first Play Sample, not every time the view is built.
    @State private var sample: SpeechSample?
    /// Loaded off the main thread (see `VoiceCatalog`), not on every redraw.
    @State private var voiceGroups: [VoiceGroup] = VoiceCatalog.cached ?? []

    init() {
        ReaderProfile.migrateLegacySettingsIfNeeded()
    }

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

    private var showingRenameAlert: Binding<Bool> {
        Binding(get: { renamingProfile != nil }, set: { if !$0 { renamingProfile = nil } })
    }

    /// A stored voice that isn't installed here (removed, or synced from the
    /// Windows app) shows as Automatic, which is what Listen falls back to.
    /// So does any voice until the list has loaded.
    private func voiceSelection(_ groups: [VoiceGroup]) -> Binding<String> {
        let installed = Set(groups.flatMap { $0.voices.map(\.id) })
        return Binding(
            get: { installed.contains(ttsVoiceId) ? ttsVoiceId : "" },
            set: { ttsVoiceId = $0 })
    }

    /// Only an iPhone has the Taptic Engine page-turn haptics play on: an
    /// iPad has none and Catalyst ignores them, so the toggle shows only
    /// there. The setting itself stays in profiles and backups either way.
    @MainActor private static var hasPageTurnHaptics: Bool {
        UIDevice.current.userInterfaceIdiom == .phone
    }

    /// The footer's line about page-turn options.
    private var pageTurnFooter: String {
        Self.hasPageTurnHaptics
            ? "Page-turn options configure haptic feedback and animations."
            : "Page-turn animation adds a curl or slide to page flips."
    }

    /// The footer's line about volume buttons; there are none on the Mac.
    private var volumeFooter: String {
        #if targetEnvironment(macCatalyst)
        ""
        #else
        " “Volume buttons turn pages” is for page turners and rings in their volume or camera mode (they work on both screens of an iPhone Duo); volume up turns forward, volume down back, and the volume stays put. It pauses while Listen is on."
        #endif
    }

    /// Page-by-page's own settings in the Reading mode section. Kept out of
    /// `body`, which otherwise grows past what the type checker finishes in
    /// time on the store-art runner (it failed there after #432 added a row).
    @ViewBuilder
    private var pageByPageControls: some View {
        if modeRaw == ReadingMode.pageByPage.rawValue {
            Picker(selection: $twoPageSpread) {
                Text("One page").tag(false)
                Text("Two pages").tag(true)
            } label: {
                Label("Pages on screen", systemImage: "book.pages")
            }
            .pickerStyle(.segmented)
            .help("On wide screens, show two pages side by side like an open book.")
            if twoPageSpread {
                metricSlider("Two-page margins", value: $spreadWidthPercent,
                             range: ReaderSpread.widthPercentRange,
                             step: 2.0, unit: "%", icon: "arrow.left.and.right.square")
            }
            metricSlider("Top & bottom margins", value: $pageMarginPt,
                         range: ReaderMetrics.pageMarginRange,
                         step: 2.0, unit: "pt", icon: "arrow.up.and.down.square")
            Toggle(isOn: $fullScreenPageNumber) {
                Label("Page number in full screen", systemImage: "number")
            }
            .help("Show the page number at the bottom while the controls are hidden. Off, the text runs to the bottom of the screen.")
        }
    }

    @ViewBuilder
    private var contrastSection: some View {
        if contrast == .increased {
            Section {
                Label {
                    Text("High Contrast is active in system settings. We recommend using 'Match System' or 'Dracula Navy' theme to ensure readable text contrast.")
                } icon: {
                    Image(systemName: "circle.lefthalf.striped.horizontal")
                        .foregroundColor(.orange)
                }
            }
        }
    }

    @ViewBuilder
    private var profileSection: some View {
        Section("Reader Profile") {
            // Only a pick here applies a profile's settings: the active
            // name also changes when a profile is renamed (here or in a
            // reader), which keeps the settings on screen (#193).
            Picker("Active Profile", selection: Binding(
                get: { activeProfileName },
                set: { newName in
                    if let profile = profiles.first(where: { $0.name == newName }) {
                        selectProfile(profile)
                    }
                })) {
                ForEach(profiles) { profile in
                    Text(profile.name).tag(profile.name)
                }
            }
            .help("Select a reader settings profile to apply or edit.")
            
            Button("Save Current Settings as New Profile...") {
                newProfileName = ""
                showingNewProfileAlert = true
            }
            .help("Save these settings as a reusable configuration profile.")
            
            // Not for a name renamed or deleted on another device, which
            // saving would bring back beside the new one.
            if activeProfileName != "Default", profiles.contains(where: { $0.name == activeProfileName }) {
                Button("Save Current Settings to \"\(activeProfileName)\"") {
                    saveCurrentToActiveProfile()
                }
                .help("Overwrite the selected profile with your current settings.")

                Button("Rename Profile \"\(activeProfileName)\"...") {
                    renameText = activeProfileName
                    renamingProfile = activeProfileName
                }
                .help("Give the selected profile a new name.")

                Button("Delete Profile \"\(activeProfileName)\"", role: .destructive) {
                    deleteProfile(activeProfileName)
                }
                .help("Delete the selected profile.")
            }
        }
    }

    @ViewBuilder
    private var previewSection: some View {
        let theme = ReaderTheme(rawValue: themeRaw) ?? .system
        let family = ReaderFontFamily(rawValue: fontFamilyRaw) ?? .newYork
        let scheme = theme.preferredColorScheme ?? systemColorScheme
        Section("Preview") {
            VStack(alignment: .leading, spacing: paragraphSpacingPt / zoomScale) {
                Text("A Coffee Shop Tale")
                    .font(family.font(size: CGFloat(fontSizePt + 6) / CGFloat(zoomScale), weight: .bold))
                    .tracking(kerningPt / zoomScale)
                Text("Bella poured the latte. It was hot.")
                    .font(family.font(size: CGFloat(fontSizePt) / CGFloat(zoomScale)))
                    .lineSpacing(lineSpacingPt / zoomScale)
                    .tracking(kerningPt / zoomScale)
                    .bold(ReaderMetrics.drawsBold(boldText, legibilityWeight: legibilityWeight))
                Text("Edward looked up from the corner table and met her eyes. The cafe felt suddenly quieter.")
                    .font(family.font(size: CGFloat(fontSizePt) / CGFloat(zoomScale)))
                    .lineSpacing(lineSpacingPt / zoomScale)
                    .tracking(kerningPt / zoomScale)
                    .bold(ReaderMetrics.drawsBold(boldText, legibilityWeight: legibilityWeight))
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.background(for: scheme))
            .foregroundStyle(theme.foreground(for: scheme))
            .cornerRadius(8)
            .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            .help("Visual preview of current font size, spacing, font, and theme.")
        }
    }

    @ViewBuilder
    private var textSizeSection: some View {
        Section {
            metricSlider("Text size", value: $fontSizePt, range: ReaderMetrics.fontSizeRange,
                         step: 1, unit: "pt", icon: "textformat.size")
            metricSlider("Line spacing", value: $lineSpacingPt, range: ReaderMetrics.lineSpacingRange,
                         step: 1, unit: "pt", icon: "arrow.up.and.down.text.horizontal")
            metricSlider("Paragraph spacing", value: $paragraphSpacingPt, range: ReaderMetrics.paragraphSpacingRange,
                         step: 2, unit: "pt", icon: "text.justify.left")
            metricSlider("Character spacing", value: $kerningPt, range: ReaderMetrics.kerningRange,
                         step: 0.1, unit: "pt", icon: "character.textbox")
        } header: {
            Text("Text size & spacing")
        } footer: {
            Text("Drag the sliders, or tap − / + to fine-tune.")
        }
    }

    @ViewBuilder
    private var readingModeSection: some View {
        Section {
            Picker("Reading mode", selection: $modeRaw) {
                ForEach(ReadingMode.allCases) { m in
                    Label(m.displayName, systemImage: m.symbol).tag(m.rawValue)
                }
            }
            .pickerStyle(.inline).labelsHidden()
            .accessibilityLabel("Reading mode")
            .help("Choose how stories are paginated and scrolled.")

            pageByPageControls

            if Self.hasPageTurnHaptics {
                Toggle(isOn: $pageTurnHaptics) {
                    Label("Page-turn haptics", systemImage: "hand.tap")
                }
                .help("Enable small vibrations on page flips.")
            }

            Toggle(isOn: $pageTurnAnimations) {
                Label("Page-turn animation", systemImage: "square.2.layers.3d")
            }
            .help("Enable visual curl or slide animation on page flips.")

            Toggle(isOn: $keepScreenAwake) {
                Label("Keep screen awake while reading", systemImage: "sun.max")
            }
            .help("Stop the display from dimming or locking while a story is open, like a video player.")

            #if !targetEnvironment(macCatalyst)
            Toggle(isOn: $volumeButtonsTurnPages) {
                Label("Volume buttons turn pages", systemImage: "speaker.wave.2")
            }
            .help("Volume up turns forward and volume down turns back while a story is open; the volume stays where it was.")
            #endif
        } header: {
            Text("Reading mode")
        } footer: {
            Text("Continuous scrolls the whole work in one column. Swipe by chapter shows one chapter per page — scroll vertically inside it. Page-by-page formats the work into horizontal pages you swipe or tap to turn; with “Pages on screen” set to two, a wide screen — iPhone Duo unfolded, iPad in landscape, the Mac — shows two pages side by side like an open book, with its own text width (“Two-page margins”). With “Page number in full screen” off, hiding the controls leaves only the text, top to bottom. \(pageTurnFooter) “Keep screen awake” holds the display on while you read and releases it as soon as you leave the reader, and while Listen is playing, so the screen can lock as usual.\(volumeFooter)")
        }
    }

    @ViewBuilder
    private var imagesSection: some View {
        Section {
            Toggle(isOn: $showImages) {
                Label("Show images in stories", systemImage: "photo")
            }
            .help("Render images that authors embed in chapters. With the mature filter on, Mature and Explicit works stay text-only.")
        } header: {
            Text("Story images")
        } footer: {
            Text("Off by default: chapters render as text only. When on, images embedded in a story are fetched from the author's original image host as you read — like opening that site in a browser, it can see your IP address. Images aren't saved with downloaded works, so offline reading stays text-only, though iOS may keep a temporary cache of recently viewed images on this device. While “Filter mature & explicit works” is on, Mature and Explicit works stay text-only.")
        }
    }

    @ViewBuilder
    private var listenSection: some View {
        Section {
            Picker(selection: voiceSelection(voiceGroups)) {
                Text("Automatic").tag("")
                ForEach(voiceGroups) { group in
                    Section(group.name) {
                        ForEach(group.voices) { voice in
                            Text("\(voice.name) (\(voice.language))").tag(voice.id)
                        }
                    }
                }
            } label: {
                Label("Voice", systemImage: "person.wave.2")
            }
            .help("Select a voice for reading aloud.")

            VStack(alignment: .leading, spacing: 6) {
                let header = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                    : AnyLayout(HStackLayout())
                header {
                    Label("Speaking rate", systemImage: "speedometer").font(.subheadline)
                    if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                    Text(String(format: "%.1f×", ttsRate / Double(SpeechController.defaultRate)))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(value: $ttsRate,
                       in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate))
                .accessibilityLabel("Speaking rate")
                .accessibilityValue(String(format: "%.1f times standard speed", ttsRate / Double(SpeechController.defaultRate)))
                .accessibilityHint("Adjusts the voice reading speed.")
            }
            .padding(.vertical, 2)
            .help("Drag to adjust the speech speed.")

            let samplePlaying = sample?.isPlaying ?? false
            Button {
                if samplePlaying {
                    sample?.stop()
                } else {
                    let player = sample ?? SpeechSample()
                    sample = player
                    player.play(voiceId: ttsVoiceId, rate: ttsRate)
                }
            } label: {
                Label(samplePlaying ? "Stop" : "Play Sample",
                      systemImage: samplePlaying ? "stop.fill" : "play.fill")
            }
            .accessibilityIdentifier("settings.reader.playSample")
            .help("Hear the selected voice at this speed.")
        } footer: {
            Text("Play Sample reads a few lines in the chosen voice at this speed. Choose Listen to chapter in the reader’s Aa menu to have a chapter read aloud. The moon in the Listen bar sets a sleep timer that pauses after 15, 30 or 60 minutes, or at the end of the chapter. On Automatic, each work is read by a voice for its language, or by your system voice when the work is in your language or no voice for its language is installed. To use highly realistic neural voices (including Siri voices or your own cloned Personal Voice), download them in iOS Settings → Accessibility → Spoken Content → Voices (or set up Personal Voice under Settings → Accessibility → Personal Voice). System voices run entirely on-device and are completely free.")
        }
    }

    @ViewBuilder
    private var themeSection: some View {
        Section("Theme") {
            Picker("Theme", selection: $themeRaw) {
                ForEach(ReaderTheme.allCases) { Text($0.displayName).tag($0.rawValue) }
            }
            .pickerStyle(.inline).labelsHidden()
            .accessibilityLabel("Theme")
            .help("Choose the color scheme for the reader.")
        }
    }

    @ViewBuilder
    private var fontSection: some View {
        Section("Font") {
            Picker("Font", selection: $fontFamilyRaw) {
                ForEach(ReaderFontFamily.allCases) { Text($0.displayName).tag($0.rawValue) }
            }
            .pickerStyle(.inline).labelsHidden()
            .accessibilityLabel("Font")
            .help("Choose the typography for the reader.")
            
            // On, and locked on, while the system's Bold Text is on (#174).
            Toggle(isOn: legibilityWeight == .bold ? .constant(true) : $boldText) {
                Label("Bold text", systemImage: "bold")
            }
            .disabled(legibilityWeight == .bold)
            .help(legibilityWeight == .bold
                  ? Text("On while Bold Text is on in your device's accessibility settings.")
                  : Text("Make all reader text bold for easier reading."))
        }
    }

    @ViewBuilder
    private var marginsSection: some View {
        Section {
            metricSlider("Margins", value: $widthPercent, range: 30.0...100.0,
                         step: 5.0, unit: "%", icon: "arrow.left.and.right.square")
        } header: {
            Text("Margins")
        } footer: {
            Text("Adjust the width of the text column as a percentage of the window.")
        }
    }

    /// Every reader setting the iCloud backup holds: a change to any of
    /// them queues one backup.
    private var backedUpSettings: [AnyHashable] {
        // Wrapped one by one: a bare mixed literal is slow to type-check.
        let settings: [AnyHashable] = [
            AnyHashable(themeRaw),
            AnyHashable(fontFamilyRaw),
            AnyHashable(widthPercent),
            AnyHashable(modeRaw),
            AnyHashable(fontSizePt),
            AnyHashable(lineSpacingPt),
            AnyHashable(paragraphSpacingPt),
            AnyHashable(pageTurnHaptics),
            AnyHashable(pageTurnAnimations),
            AnyHashable(kerningPt),
            AnyHashable(boldText),
            AnyHashable(ttsRate),
            AnyHashable(ttsVoiceId),
        ]
        return settings
    }

    // body is split in two so the type checker sees two short chains: it
    // timed out on the whole Form with its modifiers in the store art build.
    private var form: some View {
        Form {
            contrastSection
            profileSection
            previewSection
            textSizeSection
            readingModeSection
            imagesSection
            listenSection
            themeSection
            fontSection
            marginsSection
        }
        .navigationTitle("Reader")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: backedUpSettings) { _, _ in queueBackup() }
    }

    var body: some View {
        form
        .alert("New Profile", isPresented: $showingNewProfileAlert) {
            TextField("Profile Name", text: $newProfileName)
            Button("Cancel", role: .cancel) { }
            Button("Save") {
                saveNewProfile(name: newProfileName)
            }
        } message: {
            Text("Enter a name for this reader settings configuration profile.")
        }
        .alert("Rename Profile", isPresented: showingRenameAlert, presenting: renamingProfile) { current in
            TextField("Profile Name", text: $renameText)
            Button("Cancel", role: .cancel) { }
            Button("Rename") { renameProfile(current, to: renameText) }
        } message: { current in
            Text("Enter a new name for \"\(current)\".")
        }
        .alert(errorMessage, isPresented: $showingErrorAlert) {
            Button("OK", role: .cancel) { }
        }
        .onDisappear { sample?.stop() }
        // The last list shows at once; a fresh read replaces it, so a voice
        // downloaded in iOS Settings (the footer says how) shows up.
        .task { voiceGroups = await VoiceCatalog.load() }
        .onReceive(NotificationCenter.default
            .publisher(for: AVSpeechSynthesizer.availableVoicesDidChangeNotification)
            .receive(on: RunLoop.main)) { _ in
            Task { voiceGroups = await VoiceCatalog.load() }
        }
    }

    private func queueBackup() {
        iCloudSyncManager.shared.queueBackup(context: context)
    }

    private func saveProfiles(_ list: [ReaderProfile]) {
        // Diffing against the stored JSON stamps edits and tombstones removed
        // names, so deletions survive the cloud merge in publishLocalProfiles.
        let json = ReaderProfile.saveProfiles(list, previousJSON: profilesJSON)
        profilesJSON = json
        ReaderProfileSyncStore.publishLocalProfiles(json)
    }

    @ViewBuilder
    private func metricSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>,
                              step: Double, unit: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // The value goes under the title at accessibility text sizes.
            let header = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout())
            header {
                Label(title, systemImage: icon).font(.subheadline)
                if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                let formattedValue = step < 1.0 ? String(format: "%.1f", value.wrappedValue) : "\(Int(value.wrappedValue.rounded()))"
                Text("\(formattedValue) \(unit)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            // Fractional steps (e.g. 0.1) would read "by 0 pt" through Int().
            let stepText = step < 1.0 ? String(format: "%.1f", step) : "\(Int(step))"
            HStack(spacing: 12) {
                Button {
                    value.wrappedValue = max(range.lowerBound, value.wrappedValue - step)
                } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Decrease \(title)")
                .accessibilityHint("Decreases \(title.lowercased()) by \(stepText) \(unit)")

                Slider(value: value, in: range, step: step)
                    .accessibilityLabel(title)
                    .accessibilityValue("\(step < 1.0 ? String(format: "%.1f", value.wrappedValue) : "\(Int(value.wrappedValue.rounded()))") \(unit)")
                    .accessibilityHint("Adjusts the \(title.lowercased()) of the reader text.")

                Button {
                    value.wrappedValue = min(range.upperBound, value.wrappedValue + step)
                } label: { Image(systemName: "plus.circle") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Increase \(title)")
                .accessibilityHint("Increases \(title.lowercased()) by \(stepText) \(unit)")
            }
        }
        .padding(.vertical, 2)
        .help("Adjust the \(title.lowercased())")
    }
}

/// One row of the Voice picker: plain values, so the list can be built off
/// the main thread.
struct VoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let language: String
}

/// The Voice picker's languages, each with its voices.
struct VoiceGroup: Identifiable, Hashable, Sendable {
    let tag: String
    let name: String
    let voices: [VoiceOption]
    var id: String { tag }
}

/// The installed voices, read off the main thread each time Reader settings
/// opens (and when iOS says the set changed), keeping the last list to show
/// meanwhile. `speechVoices()` can block for seconds, far longer on a cold
/// simulator, and Reader settings used to call it on every redraw, so opening
/// Theme & typography at the largest text sizes stalled the main thread long
/// enough to hang UI tests.
enum VoiceCatalog {
    @MainActor static private(set) var cached: [VoiceGroup]?
    /// Counts reads, so one that finishes after a newer one started is dropped.
    @MainActor private static var generation = 0

    @MainActor static func load() async -> [VoiceGroup] {
        generation += 1
        let mine = generation
        let list = await Task.detached(priority: .userInitiated) {
            groups(from: AVSpeechSynthesisVoice.speechVoices().map {
                VoiceOption(id: $0.identifier, name: $0.name, language: $0.language)
            }, systemLanguage: AVSpeechSynthesisVoice.currentLanguageCode(),
               languageName: { Locale.current.localizedString(forIdentifier: $0) })
        }.value
        guard mine == generation else { return cached ?? list }
        cached = list
        return list
    }

    /// Every voice grouped by language (#184): the system voice's language
    /// first, then the rest by name, each group sorted by voice name.
    static func groups(from all: [VoiceOption], systemLanguage: String,
                       languageName: (String) -> String?) -> [VoiceGroup] {
        Dictionary(grouping: all, by: \.language)
            .map { tag, voices in
                VoiceGroup(tag: tag,
                           name: languageName(tag) ?? tag,
                           voices: voices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
            }
            .sorted { SpeechLanguage.listsBefore(($0.tag, $0.name), ($1.tag, $1.name), systemLanguage: systemLanguage) }
    }
}

#Preview {
    NavigationStack { ReaderSettingsView() }
}
