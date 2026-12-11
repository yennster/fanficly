import Foundation

/// An app icon the reader can pick in Settings → App Color & Icon: one of the
/// color themes' icons (#271), a cutesy one (the Fanficly book with cherry
/// blossoms, flowers, a crown, a spellbook…) or an incognito one that doesn't look like a
/// reading app at all. Purple's is the primary `AppIcon`; every other is an
/// alternate icon `AppIcon-<assetName>` with a 256 px `AppIconPreview-<assetName>`
/// for Settings and the Mac's Dock, and all of them but purple come with
/// Fanficly Cloud+.
///
/// The theme icons are recolored by `bin/make-theme-icons.py`; the cutesy and
/// incognito ones are drawn by `bin/make-extra-icons.mjs`, which writes the
/// Windows app's copies too. The incognito ones stay generic: nothing that
/// copies another app's icon or a brand (App Review 4.1). The name under the
/// icon is still "Fanficly"; iOS doesn't let an app change it.
///
/// Raw values: a theme icon's is its `ColorTheme` raw value, so the stored
/// `app.iconTheme` (`ColorTheme.iconStorageKey`) reads the same. The Windows
/// app has the same list and raw values (`AppIcons` in `AppIcon.cs`).
enum AppIconOption: String, CaseIterable, Identifiable, Sendable {
    // The color themes' icons, in ColorTheme's order.
    case purple
    case ao3Red
    case blue
    case green
    case teal
    case rose
    case graphite
    // Cutesy.
    case cherryBlossom
    case flowers
    case crown
    case hearts
    case sparkle
    case spellbook
    // Incognito.
    case memo
    case sunny
    case shapes
    case moon
    case plant

    enum Group: CaseIterable, Sendable {
        case colors
        case cutesy
        case incognito
    }

    static let defaultIcon: AppIconOption = .purple

    var id: String { rawValue }

    /// The stored value, or purple when nothing (or an unknown value from a
    /// newer version) is stored.
    static func stored(_ rawValue: String?) -> AppIconOption {
        rawValue.flatMap(AppIconOption.init(rawValue:)) ?? defaultIcon
    }

    /// The icon that matches a color theme.
    init(theme: ColorTheme) {
        self = AppIconOption(rawValue: theme.rawValue) ?? .defaultIcon
    }

    /// The color theme this icon matches, or nil for a cutesy or incognito one.
    var theme: ColorTheme? { ColorTheme(rawValue: rawValue) }

    var group: Group {
        switch self {
        case .purple, .ao3Red, .blue, .green, .teal, .rose, .graphite: .colors
        case .cherryBlossom, .flowers, .crown, .hearts, .sparkle, .spellbook: .cutesy
        case .memo, .sunny, .shapes, .moon, .plant: .incognito
        }
    }

    static func icons(in group: Group) -> [AppIconOption] {
        allCases.filter { $0.group == group }
    }

    var title: LocalizedStringResource {
        switch self {
        case .cherryBlossom: "Cherry Blossom"
        case .flowers: "Flowers"
        case .crown: "Crown"
        case .hearts: "Hearts"
        case .sparkle: "Sparkle"
        case .spellbook: "Spellbook"
        case .memo: "Memo"
        case .sunny: "Sunny"
        case .shapes: "Shapes"
        case .moon: "Moon"
        case .plant: "Plant"
        case .purple, .ao3Red, .blue, .green, .teal, .rose, .graphite: theme?.title ?? "Purple"
        }
    }

    /// The part of the asset names after `AppIcon-` / `AppIconPreview-`.
    var assetName: String {
        switch self {
        case .purple, .ao3Red, .blue, .green, .teal, .rose, .graphite: return theme?.assetName ?? "Purple"
        case .cherryBlossom: return "CherryBlossom"
        case .flowers: return "Flowers"
        case .crown: return "Crown"
        case .hearts: return "Hearts"
        case .sparkle: return "Sparkle"
        case .spellbook: return "Spellbook"
        case .memo: return "Memo"
        case .sunny: return "Sunny"
        case .shapes: return "Shapes"
        case .moon: return "Moon"
        case .plant: return "Plant"
        }
    }

    /// The name `UIApplication.setAlternateIconName` takes; nil for purple,
    /// the primary icon. Every one is listed in `project.yml`
    /// (`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`).
    var alternateIconName: String? {
        self == .defaultIcon ? nil : "AppIcon-\(assetName)"
    }

    var previewImageName: String { "AppIconPreview-\(assetName)" }

    /// The icon `UIApplication.alternateIconName` names; purple for the
    /// primary icon or a name this version doesn't know.
    init(alternateIconName: String?) {
        self = AppIconOption.allCases.first { $0.alternateIconName != nil && $0.alternateIconName == alternateIconName } ?? .defaultIcon
    }
}
