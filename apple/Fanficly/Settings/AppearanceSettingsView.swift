import SwiftUI

/// Settings → App Color & Icon (#271): the app's color theme, a preview of it,
/// and the app icon. Picking a color offers the matching icon; the two can
/// also be set apart (a red app with the classic purple icon, say).
struct AppearanceSettingsView: View {
    @AppStorage(ColorTheme.storageKey) private var themeRaw: String = ColorTheme.defaultTheme.rawValue
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var iconTheme: ColorTheme = .defaultTheme
    /// The icon offered after picking a color whose icon isn't showing.
    @State private var offeredIcon: ColorTheme?
    @State private var isChangingIcon = false
    @State private var iconError: String?

    private var theme: ColorTheme { ColorTheme.stored(themeRaw) }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 120 : 76), spacing: 12)]
    }

    var body: some View {
        List {
            Section {
                LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
                    ForEach(ColorTheme.allCases) { option in
                        colorSwatch(option)
                    }
                }
                .padding(.vertical, 8)
            } header: {
                Text("Color")
            } footer: {
                Text("Colors buttons, links, switches and badges everywhere in the app. The reader's page themes stay as they are.")
            }

            Section("Preview") {
                preview
            }

            if AppIconChanger.canChangeIcon {
                Section {
                    LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
                        ForEach(ColorTheme.allCases) { option in
                            iconChoice(option)
                        }
                    }
                    .padding(.vertical, 8)
                    .disabled(isChangingIcon)
                } header: {
                    Text("App Icon")
                } footer: {
                    #if targetEnvironment(macCatalyst)
                    Text("The Dock shows this icon while Fanficly is open. Finder and Launchpad keep the purple icon, because macOS doesn't let an app change them.")
                    #else
                    Text("iOS confirms a new icon with its own message.")
                    #endif
                }
            }
        }
        .navigationTitle("App Color & Icon")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { iconTheme = AppIconChanger.currentIconTheme }
        .alert(
            "Change the App Icon Too?",
            isPresented: Binding(get: { offeredIcon != nil }, set: { if !$0 { offeredIcon = nil } }),
            presenting: offeredIcon
        ) { option in
            Button("Use \(String(localized: option.title)) Icon") {
                Task {
                    // iOS can refuse an icon change, or skip its own notice,
                    // while this alert is still animating away.
                    try? await Task.sleep(for: .milliseconds(600))
                    await setIcon(option)
                }
            }
            Button("Keep Current Icon", role: .cancel) {}
        } message: { option in
            Text("The \(String(localized: option.title)) icon matches your new color.")
        }
        .alert(
            "Couldn't Change the Icon",
            isPresented: Binding(get: { iconError != nil }, set: { if !$0 { iconError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(iconError ?? "")
        }
    }

    // MARK: Color

    private func colorSwatch(_ option: ColorTheme) -> some View {
        let selected = option == theme
        return Button {
            pickColor(option)
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(option.color)
                    .frame(width: 44, height: 44)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(option.onAccentColor)
                        }
                    }
                    .padding(3)
                    .overlay {
                        Circle().strokeBorder(selected ? option.color : .clear, lineWidth: 2)
                    }
                Text(option.title)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(option.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func pickColor(_ option: ColorTheme) {
        guard option != theme else { return }
        themeRaw = option.rawValue
        if AppIconChanger.canChangeIcon && option != iconTheme {
            offeredIcon = option
        }
    }

    /// The theme on a few of the app's own controls.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Read")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.onAccentColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(.tint, in: Capsule())
                Text("Open on AO3")
                    .font(.subheadline)
                    .foregroundStyle(.tint)
                Spacer(minLength: 0)
                Image(systemName: "bookmark.fill")
                    .foregroundStyle(.tint)
            }
            Toggle("Show reading progress", isOn: .constant(true))
            ProgressView(value: 0.6)
            HStack(spacing: 6) {
                ChipView(text: "Hurt/Comfort", kind: .include)
                ChipView(text: "Fluff", kind: .include)
            }
        }
        .padding(.vertical, 6)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Preview of \(String(localized: theme.title)) on buttons, links, switches and tags"))
    }

    // MARK: Icon

    private func iconChoice(_ option: ColorTheme) -> some View {
        let selected = option == iconTheme
        return Button {
            Task { await setIcon(option) }
        } label: {
            VStack(spacing: 6) {
                Image(option.previewImageName)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 60, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 13.5, style: .continuous))
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(selected ? Color.primary : .clear, lineWidth: 2)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, Color.primary)
                                .offset(x: 4, y: 4)
                        }
                    }
                Text(option.title)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(String(localized: option.title)) icon"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func setIcon(_ option: ColorTheme) async {
        guard option != iconTheme, !isChangingIcon else { return }
        isChangingIcon = true
        defer { isChangingIcon = false }
        do {
            try await AppIconChanger.setIcon(option)
            iconTheme = option
        } catch {
            iconError = error.localizedDescription
            iconTheme = AppIconChanger.currentIconTheme
        }
    }
}
