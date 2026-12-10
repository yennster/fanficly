import SwiftUI
import UIKit

/// The app's color theme and the matching app icon (#271).
///
/// The theme is the app-wide accent: buttons, links, toggles, selection,
/// progress and badges. It never changes the reader's own page themes (paper,
/// sepia, dark), which stay in Reader settings. Purple, the original
/// `AccentColor`, is the default and keeps the primary `AppIcon`; every other
/// theme has an alternate icon `AppIcon-<assetName>` (made from the purple
/// artwork by `bin/make-theme-icons.py`, which lists the same colors) and a
/// 256 px `AppIconPreview-<assetName>` image for Settings and the Mac's Dock.
///
/// The Windows app has the same list, raw values and colors (`ColorTheme.cs`).
enum ColorTheme: String, CaseIterable, Identifiable, Sendable {
    case purple
    case ao3Red
    case blue
    case green
    case teal
    case rose
    case graphite

    /// The color theme, in `UserDefaults` (this device only).
    static let storageKey = "app.colorTheme"
    /// The theme whose icon was last picked. iOS keeps the icon itself, so
    /// this is only what the Mac puts back in the Dock at launch.
    static let iconStorageKey = "app.iconTheme"
    static let defaultTheme: ColorTheme = .purple

    var id: String { rawValue }

    /// The stored value, or purple when nothing (or an unknown value from a
    /// newer version) is stored.
    static func stored(_ rawValue: String?) -> ColorTheme {
        rawValue.flatMap(ColorTheme.init(rawValue:)) ?? defaultTheme
    }

    var title: LocalizedStringResource {
        switch self {
        case .purple: "Purple"
        case .ao3Red: "AO3 Red"
        case .blue: "Blue"
        case .green: "Green"
        case .teal: "Teal"
        case .rose: "Rose"
        case .graphite: "Graphite"
        }
    }

    /// The accent in light mode, 0xRRGGBB. Each is at least 4.5:1 against
    /// white, so text and links in it pass WCAG AA (`ColorThemeTests`).
    var lightHex: UInt32 {
        switch self {
        case .purple: 0x3B2E8C
        case .ao3Red: 0x990000
        case .blue: 0x1D5FC2
        case .green: 0x1E7A3C
        case .teal: 0x0B6E75
        case .rose: 0xB0275F
        case .graphite: 0x4A4A55
        }
    }

    /// The accent in dark mode, lighter so it reads on a dark background.
    var darkHex: UInt32 {
        switch self {
        case .purple: 0x8472E6
        case .ao3Red: 0xF26D68
        case .blue: 0x5C9EFF
        case .green: 0x4CC774
        case .teal: 0x3CC4C9
        case .rose: 0xF27AA8
        case .graphite: 0xAEAEB8
        }
    }

    var uiColor: UIColor {
        let light = UIColor(hex: lightHex)
        let dark = UIColor(hex: darkHex)
        return UIColor { traits in traits.userInterfaceStyle == .dark ? dark : light }
    }

    var color: Color { Color(uiColor: uiColor) }

