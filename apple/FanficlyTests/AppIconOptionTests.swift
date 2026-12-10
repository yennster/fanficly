import XCTest
import UIKit
@testable import Fanficly

/// The app icons a reader can pick (#271): the color themes', the cutesy and
/// the incognito ones.
final class AppIconOptionTests: XCTestCase {
    func test_defaultIsPurple_whenNothingOrSomethingUnknownIsStored() {
        XCTAssertEqual(AppIconOption.defaultIcon, .purple)
        XCTAssertEqual(AppIconOption.stored(nil), .purple)
        XCTAssertEqual(AppIconOption.stored("disco"), .purple)
        XCTAssertEqual(AppIconOption.stored(""), .purple)
    }

    func test_rawValues_matchTheWindowsApp_andTheColorThemes() {
        // The Windows app stores the same values under the same key, and a
        // theme icon's value is its color's, as the key held before.
        XCTAssertEqual(ColorTheme.iconStorageKey, "app.iconTheme")
        XCTAssertEqual(AppIconOption.allCases.map(\.rawValue), [
            "purple", "ao3Red", "blue", "green", "teal", "rose", "graphite",
            "cherryBlossom", "flowers", "crown", "hearts", "sparkle", "spellbook",
            "memo", "sunny", "shapes", "moon", "plant",
        ])
        for theme in ColorTheme.allCases {
            XCTAssertEqual(AppIconOption.stored(theme.rawValue), AppIconOption(theme: theme))
        }
    }

    func test_groups() {
        XCTAssertEqual(AppIconOption.icons(in: .cutesy), [.cherryBlossom, .flowers, .crown, .hearts, .sparkle, .spellbook])
        XCTAssertEqual(AppIconOption.icons(in: .incognito), [.memo, .sunny, .shapes, .moon, .plant])
        XCTAssertEqual(AppIconOption.Group.allCases.flatMap(AppIconOption.icons(in:)), AppIconOption.allCases)
        for icon in AppIconOption.allCases where icon.group != .colors {
            XCTAssertNil(icon.theme, "\(icon) matches no color")
        }
    }

    func test_iconNames_purpleIsThePrimaryIcon() {
        XCTAssertNil(AppIconOption.purple.alternateIconName)
        XCTAssertEqual(AppIconOption.ao3Red.alternateIconName, "AppIcon-AO3Red")
        XCTAssertEqual(AppIconOption.cherryBlossom.alternateIconName, "AppIcon-CherryBlossom")
        XCTAssertEqual(AppIconOption.memo.previewImageName, "AppIconPreview-Memo")
        let names = AppIconOption.allCases.compactMap(\.alternateIconName)
        XCTAssertEqual(Set(names).count, AppIconOption.allCases.count - 1, "one alternate icon each")
    }

    func test_iconName_mapsBackToItsIcon() {
        for icon in AppIconOption.allCases {
            XCTAssertEqual(AppIconOption(alternateIconName: icon.alternateIconName), icon)
        }
        XCTAssertEqual(AppIconOption(alternateIconName: "AppIcon-Unknown"), .purple)
    }

    func test_titles_areUnique() {
        let titles = AppIconOption.allCases.map { String(localized: $0.title) }
        XCTAssertEqual(Set(titles).count, titles.count)
        XCTAssertEqual(String(localized: AppIconOption.ao3Red.title), "Red")
        XCTAssertEqual(String(localized: AppIconOption.cherryBlossom.title), "Cherry Blossom")
    }

    func test_everyIconHasAPreviewImage() {
        for icon in AppIconOption.allCases {
            XCTAssertNotNil(UIImage(named: icon.previewImageName), icon.previewImageName)
        }
    }

    #if !targetEnvironment(macCatalyst)
    func test_everyAlternateIconIsInTheBundle() throws {
        // actool lists the alternate icons project.yml names in Info.plist;
        // setAlternateIconName fails for any it doesn't.
        let icons = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any])
        let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any])
        for name in AppIconOption.allCases.compactMap(\.alternateIconName) {
            XCTAssertNotNil(alternates[name], name)
        }
    }
    #endif
}
