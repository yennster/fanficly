import SwiftUI
import UIKit

/// Settings → App Color & Icon (#271): the app's color theme, a preview of it,
/// and the app icon. Picking a color offers the matching icon; the two can
/// also be set apart (a red app with the classic purple icon, say).
///
/// Purple is free; the other colors and icons come with Fanficly Supporter,
/// the optional one-time unlock (`Supporter.swift`), bought or restored in
/// this screen's first section. Until then a locked color shows in the
/// preview only, and a locked icon offers the unlock.
struct AppearanceSettingsView: View {
    @AppStorage(ColorTheme.storageKey) private var themeRaw: String = ColorTheme.defaultTheme.rawValue
    @AppStorage(Supporter.badgeKey) private var showsSupporterBadge = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.purchase) private var purchase
    @State private var iconTheme: ColorTheme = .defaultTheme
    /// The icon offered after picking a color whose icon isn't showing.
    @State private var offeredIcon: ColorTheme?
    @State private var isChangingIcon = false
    @State private var iconError: String?
    /// A locked color tapped to try it: shown in the preview only.
    @State private var previewTheme: ColorTheme?
    /// A locked icon tapped: offers the unlock.
    @State private var lockedIcon: ColorTheme?

    private let supporter = SupporterStore.shared

    /// The color in use: the stored one, or purple while it's locked.
    private var theme: ColorTheme {
        Supporter.effective(ColorTheme.stored(themeRaw), unlocked: supporter.isUnlocked)
    }

    private func isLocked(_ option: ColorTheme) -> Bool {
        !supporter.isUnlocked && !Supporter.isFree(option)
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 120 : 76), spacing: 12)]
    }

    var body: some View {
        List {
            supporterSection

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
                if let previewTheme {
                    Text("Previewing \(String(localized: previewTheme.title)). Unlock Fanficly Supporter to use it.")
                } else {
                    Text("Colors buttons, links, switches and badges everywhere in the app. The reader's page themes stay as they are.")
                }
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
        .task { await supporter.loadProduct() }
        .onChange(of: supporter.isUnlocked) { _, unlocked in
            // However it arrived (Unlock, the icon alert, Restore, another
            // device), the color being tried becomes the app's color.
            guard unlocked, let tried = previewTheme else { return }
            previewTheme = nil
            pickColor(tried)
        }
        .alert(
            "Part of Fanficly Supporter",
            isPresented: Binding(get: { lockedIcon != nil }, set: { if !$0 { lockedIcon = nil } }),
            presenting: lockedIcon
        ) { option in
            if let product = supporter.product {
                Button("Unlock for \(product.displayPrice)") {
                    Task {
                        if await supporter.buy(with: purchase) {
                            try? await Task.sleep(for: .milliseconds(600))
                            await setIcon(option)
                        }
                    }
                }
            }
            Button("Not Now", role: .cancel) {}
        } message: { option in
            Text("The \(String(localized: option.title)) icon comes with Fanficly Supporter, a one-time purchase that also unlocks every color.")
        }
        .alert(
            "Fanficly Supporter",
            isPresented: Binding(get: { supporter.notice != nil }, set: { if !$0 { supporter.notice = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(supporter.notice ?? "")
        }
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

    // MARK: Supporter

    @ViewBuilder
    private var supporterSection: some View {
        Section {
            if supporter.isUnlocked {
                Label {
                    Text("Thank you for supporting Fanficly!")
                } icon: {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.tint)
                }
                Toggle("Supporter Badge on Shared Stats", isOn: $showsSupporterBadge)
            } else {
                Text("One optional purchase unlocks every color and app icon, and a supporter badge for the reading card you share from Stats. Everything for reading stays free.")
                    .font(.subheadline)
                Button {
                    Task { await unlock() }
                } label: {
                    HStack {
                        if let product = supporter.product {
                            Text("Unlock for \(product.displayPrice)")
                        } else {
                            Text("Unlock")
                        }
                        Spacer()
                        if supporter.isBusy || (supporter.product == nil && !supporter.productUnavailable) {
                            ProgressView()
                        }
                    }
                }
                .disabled(supporter.product == nil || supporter.isBusy)
                Button("Restore Purchase") {
                    Task { await supporter.restore() }
                }
                .disabled(supporter.isBusy)
            }
        } header: {
            Text("Fanficly Supporter")
        } footer: {
            if supporter.isUnlocked {
                Text("Shows “Fanficly Supporter” on the reading card you share from Stats.")
            } else if supporter.productUnavailable {
                Text("The App Store can't be reached right now. Try again later.")
            } else {
                Text("A one-time purchase, not a subscription. Bought it on another device? Tap Restore Purchase.")
            }
        }
    }

    /// Buys the unlock; a color being tried becomes the app's color
    /// (`onChange(of: supporter.isUnlocked)`).
    private func unlock() async {
        _ = await supporter.buy(with: purchase)
    }

    // MARK: Color

    private func colorSwatch(_ option: ColorTheme) -> some View {
        let selected = option == theme
        let locked = isLocked(option)
        let ringed = selected || option == previewTheme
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
                        Circle().strokeBorder(ringed ? option.color : .clear, lineWidth: 2)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if locked { lockBadge }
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
        .accessibilityLabel(locked ? Text("\(String(localized: option.title)), locked") : Text(option.title))
        .accessibilityHint(locked ? Text("Shows it in the preview. Fanficly Supporter unlocks it.") : Text(""))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// Marks a color or icon that needs Fanficly Supporter.
    private var lockBadge: some View {
        Image(systemName: "lock.circle.fill")
            .font(.body)
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color.secondary)
            .offset(x: 4, y: 4)
            .accessibilityHidden(true)
    }

    private func pickColor(_ option: ColorTheme) {
        if isLocked(option) {
            previewTheme = option
            let message = String(localized: "Previewing \(String(localized: option.title)). Fanficly Supporter unlocks it.")
            UIAccessibility.post(notification: .announcement, argument: message)
            return
        }
        previewTheme = nil
        // Against the stored choice, so picking purple while locked sticks
        // even if the unlock comes back later.
        guard option != ColorTheme.stored(themeRaw) else { return }
        themeRaw = option.rawValue
        if AppIconChanger.canChangeIcon && option != iconTheme {
            offeredIcon = option
        }
    }

    /// The theme on a few of the app's own controls (a locked color while it's
    /// being tried).
    private var preview: some View {
        previewControls(onAccent: (previewTheme ?? theme).onAccentColor)
            .modifier(PreviewTint(theme: previewTheme))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Preview of \(String(localized: (previewTheme ?? theme).title)) on buttons, links, switches and tags"))
    }

    private func previewControls(onAccent: Color) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Read")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(onAccent)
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
    }

    // MARK: Icon

    private func iconChoice(_ option: ColorTheme) -> some View {
        let selected = option == iconTheme
        let locked = isLocked(option)
        return Button {
            if locked {
                lockedIcon = option
            } else {
                Task { await setIcon(option) }
            }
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
                        if locked && !selected {
                            lockBadge
                        } else if selected {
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
        .accessibilityLabel(locked && !selected
                            ? Text("\(String(localized: option.title)) icon, locked")
                            : Text("\(String(localized: option.title)) icon"))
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

/// Tints the preview with a color being tried, leaving the app's own tint
/// (demo mode's blue included) alone otherwise.
private struct PreviewTint: ViewModifier {
    let theme: ColorTheme?

    func body(content: Content) -> some View {
        if let theme {
            content
                .tint(theme.color)
                .environment(\.appAccent, theme.color)
                .environment(\.appOnAccent, theme.onAccentColor)
        } else {
            content
        }
    }
}
