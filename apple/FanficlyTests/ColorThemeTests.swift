import XCTest
import UIKit
@testable import Fanficly

/// The color theme and its app icon (#271).
final class ColorThemeTests: XCTestCase {
    func test_defaultIsPurple_whenNothingIsStored() {
        XCTAssertEqual(ColorTheme.defaultTheme, .purple)
        XCTAssertEqual(ColorTheme.stored(nil), .purple)
    }

    func test_unknownStoredValue_fallsBackToPurple() {
        // A newer version's theme, or a damaged value, must not break the app.
        XCTAssertEqual(ColorTheme.stored("sunset"), .purple)
        XCTAssertEqual(ColorTheme.stored(""), .purple)
    }

    func test_storedValue_roundTrips() {
        let suite = "ColorThemeTests.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for theme in ColorTheme.allCases {
            defaults.set(theme.rawValue, forKey: ColorTheme.storageKey)
            XCTAssertEqual(ColorTheme.stored(defaults.string(forKey: ColorTheme.storageKey)), theme)
        }
    }

    func test_rawValues_matchTheWindowsApp() {
        // The Windows app stores the same values under the same key.
        XCTAssertEqual(ColorTheme.storageKey, "app.colorTheme")
        XCTAssertEqual(ColorTheme.allCases.map(\.rawValue),
                       ["purple", "ao3Red", "blue", "green", "teal", "rose", "graphite"])
    }

    func test_purpleIsTheOriginalAccentColor() {
        XCTAssertEqual(ColorTheme.purple.lightHex, 0x3B2E8C)
        XCTAssertEqual(ColorTheme.purple.darkHex, 0x8472E6)
        XCTAssertEqual(ColorTheme.ao3Red.lightHex, 0x990000, "AO3's own red")
    }

    func test_accentsPassWCAGAA() {
        let white: UInt32 = 0xFFFFFF
        let groupedLight: UInt32 = 0xF2F2F7 // systemGroupedBackground, light
        let darkBackground: UInt32 = 0x000000
        for theme in ColorTheme.allCases {
            XCTAssertGreaterThanOrEqual(Self.contrast(theme.lightHex, white), 4.5, "\(theme) on white")
            XCTAssertGreaterThanOrEqual(Self.contrast(theme.lightHex, groupedLight), 4.5, "\(theme) on grouped light")
            XCTAssertGreaterThanOrEqual(Self.contrast(theme.darkHex, darkBackground), 4.5, "\(theme) on black")
        }
        // The new themes also clear AA on dark mode's raised rows (purple, the
        // original color, is 4.48 there and stays as it was).
        let darkRow: UInt32 = 0x1C1C1E // secondarySystemBackground, dark
        for theme in ColorTheme.allCases where theme != .purple {
            XCTAssertGreaterThanOrEqual(Self.contrast(theme.darkHex, darkRow), 4.5, "\(theme) on dark rows")
        }
    }

    /// Labels on an accent fill: white on the light accent, the near-black
    /// on the dark one (white on the lighter dark accents is under 3:1).
    func test_textOnAccentFillsPassesWCAGAA() {
        for theme in ColorTheme.allCases {
            XCTAssertGreaterThanOrEqual(Self.contrast(0xFFFFFF, theme.lightHex), 4.5, "white on \(theme)")
            XCTAssertGreaterThanOrEqual(Self.contrast(theme.onAccentDarkHex, theme.darkHex), 4.5, "on-accent on dark \(theme)")
        }
    }

    func test_onAccentDark_isTheLightAccentAt27Percent() {
        XCTAssertEqual(ColorTheme.purple.onAccentDarkHex, 0x0F0C25)
        XCTAssertEqual(ColorTheme.ao3Red.onAccentDarkHex, 0x290000)
    }

    func test_iconNames_purpleIsThePrimaryIcon() {
        XCTAssertNil(ColorTheme.purple.alternateIconName)
        XCTAssertEqual(ColorTheme.ao3Red.alternateIconName, "AppIcon-AO3Red")
        let names = ColorTheme.allCases.compactMap(\.alternateIconName)
        XCTAssertEqual(Set(names).count, ColorTheme.allCases.count - 1, "one icon per theme")
    }

    func test_iconName_mapsBackToItsTheme() {
        for theme in ColorTheme.allCases {
            XCTAssertEqual(ColorTheme(alternateIconName: theme.alternateIconName), theme)
        }
        XCTAssertEqual(ColorTheme(alternateIconName: "AppIcon-Unknown"), .purple)
    }

    func test_everyThemeHasAPreviewImage() {
        for theme in ColorTheme.allCases {
            XCTAssertNotNil(UIImage(named: theme.previewImageName), theme.previewImageName)
        }
    }

    #if !targetEnvironment(macCatalyst)
    func test_everyAlternateIconIsInTheBundle() throws {
        // actool lists the alternate icons project.yml names in Info.plist;
        // setAlternateIconName fails for any it doesn't.
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        for name in ColorTheme.allCases.compactMap(\.alternateIconName) {
            XCTAssertNotNil(alternates[name], name)
        }
    }
    #endif

    // MARK: WCAG 2 contrast

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func luminance(_ hex: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let c = Double(value & 0xFF) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(hex >> 16) + 0.7152 * channel(hex >> 8) + 0.0722 * channel(hex)
    }
}
