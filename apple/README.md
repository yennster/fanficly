# Fanficly for iPhone, iPad and Mac

An open-source, ad-free iPhone, iPad & Mac reader for [Archive of Our Own](https://archiveofourown.org).

This folder, `apple/`, is the SwiftUI app; commands below run from here. The Windows app is in [`windows/`](../windows/), and the [repository README](../README.md) covers both.

<img src="screenshots/showcase.png" alt="Fanficly showcase">

_These are the App Store marketing screenshots. Regenerate with `bundle exec fastlane screenshots`: the `ScreenshotTests` UI test captures the raw demo-mode screens to `docs/screenshots/{iphone,ipad,mac}/`, then `bin/frame-screenshots.py` lays each one out as a web page (`bin/store-art/`) with the app in a real Apple bezel and renders it with headless Chrome into `screenshots/final/` and `fastlane/screenshots/en-US/`._

## Features

- **Search that does what you typed** — keywords go straight to AO3's own search, and as you type, live suggestions from AO3's tag list (fandoms, ships, characters, tropes) turn words into exact tag filters with one tap. Type `complete`, `wip`, `rated explicit`, `m/m`, `under 10k` or `in spanish` and they become filter chips; everything else stays a keyword — so `teen wolf` means Teen Wolf. A Filters panel covers ratings, warnings, categories, length, language and sort, and `title:`, `by:`, `tag:"…"` and `-tag:"…"` give precise control. Recent and saved searches are one tap away.
- **Browse by fandom, with AO3's full filter set** — all 10 AO3 media categories, each fetching the complete live fandom list (thousands per category) with instant substring search. A fandom's works can be filtered exactly like on AO3 (rating, warnings, category, completion, crossovers, word count, relationships/characters/tags include & exclude) — and typed tags resolve to AO3's canonical names via autocomplete, so `Hermione/Draco` finds `Hermione Granger/Draco Malfoy`. Save a filter preset once and reapply it to any fandom — or straight from the Browse home.
- **Popular** — popular fandoms, ships, and characters, ranked live from AO3's work counts (refreshed in the background) with a curated fallback; tap one to see its works sorted by kudos.
- **Reader** — continuous scroll, swipe-by-chapter, or horizontal page-by-page mode. Six themes (light, sepia, dark, OLED black, Dracula navy, match-system), five font families, and continuously adjustable text size, line-spacing, paragraph-spacing, character-spacing (kerning), bold-text, and margin controls (with quick presets in the Aa menu) — all persisted and synced via iCloud. Arrow keys, Page Up / Page Down and Space turn pages and scroll on a hardware keyboard, Home / End go to the start or end of the chapter, ⌘← / ⌘→ change chapter and ⌘L starts or stops Listen, and so do Bluetooth page turners and scroll remotes (rings, clickers, pedals) that pair as a keyboard or touch device; remotes stuck in volume mode can turn pages too with the opt-in “Volume buttons turn pages” setting (iPhone and iPad). Full work metadata (rating, warnings, relationships, characters, tags, stats) in a collapsible header; tap any tag to see its works, sorted by kudos.
- **Listen** — any chapter read aloud with the voices built into your device, entirely on-device: nothing is sent anywhere. The spoken paragraph is highlighted and kept in view, narration moves on to the next chapter by itself and keeps going in the background, the lock screen and Control Center play and pause it, and a sleep timer (15, 30 or 60 minutes, or the end of the chapter) stops it at bedtime.
- **Find in this work** — Find in the Aa menu (or ⌘F with a keyboard; on the Mac, Edit → Find or Reader → Find in This Work) searches every loaded chapter's text on your device and lists the paragraphs that match, by chapter. Pick one and the reader goes there in any reading mode, makes it your place and highlights the paragraph for a moment. Case, accents and curly quotes don't matter.
- **Reader profiles** — save complete typography setups as named profiles, switch between them and rename them; iPhone, iPad, and Mac each remember their own settings and active profile (and deleting a profile now sticks across devices).
- **Story images (opt-in)** — a "Show images in stories" toggle (off by default) renders authors' embedded artwork inline in every reading mode (while the mature filter is on, Mature and Explicit works stay text-only), sized so a slow-loading image can never shift your saved reading position. Off keeps the classic text-only reader; downloaded works stay text-only offline either way.
- **Reading stats & yearly wrap** — the Stats tab totals your stories finished, time read, words read, and day-streak, with top fandoms / ships / categories / authors for any Week / Month / Year / All Time period — plus a shareable wrap-up card, all computed on-device. Set an optional yearly reading goal (stories finished this year) and the Stats tab and the wrap card show how close you are and whether you're on pace; the goal stays on that device.
- **Resume where you left off** — your reading position (down to the paragraph) is saved automatically and restored when you reopen a story. Your library shows a reading-progress bar on every story you've started, and a "Finished" badge once you're done. Search, Browse and other work lists mark the stories you've already saved or read with an "In Library", "Started", "Finished" or percent-read badge.
- **Spotlight and Siri** — every work in your Library shows up in Spotlight search (on-device), and tapping a result opens it where you left off. A "Continue Reading" App Shortcut (Siri, Spotlight, the Shortcuts app or the Action button) reopens the story you read last.
- **Home-screen and lock-screen widget** — small and medium home-screen widgets, plus circular and rectangular lock-screen widgets on iPhone and iPad, show your last-read story with its progress; tapping jumps straight back to your paragraph, with progress synced across devices via iCloud.
- **Follow, Star & Pin** — bookmark any story with one tap (right from the results list, no need to open it). Star stories you love, and pin important ones to the top of your library. Followed works are checked in the background, and every four hours while the app is open (on a Mac, for as long as it runs), with local notifications when new chapters drop — tap one to open the story (or, for an author's new works, their page), even from a cold launch.
- **Follow authors** — follow an author from their page and get a local notification when they post a new work; the Authors tab keeps everyone you follow in one place.
- **Saved search alerts** — swipe a saved search (or long-press it) and turn on new-fic alerts: Fanficly checks it, newest posted first, and sends a local notification when a new fic matches. Tap it to open the fic, or the search's newest results when several arrived; the saved search shows how many are new. Up to 10 searches can have alerts on.
- **Comments and kudos** — read a work's comment thread, and when you're logged into AO3, post a comment of your own or leave kudos from the work's options menu (once per work; the app remembers it).
- **Keep downloads current** — when a downloaded work in progress has new chapters on AO3, the end of the last saved chapter says so ("3 new chapters on AO3 · Update"), and the reader's More menu offers **Update Download** any time. One request saves the new chapters, and you stay where you were reading.
- **Folders** — group library stories into custom folders (rename one from its menu or its screen), included in iCloud library backups. **Download All** on a folder saves every story in it for offline reading, one at a time, with a cancellable progress banner.
- **Download or remove a download from the Library** — a story's menu has **Download**, or **Remove Download** to free its space while the story stays in your Library.
- **Notes and your own tags** — add a private note and personal tags (like "for a bad day" or "reread at Christmas") to any story in your Library from its context menu. Library search matches them, and they travel with your iCloud library backup.
- **Library sorting** — sort saved stories by date saved, last read, last updated, title, author, or length (pinned stories stay on top); the control sits in the filter row, not the toolbar, and folders follow the same order.
- **Library Search** — search works in your library in real-time by title, author, tags (fandoms, characters, relationships, freeforms, ratings, warnings, and categories), or your own notes and tags. When on the Folders tab, search filters custom folders by name.
- **Safari Share Sheet Integration** — add works to your library directly from mobile Safari or other browsers. Selecting the Fanficly action in the share sheet saves the work to your Library and opens the Library; download it from there to read offline.
- **iCloud Library Sync** — automatically synchronize your library, reading positions, subscriptions, and preferences across devices using iCloud ubiquitous storage (a new device starts with your settings, then each device keeps its own reader settings and content filter), with options to manually backup/restore or purge backups. Settings → Library File also exports the library as a plain JSON file and imports one, from another device or Fanficly for Windows, with the same never-backwards merge.
- **Import EPUBs** — the Library's Import menu (or "Open in Fanficly" from Files, Books, Mail or Safari) adds EPUB files to the Library to read offline in the reader. Folder of EPUBs… imports every EPUB in a folder and its subfolders at once, from Files on iPhone and iPad (iCloud Drive included) or Finder on the Mac. An AO3 download keeps its tags, stats and AO3 link (it fills in the same Library entry a download would); any other e-book gets its own entry.
- **Export in any format** — share the work as EPUB, MOBI, AZW3, PDF, or HTML through the iOS share sheet (AirDrop, Books, Files, …).
- **AO3 account (optional)** — log in to subscribe on AO3 and sync your subscriptions, browse your AO3 bookmarks (including private ones) and the works you marked for later on AO3 (the Marked for Later tab), bookmark works on AO3 with your own notes and tags, post comments, and leave kudos. Your password is never stored; only your AO3 username and AO3's sign-in cookies, in the Keychain.
- **iPad- & Mac-native** — adaptive `NavigationSplitView` from day one, and a Mac app via Mac Catalyst with ⌘+ / ⌘− for the story's text size, ⌘F to search, ⌘R to refresh Subscriptions, Bookmarks and reading lists, File → Open AO3 Link… (⇧⌘O) or ⌘V to add a work from its link and a global interface zoom in the View menu (⇧⌘+ / ⇧⌘−; ⌘0 for actual size). Resizing never loses your place: rotating, iPad multitasking, or unfolding iPhone Duo keeps the story and paragraph you were on, and lines stay a comfortable length on wide screens.
- **Your colors** — Settings → Appearance → App Color & Icon recolors the app's buttons, links and badges in purple (the default), red, blue, green, teal, rose or graphite, and offers a home screen icon to match on iPhone and iPad (on the Mac, the Dock icon while Fanficly is open). The reader's page themes stay as they are. Purple is free; the other colors and icons, and a Cloud+ badge on the reading card you share from Stats, come with **Fanficly Cloud+**, the optional paid plan of Fanficly Cloud (in the app through the App Store, or on the web).
- **Zero tracking** — no analytics, no crash reporters, no telemetry, no ads.

## Tech

- Swift 6, SwiftUI, SwiftData
- iOS 17+, plus macOS via Mac Catalyst.
- [SwiftSoup](https://github.com/scinfu/SwiftSoup) for AO3 HTML parsing
- [KeychainAccess](https://github.com/kishikawakatsumi/KeychainAccess) for credential storage
- Project generated by [xcodegen](https://github.com/yonaskolb/XcodeGen) — `project.yml` is the source of truth

## Development

Set up:
```bash
brew install xcodegen
cd apple
xcodegen generate
open Fanficly.xcodeproj
```

### Run locally in the simulator (no Xcode UI needed)

**One-time setup.** Point the command-line tools at full Xcode (not the
Command Line Tools shim — `simctl` only ships with full Xcode):
```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
xcode-select -p   # should print /Applications/Xcode.app/Contents/Developer
```

If you skip this you'll get `xcrun: error: unable to find utility "simctl"`.

**Build and run:**
```bash
xcrun simctl boot "iPhone 17"
open -a Simulator

xcodebuild \
  -project Fanficly.xcodeproj -scheme Fanficly \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO build

xcrun simctl install booted \
  build/Build/Products/Debug-iphonesimulator/Fanficly.app
xcrun simctl launch booted io.github.yennster.fanficly
```

Rebuild after edits with the `xcodebuild build` + `simctl install` lines
(the simulator stays booted). To swap to iPad, replace `iPhone 17` with
`iPad Pro 13-inch (M5)` in both places.

**One-shot without changing `xcode-select`** (if you can't sudo):
```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
# then run the four commands above as-is
```
`xcrun` honours `DEVELOPER_DIR`, so `xcrun simctl …` will resolve to the
binary inside Xcode.app.

### Running on a physical device (code signing)

The simulator needs no signing. To run on a device, put your Apple
Developer **Team ID** in `Signing.xcconfig` (the project reads
`DEVELOPMENT_TEAM` from there), then keep that local edit out of git:

```bash
echo 'DEVELOPMENT_TEAM = ABCDE12345' > Signing.xcconfig   # your team ID
git update-index --skip-worktree Signing.xcconfig          # don't commit it
xcodegen generate
```

Find your Team ID in Xcode ▸ Settings ▸ Accounts, or at
developer.apple.com ▸ Membership. Make sure that Apple ID is signed into
Xcode so automatic signing can create a provisioning profile.

### Tests

```bash
xcodebuild test \
  -project Fanficly.xcodeproj \
  -scheme Fanficly \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  CODE_SIGNING_ALLOWED=NO \
  -only-testing:FanficlyTests
```

`-only-testing:FanficlyUITests/ReaderLayoutTests` runs the reader's layout UI tests instead. They open a story in page-by-page and check what's drawn: full pages, the page footer on the bottom edge, and the two-page spread on wide screens. For the Mac, use `-destination 'platform=macOS,variant=Mac Catalyst'`, plus `MACOSX_DEPLOYMENT_TARGET=14.0` if your Mac runs an older macOS than the SDK. The Mac run drives the real app window, so leave the mouse alone until it finishes. Before it starts, macOS asks for an administrator password to allow UI automation.

## About AO3

AO3 has no public JSON API; Fanficly works by parsing the same HTML pages the AO3 website serves. We're respectful guests:

- Identify ourselves in `User-Agent` (`Fanficly/<version> (iOS; https://github.com/yennster/fanficly)`, `(macOS; …)` on the Mac)
- Rate-limit ourselves to ≤1 request/second
- Cache aggressively
- Never parallelize scrapes
- Use the official `/downloads/` EPUB endpoints — no need to re-render works ourselves

Fanficly is not affiliated with AO3 or the Organization for Transformative Works.

## Privacy

We collect nothing. The app talks directly to AO3 from your device. Your AO3 username and AO3's sign-in cookies live in the Keychain; your password is never stored. Reader profiles, last-read progress and reading days sync through your own iCloud, and the library backup does too if you turn it on. To erase everything, log out, clear the iCloud backup in Settings, then delete the app. See the [privacy policy](https://fanficly.app/privacy).

## Contributing

See the [roadmap](docs/ROADMAP.md) for what's planned (the Windows app's is [windows/ROADMAP.md](../windows/ROADMAP.md)). PRs welcome — read [CONTRIBUTING.md](CONTRIBUTING.md) first. Be kind, be patient with reviewers. See [CODE_OF_CONDUCT.md](../CODE_OF_CONDUCT.md).

## License

[PolyForm Noncommercial License 1.0.0](../LICENSE).