    /// Text and icons drawn on an accent fill (a prominent button, a count
    /// badge). White on the light accent; on the lighter dark-mode accent white
    /// falls short of WCAG AA, so a near-black of the theme's own hue (the
    /// light accent at 27 %, as the Windows app's OnAccentDark), at least 4.5:1.
    var onAccentDarkHex: UInt32 {
        let channel: (Int) -> UInt32 = { shift in UInt32(Double((lightHex >> UInt32(shift)) & 0xFF) * 0.27) }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    var onAccentUIColor: UIColor {
        let dark = UIColor(hex: onAccentDarkHex)
        return UIColor { traits in traits.userInterfaceStyle == .dark ? dark : .white }
    }

    var onAccentColor: Color { Color(uiColor: onAccentUIColor) }

    /// The part of the asset names after `AppIcon-` / `AppIconPreview-`.
    var assetName: String {
        switch self {
        case .purple: "Purple"
        case .ao3Red: "AO3Red"
        case .blue: "Blue"
        case .green: "Green"
        case .teal: "Teal"
        case .rose: "Rose"
        case .graphite: "Graphite"
        }
    }

    /// The name `UIApplication.setAlternateIconName` takes; nil for purple,
    /// the primary icon. Every one is listed in `project.yml`
    /// (`ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES`).
    var alternateIconName: String? {
        self == .purple ? nil : "AppIcon-\(assetName)"
    }

    var previewImageName: String { "AppIconPreview-\(assetName)" }

    /// The theme whose icon `UIApplication.alternateIconName` names; purple
    /// for the primary icon or a name this version doesn't know.
    init(alternateIconName: String?) {
        self = ColorTheme.allCases.first { $0.alternateIconName == alternateIconName && alternateIconName != nil } ?? .purple
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

// MARK: - The accent in the environment

private struct AppAccentKey: EnvironmentKey {
    static let defaultValue: Color = ColorTheme.defaultTheme.color
}

private struct AppOnAccentKey: EnvironmentKey {
    static let defaultValue: Color = ColorTheme.defaultTheme.onAccentColor
}

extension EnvironmentValues {
    /// The theme's accent, for the places that need a `Color` rather than
    /// the `.tint` shape style (backgrounds, fills, attributed text). Set
    /// once at the root with `.colorTheme(_:)`; use it instead of
    /// `Color.accentColor`, which can't follow a theme picked at run time.
    var appAccent: Color {
        get { self[AppAccentKey.self] }
        set { self[AppAccentKey.self] = newValue }
    }

    /// Text and icons on an `appAccent` fill (`ColorTheme.onAccentColor`):
    /// count badges, prominent buttons' labels. Never plain `.white` there.
    var appOnAccent: Color {
        get { self[AppOnAccentKey.self] }
        set { self[AppOnAccentKey.self] = newValue }
    }
}

extension View {
    /// Applies the color theme to everything under this view: SwiftUI's tint,
    /// `\.appAccent`, `\.appOnAccent` and the UIKit window's `tintColor`
    /// (alerts, menus, the Safari view). `controlTint` replaces the theme
    /// (demo mode's screenshots use system blue, with white on it, which is
    /// what `Color.accentColor` resolved to under their `.tint(.blue)`).
    func colorTheme(_ theme: ColorTheme, controlTint: Color? = nil) -> some View {
        self
            .tint(controlTint ?? theme.color)
            .environment(\.appAccent, controlTint ?? theme.color)
            .environment(\.appOnAccent, controlTint == nil ? theme.onAccentColor : .white)
            .background(WindowTintSetter(color: controlTint == nil ? theme.uiColor : nil))
    }
}

/// Sets the hosting window's `tintColor`, so UIKit-drawn parts (alerts,
/// context menus, `SFSafariViewController`'s controls) follow the theme in
/// every window. Nil leaves the window alone.
private struct WindowTintSetter: UIViewRepresentable {
    let color: UIColor?

    func makeUIView(context: Context) -> TintView {
        let view = TintView()
        view.isUserInteractionEnabled = false
        view.color = color
        return view
    }

    func updateUIView(_ view: TintView, context: Context) {
        view.color = color
    }

    final class TintView: UIView {
        var color: UIColor? {
            didSet { apply() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        private func apply() {
            guard let color, let window else { return }
            window.tintColor = color
        }
    }
}

// MARK: - The app icon

/// Changes the app icon to a theme's (#271).
///
/// iPhone and iPad use `setAlternateIconName`; iOS shows its own "You have
/// changed the icon" alert, which can't be suppressed. Mac Catalyst has no
/// way to change the icon Finder and Launchpad show, so the Mac sets the
/// Dock's icon while the app runs (`NSApplication.applicationIconImage`,
/// reached through the Objective-C runtime because AppKit isn't linked into a
/// Catalyst app) and `applySavedDockIcon()` puts it back at each launch.
@MainActor
enum AppIconChanger {
    enum Failure: LocalizedError {
        case unsupported

        var errorDescription: String? {
            String(localized: "This device can't change the app icon.")
        }
    }

    /// Whether Settings offers the icon picker: not in demo mode (the store
    /// screenshots keep the purple icon) or the App Clip, which has no
    /// alternate icons.
    static var canChangeIcon: Bool {
        #if APP_CLIP
        false
        #elseif targetEnvironment(macCatalyst)
        !FanficlyApp.isDemoMode
        #else
        !FanficlyApp.isDemoMode && UIApplication.shared.supportsAlternateIcons
        #endif
    }

    /// The theme whose icon shows now.
    static var currentIconTheme: ColorTheme {
        #if targetEnvironment(macCatalyst)
        ColorTheme.stored(UserDefaults.standard.string(forKey: ColorTheme.iconStorageKey))
        #else
        ColorTheme(alternateIconName: UIApplication.shared.alternateIconName)
        #endif
    }

    static func setIcon(_ theme: ColorTheme) async throws {
        #if targetEnvironment(macCatalyst)
        guard MacDockIcon.set(theme) else { throw Failure.unsupported }
        #else
        guard UIApplication.shared.supportsAlternateIcons else { throw Failure.unsupported }
        if UIApplication.shared.alternateIconName != theme.alternateIconName {
            try await UIApplication.shared.setAlternateIconName(theme.alternateIconName)
        }
        #endif
        UserDefaults.standard.set(theme.rawValue, forKey: ColorTheme.iconStorageKey)
    }

    /// The Mac's Dock goes back to the bundle's icon when the app quits, so
    /// launch sets the picked one again. Nothing to do anywhere else.
    static func applySavedDockIcon() {
        #if targetEnvironment(macCatalyst)
        let theme = currentIconTheme
        if theme != .purple { _ = MacDockIcon.set(theme) }
        #endif
    }

    /// Fanficly Cloud+ came or went while the app runs (a subscription, a
    /// lapse or refund, the launch check correcting the cached answer): the
    /// Mac's Dock shows the picked icon, or purple. iOS keeps its icon either
    /// way, since changing it shows the system's own alert; a reader whose
    /// subscription ended can pick purple again in Settings.
    static func applyDockIcon(unlocked: Bool) {
        #if targetEnvironment(macCatalyst)
        if unlocked {
            applySavedDockIcon()
        } else {
            _ = MacDockIcon.set(.purple)
        }
        #endif
    }
}

#if targetEnvironment(macCatalyst)
/// `NSApplication.shared.applicationIconImage`, from Catalyst.
@MainActor
private enum MacDockIcon {
    /// Returns false when AppKit's classes can't be reached.
    static func set(_ theme: ColorTheme) -> Bool {
        guard let appClass = NSClassFromString("NSApplication") as? NSObject.Type,
              appClass.responds(to: NSSelectorFromString("sharedApplication")),
              let app = appClass.value(forKey: "sharedApplication") as? NSObject,
              app.responds(to: NSSelectorFromString("setApplicationIconImage:"))
        else { return false }
        guard theme != .purple else {
            // Nil puts the bundle's own icon back.
            app.setValue(nil, forKey: "applicationIconImage")
            return true
        }
        guard let image = dockImage(for: theme) else { return false }
        app.setValue(image, forKey: "applicationIconImage")
        return true
    }

    /// An `NSImage` of the theme's light preview in the macOS icon shape:
    /// `[[NSImage alloc] initWithData:]`. macOS doesn't mask a runtime Dock
    /// icon, and the preview is a full-bleed square, so it is drawn on the Mac
    /// icon grid (824 of 1024 points, centered) inside its rounded square.
    private static func dockImage(for theme: ColorTheme) -> NSObject? {
        let light = UITraitCollection(userInterfaceStyle: .light)
        guard let preview = UIImage(named: theme.previewImageName, in: .main, compatibleWith: light),
              let data = macShaped(preview).pngData(),
              let imageClass = NSClassFromString("NSImage") as? NSObject.Type,
              let allocated = imageClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue() as? NSObject,
              allocated.responds(to: NSSelectorFromString("initWithData:"))
        else { return nil }
        // init consumes the +1 from alloc and returns its own +1.
        return allocated.perform(NSSelectorFromString("initWithData:"), with: data)?.takeRetainedValue() as? NSObject
    }

    /// The artwork at 412 of 512 px with the macOS icon's corner radius
    /// (185 of 1024), on a clear canvas, like the bundle's own Mac icon.
    private static func macShaped(_ artwork: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: 512, height: 512), format: format).image { _ in
            let grid = CGRect(x: 50, y: 50, width: 412, height: 412)
            UIBezierPath(roundedRect: grid, cornerRadius: 92.5).addClip()
            artwork.draw(in: grid)
        }
    }
}
#endif
