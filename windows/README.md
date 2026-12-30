# Fanficly for Windows

An open-source, ad-free Windows reader for [Archive of Our Own](https://archiveofourown.org).

<img src="docs/screenshots/showcase.jpg" alt="Fanficly on a Windows desktop and tablet">

This is Fanficly for Windows: a native Windows app in C# on .NET 10 with WinUI 3 (Windows App SDK), compiled with Native AOT and shipped through the Microsoft Store as an MSIX bundle for x64 and ARM64. It runs on Windows 10 (version 2004, build 19041, and later) and Windows 11. The app lives in this folder, [`windows/`](./).

The iPhone, iPad and Mac app is in [`apple/`](../apple/README.md), on the same `main` branch; the [repository README](../README.md) covers both. Its Swift sources (`apple/Fanficly/`, `apple/FanficlyWidget/`, `apple/FanficlyShare/`, the Xcode project) are the reference implementation the Windows port follows; the Windows workflows don't build them.

| Home | Search results |
| --- | --- |
| <img src="docs/screenshots/desktop/01-home.png" alt="Fanficly's Search tab on a desktop window"> | <img src="docs/screenshots/desktop/02-search-results.png" alt="Search results for a tag and the word complete"> |
| **Reader** | **Library** |
| <img src="docs/screenshots/desktop/03-reader.png" alt="A story open in the reader"> | <img src="docs/screenshots/desktop/04-library.png" alt="The Library with reading progress on each story"> |

The same screens at a tablet size and in a narrow window are in [`docs/screenshots/tablet/`](docs/screenshots/tablet/) and [`docs/screenshots/compact/`](docs/screenshots/compact/): `01-home`, `02-search-results`, `03-reader`, `04-library`, `05-browse`, `05-browse-fandoms`, `06-recently-viewed`, `07-reader-settings`, `08-privacy`, `09-tts`, `10-popular`, `11-comments`, `12-bookmarks` and (desktop and tablet) `13-reader-spread`, the reader page by page.

_The screenshots come from the UI tests: `windows/tests/Fanficly.UITests/ScreenshotTests.cs` launches the app in demo mode (offline, all-ages sample content) and photographs each screen at a desktop (1600 × 1000), tablet (834 × 1112) and compact (420 × 880) window size. To regenerate them, see [Screenshots](#screenshots) below._

## Features

- **Search that does what you typed.** Keywords go straight to AO3's own search. As you type, live suggestions from AO3's tag list (fandoms, ships, characters, tropes) turn the words you're typing into exact tag filters with one click. Typing `complete`, `wip`, `rated explicit`, `m/m`, `under 10k` or `in spanish` makes a filter chip; everything else stays a keyword, so `teen wolf` means Teen Wolf. A Filters panel covers ratings, warnings, categories, length, language and sort, and `title:`, `by:`, `tag:"…"` and `-tag:"…"` give precise control. Recent and saved searches are one click away, and Search tips explains it all. Ctrl+F or F3 jumps back to the search box.
- **Browse by fandom, with AO3's full filter set.** All 10 AO3 media categories, each loading the complete live fandom list with work counts and instant search (and a curated list when AO3 can't be reached). A fandom's works filter exactly like on AO3: rating, warnings, category, completion, crossovers, word count, and relationships, characters and tags to include or exclude. Typed tags resolve to AO3's canonical names through its autocomplete, so `Hermione/Draco` finds `Hermione Granger/Draco Malfoy`. Save a filter once and run it from the Browse home.
- **Popular.** Popular fandoms, ships and characters, ranked from AO3's work counts (refreshed at most once a day, in the background), with a curated list whenever AO3 can't be reached. Pick one to see its works sorted by kudos.
- **Library.** Every saved story, filtered by All, Starred, Downloaded or Folders, searchable by title, author, tag or your own notes, and sorted by date saved, last read, last updated, title, author or length (pinned stories stay on top). Every started story shows a reading-progress bar and a "Finished" badge when you're done. Right-click (or Shift+F10) a story to star, pin, add a note and your own tags, file it in folders, download it for offline reading, share it or delete it. Custom folders have their own sorted, searchable lists, and Download All saves every story in a folder for offline reading, one at a time, with a progress banner you can cancel. Keys: Enter opens, Delete removes, F2 renames a folder, Ctrl+Shift+N makes one.
- **Follow, star and pin.** Save any story with one click, right from the results list. Followed works are checked for new chapters in the background, and a Windows notification tells you when one is posted. Click the notification to open the story, even when it starts the app.
- **Follow authors.** Follow an author from their works page and get a notification when they post a new work. The Authors tab keeps everyone you follow in one place.
- **Saved search alerts.** Right-click a saved search and choose Alert Me About New Fics: Fanficly checks it, newest posted first, and a Windows notification tells you when a new fic matches. Click it to open the fic, or the search's newest results when several arrived; the saved search shows how many are new. Up to 10 searches can have alerts on.
- **Recently Viewed.** The stories you've opened, newest first, with the same details as AO3 History: how far you've read, rating, words, reading time, chapters, kudos, the summary and a bookmark button. Remove one with Delete, several with Edit, or clear the list.
- **Comments and kudos.** Read a chapter's comment thread, with replies indented under the comment they answer. Signed in to AO3, post a comment of your own, or leave kudos from the work's options menu (once per work; the app remembers it).
- **AO3 account (optional).** Sign in to see your AO3 subscriptions (synced into the Subscriptions tab with your local follows), browse your AO3 bookmarks (private ones included), the works you marked for later and your AO3 reading history, bookmark works on AO3 with your own notes and tags, post comments and leave kudos. Your password goes only to AO3 and is never stored; your AO3 username and the session cookie are kept encrypted with Windows Data Protection, so only your Windows account can read them.
- **Reading stats and a yearly wrap-up.** The Stats tab totals the stories you've finished, time read, words read and your day streak, with top fandoms, ships, categories and authors for any week, month, year or all time. Share the wrap-up card, save it as an image or copy it. Everything is computed on your PC.
- **Widgets.** Six widgets for the Windows 11 Widgets board, each small or medium: Continue reading (your last story and how far you got), Reading Streak, Subscriptions, Folder Shortcuts, Saved Searches and Recommendation. Clicking one opens the story, folder or search it shows.
- **Jump list.** Right-click Fanficly on the taskbar or in Start for "Continue" with your last story, and shortcuts to Search, Library, Popular and Subscriptions.
- **Keep downloads current.** When a downloaded work in progress has new chapters on AO3, the end of the last saved chapter says so ("3 new chapters on AO3 · Update"), and the reader's More menu offers Update Download any time. One request saves the new chapters, and you stay where you were reading.
- **Share → Fanficly, drop or paste.** Share an AO3 work page from Edge, Chrome or any app that shares links, drag a work link onto Fanficly's window, or copy one and press Ctrl+V (outside a text box), and Fanficly fetches the work, saves it to your Library, downloads it for offline reading and opens it.
- **`fanficly://` links.** `fanficly://resume/<id>?chapter=<n>&paragraph=<m>`, `fanficly://import?url=<AO3 link>`, `fanficly://library?folder=<name>` and `fanficly://search?query=<text>`. Fanficly is single-instance: a second launch (a link, a notification, a widget, a jump-list entry) hands its request to the window that's already open.
- **Fanficly Cloud, if you want it.** Sign in under Settings → Fanficly Cloud (an emailed code, no password) and your library, notes, tags, folders, stars, reading places and reading time sync on their own with your iPhone, iPad, Mac, the web at cloud.fanficly.app and an AI assistant like Claude or ChatGPT. Chapter text stays on your PC, and without signing in Fanficly talks to no server but AO3. Fanficly Cloud+ bought on the web unlocks the app's colors here too.
- **Sync across devices, through a folder you already sync.** Without an account, Fanficly syncs through a folder you pick: OneDrive (the default), Google Drive, Dropbox, Box, iCloud Drive (with iCloud for Windows) or any other. Settings → Sync lists the ones installed on the PC. Your library (saved works, downloaded chapter text, your notes and tags, folders, reading positions, stats, saved searches and filters, and each device's reader settings) and your reader profiles, last-read story and streak are written there, and that service carries them to your other devices. The backup is the Apple app's format exactly, so a PC and an iPhone, iPad or Mac pointed at the same backup share one library. Backups merge with what's already there and restores only ever move things forward, so a device with less can never erase another's. Settings → Sync can also export the library as a file and import one, from another PC or an iPhone, iPad or Mac, with the same never-backwards merge.
- **Content and safety.** A 17+ confirmation on first launch, a "Filter mature & explicit works" switch (on by default), a list of works you've hidden from results, and blocked tags and authors.
- **Made for Windows.** A Windows 11 title bar and Mica backdrop (acrylic where Mica isn't available), the sidebar folding to icons and then to a menu button as the window narrows, light, dark or system app theme, an app color of your choice (Purple, Red, Blue, Green, Teal, Rose or Graphite) with a window icon to match (Purple is free; the rest, and a Cloud+ badge on the shared Stats card, come with Fanficly Cloud+, the optional paid plan of Fanficly Cloud, sold on the web), and high-contrast themes. Keyboard: Ctrl+1…9 for the tabs and Ctrl+, for Settings, Ctrl+Plus / Ctrl+Minus for the story's text size, Ctrl+Shift+Plus / Ctrl+Shift+Minus and Ctrl+0 to zoom the whole interface, F11 for full screen, Alt+Left, Esc or the mouse's back button to go back; Settings → Keyboard shortcuts lists them all. Xbox and other XInput controllers work too (D-pad to move, A to select, B to go back, LB / RB to switch tabs). Narrator reads every control, and the app announces what changes on screen.
- **Zero tracking.** No analytics, no crash reporters, no telemetry, no ads.

### The reader

- **Three reading modes.** Continuous scroll, swipe by chapter (one chapter per page, scrolling inside it), or page by page. In a window at least 700 pixels wide and clearly wider than tall (maximized, full screen, a tablet in landscape), page by page pairs pages into a two-page spread like an open book ("Pages on screen": one or two), with its own margins setting. Pages always fill the window to their last line, and resizing the window, changing the text or hiding the controls keeps the first words of the page you're on in place.
- **Turning pages, your way.** In page by page, Left / Right, Up / Down, Page Up / Page Down and Space (Shift+Space back) turn pages; in the scrolling modes they move a screenful (Up / Down scroll a little), and Left / Right change chapter in swipe by chapter. Bluetooth page turners and scroll remotes work the same way: the ones that pair as a keyboard send these keys, and the ones that pair as a mouse or touch device click, scroll and swipe. Remotes stuck in volume mode can turn pages too with the opt-in “Volume buttons turn pages” setting. Ctrl+Left / Ctrl+Right jump a chapter, and Home / End go to the start or end of the chapter. Click or tap the outer third of a page, swipe, flick a pen or turn the mouse wheel. Tapping the middle of the page hides or shows the reader's controls. On a controller, the triggers and D-pad turn pages and the bumpers change chapter. F11 or the full-screen button hides the sidebar, title bar and controls; Esc brings them back.
- **Typography.** Six themes (Match System, Light, Sepia, Dark, OLED Black, Dracula Navy), five font families (mapped to the closest fonts Windows ships: Sitka Text, Georgia, Segoe UI Variable, Arial Rounded where Office installed it, and Cascadia Mono), bold text, and text size, line spacing, paragraph spacing, character spacing and margins, as presets in the reader's Aa menu or as continuous sliders with a live preview in Settings → Theme & typography. Ctrl+Plus / Ctrl+Minus change the text size a point at a time from anywhere, and zooming the interface (Ctrl+Shift+Plus / Ctrl+Shift+Minus) leaves it alone.
- **Reader profiles.** Save complete typography setups as named profiles and switch, rename or delete them from the Aa menu or Settings. They sync through your sync folder, deleting one sticks across devices, and each device (iPhone, iPad, Mac, Windows) keeps its own active profile and settings.
- **Find in this work.** Find in the Aa menu (or Ctrl+F) searches every loaded chapter's text on your PC and lists the paragraphs that match, by chapter. Pick one (or press Enter for the first) and the reader goes there in any reading mode, makes it your place and highlights the paragraph for a moment. Case, accents and curly quotes don't matter.
- **Listen.** Any chapter read aloud with the voices built into Windows, entirely on your PC (Listen in the Aa menu, or Ctrl+L). The spoken paragraph is highlighted and kept in view, a bar at the bottom has play / pause, previous and next paragraph, a chapter picker, a speed from 0.5× to 2× and a sleep timer (15, 30 or 60 minutes, or the end of the chapter, pausing between paragraphs), and narration moves on to the next chapter by itself, and keeps going with the window minimized. Your keyboard's media keys, headset buttons and Windows' media flyout control it too. Voice and default speaking rate are in Settings → Theme & typography, with a spoken sample.
- **Story images (opt-in).** "Show images in stories" (off by default) shows authors' embedded artwork inline, in fixed-height slots so a slow image can never move your place. While "Filter mature & explicit works" is on, Mature and Explicit works stay text-only. Images load from the author's image host when you read and are never saved with a download.
- **Resume where you left off.** Your position is saved down to the paragraph and restored when you reopen a story, in any reading mode. Reading to the last line counts as finished. The Continue reading widget and the jump list's "Continue" open the story where you were, and never move your saved place backwards.
- **Work page.** Full work metadata (rating, warnings, categories and stats, with fandoms, relationships, characters and tags behind "Tags & relationships"; each tag opens its works), the author's byline opening their works, a Save to Library button, and an options menu for comments, kudos (signed in), share and export, downloading for offline reading, subscribing on AO3 (signed in), reporting the work to AO3 and hiding it.
- **Add EPUBs.** The Library's + Add EPUBs menu (or "Open with → Fanficly" in File Explorer) adds EPUB files to the Library to read offline in the reader. Add Folder of EPUBs, or dropping a folder on the window, adds every EPUB in it and its subfolders at once. An AO3 download keeps its tags, stats and AO3 link (it fills in the same Library entry a download would); any other e-book gets its own entry.
- **Export in any format.** Share the work as EPUB, MOBI, AZW3, PDF or HTML through Windows' Share sheet, or save a copy anywhere with "Save a copy as".
- **Keep screen awake** while reading (on by default in Settings); it lets the display sleep while Listen plays.

## Tech

- C# on .NET 10 (the SDK version is pinned in [`windows/global.json`](global.json)), with nullable reference types on.
- WinUI 3 through the [Windows App SDK](https://github.com/microsoft/WindowsAppSDK). The UI is built in C#, not XAML markup, so the whole app compiles and type-checks on any OS.
- Native AOT in Release builds: machine code, no JIT, fast cold start. The code avoids reflection-based JSON and other trimming hazards.
- MSIX packaging: one Store bundle with x64 and ARM64.
- [AngleSharp](https://anglesharp.github.io/) parses AO3's HTML; [Microsoft.Data.Sqlite](https://learn.microsoft.com/dotnet/standard/data/sqlite/) holds the library database.
- [xUnit](https://xunit.net/) for unit tests, [FlaUI](https://github.com/FlaUI/FlaUI) for UI automation tests.
- Package versions are pinned centrally in [`windows/Directory.Packages.props`](Directory.Packages.props). There are no other dependencies.

The solution is [`windows/Fanficly.Windows.slnx`](Fanficly.Windows.slnx):

| Project | What it is |
| --- | --- |
| `src/Fanficly.Core` | Everything that isn't UI, platform-neutral (`net10.0`): the AO3 client and HTML parsers, search syntax, the library database, sync merging, stats, widgets' data, and the reader's layout logic. |
| `src/Fanficly.App` | The WinUI app (`Fanficly.exe`): the window, the screens, and the Windows integrations (notifications, widgets, the background task, the jump list, the Share target, controllers). |
| `tests/Fanficly.Core.Tests` | Unit tests for Core. Fixture-based, no network; they run on Windows, Linux and macOS. |
| `tests/Fanficly.UITests` | UI automation tests that drive the built app in demo mode. Windows only. |

## Development

You need the .NET 10 SDK. Everything below runs from the `windows/` folder.

### Build and test on any OS

```bash
cd windows
dotnet test tests/Fanficly.Core.Tests          # the unit tests
dotnet build src/Fanficly.App -p:Platform=x64  # compiles the app (Platform=ARM64 for Arm)
```

The app compiles on Linux and macOS too (`EnableWindowsTargeting` in `Directory.Build.props`), so you can check a change there. Packaging (MakePri and MSIX) is switched off off Windows, and running the app or its UI tests needs Windows.

### Run it on Windows

Build an unpackaged, self-contained copy and start it:

```powershell
cd windows
dotnet build src/Fanficly.App -c Debug -p:Platform=x64 -p:WindowsPackageType=None `
  -p:WindowsAppSDKSelfContained=true -p:RuntimeIdentifier=win-x64 -o ../artifacts/app-x64
../artifacts/app-x64/Fanficly.exe -demoMode
```

- `-demoMode` runs fully offline with a curated, all-ages demo catalogue and in-memory storage, so nothing on your PC changes. It's what the UI tests and screenshots use.
- Without it, the app talks to AO3 and keeps its data in `%LOCALAPPDATA%\Fanficly` (an installed MSIX uses its own package folder instead).
- `-tab <name>` opens a tab at launch (`search`, `browse`, `popular`, `library`, `recentlyViewed`, `authors`, `bookmarks`, `markedForLater`, `ao3History`, `subscriptions`, `stats`, `settings`).
- With `-demoMode`, `-set key=value` presets a setting for that run (for example `-set reader.mode.windows=pageByPage`), and `-demoLongChapters` makes the demo chapters long enough for full pages mid-chapter. The UI tests use both.
- `-iconGallery` opens a page showing every icon the app uses, to spot one missing from the installed icon font.

Some integrations come from the MSIX manifest (`windows/src/Fanficly.App/Package.appxmanifest`) and need package identity, so they only work from an installed package: the Widgets board, the background refresh task, the Share target, the `fanficly://` protocol and the Store rating dialog. Visual Studio (with the WinUI application development workload) can deploy the packaged app for debugging.

### The Store package

CI builds the Store upload with MSBuild on Windows, in Release (Native AOT), for both architectures at once:

```powershell
cd windows
msbuild src/Fanficly.App/Fanficly.App.csproj /t:Restore /p:Configuration=Release
msbuild src/Fanficly.App/Fanficly.App.csproj /p:Configuration=Release /p:Platform=x64 `
  /p:AppxBundle=Always "/p:AppxBundlePlatforms=x64|arm64" /p:UapAppxPackageBuildMode=StoreUpload `
  "/p:AppxPackageDir=$PWD\..\artifacts\AppPackages\" /p:GenerateAppxPackageOnBuild=true /p:AppxPackageSigningEnabled=false
```

That needs Visual Studio's MSBuild with the **WinUI application development** and **Desktop development with C++** workloads (the C++ tools are needed for Native AOT). Publishing to the Microsoft Store, the listing text in `windows/store/`, versioning and release tags are in [MICROSOFT_STORE.md](MICROSOFT_STORE.md).

### UI tests

`tests/Fanficly.UITests` launches the built app in demo mode and drives it through UI Automation. `SmokeTests` check that every tab opens from its shortcut in a laptop-sized and a narrow window, the sidebar works, back returns to the tab's root, zoom and full-screen keys, a second launch is handed to the running window, and a `fanficly://search` link opens Search. `ReaderLayoutTests` open a long demo story in page by page and check what's drawn: the page footer sits on the bottom edge, each page's text ends just above it and never under it, minimizing the window, a dialog and hiding the controls leave the page in place (and hiding them fills the freed room with text), and a wider window shows a two-page spread exactly when the spread rule says so.

```powershell
cd windows
dotnet build tests/Fanficly.UITests
dotnet test tests/Fanficly.UITests --no-build --filter "FullyQualifiedName~SmokeTests"
dotnet test tests/Fanficly.UITests --no-build --filter "FullyQualifiedName~ReaderLayoutTests"
```

The tests use the app at `windows/artifacts/app-x64/Fanficly.exe` (the build above), or the one named by the `FANFICLY_EXE` environment variable. They move and click the real window, so leave the mouse and keyboard alone while they run.

### Screenshots

`ScreenshotTests` walks the demo app through the same screens as the Apple app's screenshot tests and saves each one at the desktop, tablet and compact sizes. It writes to the folder in `FANFICLY_SCREENSHOTS`, one subfolder per size. To capture them on your own PC, straight into this README's folder:

```powershell
cd windows
$env:FANFICLY_SCREENSHOTS = (Resolve-Path docs/screenshots).Path   # create the folder first
dotnet test tests/Fanficly.UITests --no-build --filter "FullyQualifiedName~ScreenshotTests"
```

The test fails if any screen couldn't be reached, so a stale picture can't slip through. CI runs it on every Windows push and pull request and uploads the pictures as the `ui-screenshots` artifact, along with an `icons/` gallery (from `-iconGallery`) and the reader layout tests' `reader-layout/` steps.

The usual way to refresh the committed pictures is the **Windows screenshots** workflow ([`.github/workflows/windows-screenshots.yml`](../.github/workflows/windows-screenshots.yml)): push a commit to `main` with `[screenshots]` in its message, or run it from the Actions tab. It captures every screen at the three sizes and commits them to `windows/docs/screenshots/{desktop,tablet,compact}/`. It also captures the app at 4K and builds the Microsoft Store art from those captures with `windows/scripts/make_store_art.py`: ten 3840 × 2160 listing screenshots with captions in `windows/store/screenshots/en-us/`, the hero, box and poster images in `windows/store/images/en-us/`, and `windows/docs/screenshots/showcase.jpg`. See "Screenshots and Store art" in [MICROSOFT_STORE.md](MICROSOFT_STORE.md#screenshots-and-store-art).

### CI

[`.github/workflows/windows-ci.yml`](../.github/workflows/windows-ci.yml) runs on pull requests and pushes to `main` that touch `windows/` or the Windows workflows:

- **Core tests**: `dotnet test` on Windows.
- **App**: builds the app for x64 and ARM64; the x64 build is launched in demo mode and photographed (the `launch-screenshot` artifact).
- **UI tests and screenshots**: the smoke tests, the screenshot tests, then the reader layout tests, on a 1920 × 1200 display.
- **MSIX bundle**: the Release (Native AOT) x64 + ARM64 Store upload, as the `msix-bundle` artifact.

[`.github/workflows/windows-screenshots.yml`](../.github/workflows/windows-screenshots.yml) is started by hand and commits fresh screenshots (see [Screenshots](#screenshots)). Store releases are [`.github/workflows/windows-store.yml`](../.github/workflows/windows-store.yml), started by a `windows-vX.Y.Z` tag; see [MICROSOFT_STORE.md](MICROSOFT_STORE.md). The Apple workflow (`ci.yml`) runs only for `apple/**`.

## About AO3

AO3 has no public JSON API; Fanficly works by reading the same HTML pages the AO3 website serves. We're respectful guests:

- Identify ourselves in `User-Agent` (`Fanficly/<version> (Windows; https://github.com/yennster/fanficly)`)
- Rate-limit ourselves to at most 1 request a second, and never send requests in parallel
- Cache what we can (popular lists for a day, tag lookups for the session)
- Retry only safe reads, never a login, comment, kudos or subscribe
- Use the official `/downloads/` EPUB endpoints rather than re-rendering works

Fanficly is not affiliated with AO3 or the Organization for Transformative Works.

## Privacy

We collect nothing. The app talks directly to AO3 from your PC. If you sign in, your AO3 username and session cookie are encrypted with Windows Data Protection for your Windows account; your password is never stored. Uninstalling the app erases everything it stored on your PC; a backup in your sync folder stays until you delete it. See the [privacy policy](https://fanficly.app/privacy/windows) and [accessibility](https://fanficly.app/accessibility/windows).

## Contributing

See the [roadmap](ROADMAP.md) for what's planned on Windows. PRs welcome: read [CONTRIBUTING.md](CONTRIBUTING.md) first, and [AGENTS.md](AGENTS.md) for how the code is put together. Be kind, be patient with reviewers. See [CODE_OF_CONDUCT.md](../CODE_OF_CONDUCT.md).

## License

[PolyForm Noncommercial License 1.0.0](../LICENSE).
