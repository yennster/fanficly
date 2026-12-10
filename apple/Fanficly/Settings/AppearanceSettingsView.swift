import SwiftUI
import StoreKit
import UIKit

/// Settings → App Color & Icon (#271): the app's color theme, a preview of it,
/// and the app icon: the colors' own, cutesy ones and incognito ones
/// (`AppIconOption`). Picking a color offers the matching icon while a color's
/// icon shows; the two can also be set apart (a red app with the classic
/// purple icon, say), and a cutesy or incognito icon stays put.
///
/// Purple is free; the other colors and icons come with Fanficly Cloud+, the
/// optional subscription (`CloudPlus.swift`), subscribed to or restored in
/// this screen's first section. Until then a locked color shows in the
/// preview only, and a locked icon points to the plans.
struct AppearanceSettingsView: View {
    @AppStorage(ColorTheme.storageKey) private var themeRaw: String = ColorTheme.defaultTheme.rawValue
    @AppStorage(CloudPlus.badgeKey) private var showsCloudPlusBadge = true
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.purchase) private var purchase
    @State private var currentIcon: AppIconOption = .defaultIcon
    /// The icon offered after picking a color whose icon isn't showing.
    @State private var offeredIcon: AppIconOption?
    @State private var isChangingIcon = false
    @State private var iconError: String?
    /// A locked color tapped to try it: shown in the preview only.
    @State private var previewTheme: ColorTheme?
    /// A locked icon tapped: points to the plans.
    @State private var lockedIcon: AppIconOption?
    /// The plan being subscribed to, for its spinner.
    @State private var subscribing: Product.ID?
    /// Bumped to scroll up to the plans.
    @State private var showPlans = 0

    private let cloudPlus = CloudPlusStore.shared
    private static let plansID = "cloudPlus.plans"

    /// The color in use: the stored one, or purple while it's locked.
    private var theme: ColorTheme {
        CloudPlus.effective(ColorTheme.stored(themeRaw), unlocked: cloudPlus.isUnlocked)
    }

    private func isLocked(_ option: ColorTheme) -> Bool {
        !cloudPlus.isUnlocked && !CloudPlus.isFree(option)
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 120 : 76), spacing: 12)]
    }

    var body: some View {
        ScrollViewReader { proxy in
            list
                .onChange(of: showPlans) {
                    withAnimation { proxy.scrollTo(Self.plansID, anchor: .top) }
                }
        }
    }

    private var list: some View {
        List {
            cloudPlusSection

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
                    Text("Previewing \(String(localized: previewTheme.title)). Fanficly Cloud+ unlocks it.")
                } else {
                    Text("Colors buttons, links, switches and badges everywhere in the app. The reader's page themes stay as they are.")
                }
            }

            Section("Preview") {
                preview
            }

            if AppIconChanger.canChangeIcon {
                Section {
                    iconGrid(.colors)
                } header: {
                    Text("App Icon")
                }

                Section {
                    iconGrid(.cutesy)
                } header: {
                    Text("Cute Icons")
                }

                Section {
                    iconGrid(.incognito)
                } header: {
                    Text("Incognito Icons")
                } footer: {
                    #if targetEnvironment(macCatalyst)
                    Text("Incognito icons don't look like a reading app. The Dock shows the icon you pick while Fanficly is open. Finder and Launchpad keep the purple icon, because macOS doesn't let an app change them.")
                    #else
                    Text("Incognito icons don't look like a reading app. The name under the icon still reads Fanficly, because iOS doesn't let an app change it; Large home screen icons hide names. iOS confirms a new icon with its own message.")
                    #endif
                }
            }
        }
        .navigationTitle("App Color & Icon")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { currentIcon = AppIconChanger.currentIcon }
        .task { await cloudPlus.loadProducts() }
        .onChange(of: cloudPlus.isUnlocked) { _, unlocked in
            // However it arrived (a plan bought here, Restore, another
            // device), the color being tried becomes the app's color.
            guard unlocked, let tried = previewTheme else { return }
            previewTheme = nil
            pickColor(tried)
        }
        .alert(
            "Part of Fanficly Cloud+",
            isPresented: Binding(get: { lockedIcon != nil }, set: { if !$0 { lockedIcon = nil } }),
            presenting: lockedIcon
        ) { _ in
            Button("See Plans") { showPlans += 1 }
            Button("Not Now", role: .cancel) {}
        } message: { option in
            Text("The \(String(localized: option.title)) icon comes with Fanficly Cloud+, which also unlocks every color and icon.")
        }
        .alert(
            "Fanficly Cloud+",
            isPresented: Binding(get: { cloudPlus.notice != nil }, set: { if !$0 { cloudPlus.notice = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(cloudPlus.notice ?? "")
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

    // MARK: Cloud+

    @ViewBuilder
    private var cloudPlusSection: some View {
        Section {
            if cloudPlus.isUnlocked {
                Label {
                    Text("Fanficly Cloud+ is on. Thank you for supporting Fanficly!")
                } icon: {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.tint)
                }
                Toggle("Cloud+ Badge on Shared Stats", isOn: $showsCloudPlusBadge)
                Link("Manage Subscription", destination: CloudPlus.manageURL)
            } else {
                Text("Fanficly Cloud+ unlocks every color and app icon, and a Cloud+ badge for the reading card you share from Stats. It also upgrades Fanficly Cloud, which connects your library to AI assistants like Claude and ChatGPT: ask what to read next, paste an AO3 link to save a fic, and update, organize and review your library just by asking. Cloud+ makes those edits unlimited and adds deeper reading stats and a yearly recap on the web. Everything for reading stays free.")
                    .font(.subheadline)
                    .id(Self.plansID)
                ForEach(cloudPlus.products, id: \.id) { product in
                    planButton(product)
                }
                if cloudPlus.products.isEmpty && !cloudPlus.productUnavailable {
                    HStack {
                        Text("Loading plans…")
                            .foregroundStyle(.secondary)
                        Spacer()
                        ProgressView()
                    }
                }
                Button("Restore Purchases") {
                    Task { await cloudPlus.restore() }
                }
                .disabled(cloudPlus.isBusy)
            }
        } header: {
            Text("Fanficly Cloud+")
        } footer: {
            if cloudPlus.isUnlocked {
                Text("Shows “Fanficly Cloud+” on the reading card you share from Stats.")
            } else if cloudPlus.productUnavailable {
                Text("The App Store can't be reached right now. Try again later.")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Payment is charged to your Apple Account. A subscription renews automatically unless you cancel it at least 24 hours before the end of the period, in your Apple Account settings.")
                    HStack(spacing: 16) {
                        Link("Terms of Use", destination: CloudPlus.termsURL)
                        Link("Privacy Policy", destination: CloudPlus.privacyURL)
                    }
                }
            }
        }
    }

    /// One plan: its name and its price per period, from the App Store.
    private func planButton(_ product: Product) -> some View {
        Button {
            Task { await subscribe(product) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(product.displayName)
                    Text(CloudPlus.priceLabel(product))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if subscribing == product.id {
                    ProgressView()
                }
            }
            .contentShape(Rectangle())
        }
        .disabled(cloudPlus.isBusy)
        .accessibilityLabel(Text("\(product.displayName), \(CloudPlus.priceLabel(product))"))
    }

    /// Subscribes; a color being tried becomes the app's color
    /// (`onChange(of: cloudPlus.isUnlocked)`).
    private func subscribe(_ product: Product) async {
        subscribing = product.id
        defer { subscribing = nil }
        _ = await cloudPlus.buy(product, with: purchase)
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
        .accessibilityHint(locked ? Text("Shows it in the preview. Fanficly Cloud+ unlocks it.") : Text(""))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    /// Marks a color or icon that needs Fanficly Cloud+.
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
            let message = String(localized: "Previewing \(String(localized: option.title)). Fanficly Cloud+ unlocks it.")
            UIAccessibility.post(notification: .announcement, argument: message)
            return
        }
        previewTheme = nil
        // Against the stored choice, so picking purple while locked sticks
        // even if the unlock comes back later.
        guard option != ColorTheme.stored(themeRaw) else { return }
        themeRaw = option.rawValue
        // Offered only while a color's icon shows: a reader who picked a
        // cutesy or incognito icon keeps it.
        let matching = AppIconOption(theme: option)
        if AppIconChanger.canChangeIcon && currentIcon.group == .colors && matching != currentIcon {
            offeredIcon = matching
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

    private func iconGrid(_ group: AppIconOption.Group) -> some View {
        LazyVGrid(columns: columns, alignment: .center, spacing: 16) {
            ForEach(AppIconOption.icons(in: group)) { option in
                iconChoice(option)
            }
        }
        .padding(.vertical, 8)
        .disabled(isChangingIcon)
    }

    private func iconChoice(_ option: AppIconOption) -> some View {
        let selected = option == currentIcon
        let locked = !cloudPlus.isUnlocked && !CloudPlus.isFree(icon: option)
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

    private func setIcon(_ option: AppIconOption) async {
        guard option != currentIcon, !isChangingIcon else { return }
        isChangingIcon = true
        defer { isChangingIcon = false }
        do {
            try await AppIconChanger.setIcon(option)
            currentIcon = option
        } catch {
            iconError = error.localizedDescription
            currentIcon = AppIconChanger.currentIcon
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
