import XCTest
@testable import Fanficly

/// The String Catalog (`Fanficly/Localizable.xcstrings`) must ship in the app
/// bundle, and the screens moved to it must find their strings there. Nothing is
/// translated yet, so every key reads back as its English source text.
final class LocalizationTests: XCTestCase {
    private let missing = "\u{0}missing"

    private func lookup(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: missing, table: "Localizable")
    }

    func test_catalogShipsInTheAppBundle() {
        XCTAssertEqual(lookup("Settings"), "Settings")
    }

    func test_settingsStrings_readBackUnchangedInEnglish() {
        let keys = [
            "Account",
            "Theme & typography",
            "Last synced",
            "Never",
            "Content & Safety",
            "Rate Fanficly on the App Store",
            "What's New",
            "Library File",
            "Notifications",
            "Open Notification Settings",
            "Turn On Notifications?",
            "Export Library File…",
            "Import Library File…",
            "Library Imported",
            "That file couldn't be imported. Make sure it's a Fanficly library file and try again.",
            "What this app sees and stores",
            "What we collect",
            "Nothing. No analytics, no automatic crash reports, no device IDs, no telemetry.",
            """
            • Your AO3 username and AO3's sign-in cookies (in the Keychain), so you stay logged in. Your password is never stored.
            • Your Fanficly Cloud sign-in (in the Keychain), if you signed in.
            • Works you've saved offline, your notes and tags on them, and your reading position (in app storage).
            • Your preferences (theme, font size).
            • What the widgets show: the story you read last, your reading streak, and short lists of saved searches, folders, subscriptions and recommendations.
            • The title, author, summary and tags of works in your Library, in your device's on-device Spotlight index so system search can find them. Removing a work removes it.
            • A short record of recent app crashes (when, which build and what kind), only ever added to a message you send from Settings → About → Get Help.
            """,
            "What goes off your device",
            "Read the full privacy policy",
        ]
        for key in keys {
            XCTAssertEqual(lookup(key), key)
        }
    }

    func test_unknownKey_isNotInTheCatalog() {
        XCTAssertEqual(lookup("Not a Fanficly string"), missing)
    }
}
