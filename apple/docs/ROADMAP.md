# Fanficly roadmap

Last reviewed: 2026-10-10, at 1.10.0 (build 31). Written from the code, not from wishes: every item below names the files it touches and what already exists.

This is the iPhone, iPad and Mac backlog; the Windows app's is [`windows/ROADMAP.md`](../../windows/ROADMAP.md) (IDs from RM-101). Agents: read [Autonomous roadmap work](../AGENTS.md#autonomous-roadmap-work) in AGENTS.md before picking anything. Humans: reorder, add and strike items freely. This file is the backlog. Each item is also mirrored as a GitHub issue titled `RM-nnn: …` (#37–#56, and RM-021 onward as added) for discussion; if they disagree, this file wins. Claims are PRs, never issue assignments.

## Where the app is

Fanficly is a mature, local-first AO3 reader: search with typeahead and filters, Browse and Popular, a three-mode reader (continuous, chapter, page-by-page with a two-page spread), reader profiles, on-device TTS, a library with folders and sorting, local follows with background polling, reading stats, a last-read widget, iCloud backup merge, a Safari share extension, and iPhone, iPad, Mac Catalyst and iPhone Duo layouts. About 240 unit tests, plus reader layout UI tests in CI.

What's thin or missing, from reading the code:

- **Series.** Only the search parser and subscriptions know the word; there's no series page, no "part 2 of 5" in the reader, no next-in-series.
- **Per-work memory.** No notes, no personal tags. Only one block mechanism: hiding a single work (`HiddenWork`). No tag or author blocklist.
- **AO3 account actions.** Login, subscribe, bookmarks (read-only) and comments exist. Kudos, creating a bookmark, Marked for Later and history do not.
- **Comments** are work-level, first page only (a documented follow-up in AGENTS.md).
- **Offline.** Downloads are one work at a time. There's no bulk download for a folder or the followed list.
- **System integration.** Six home-screen widgets exist (last read, streak, subscriptions, folders, saved searches, recommendations) plus lock-screen families on iPhone and iPad (RM-004). Every library work is in Core Spotlight and a tapped result opens it, and a "Continue Reading" App Shortcut reopens the last story (RM-016). The saved-search widget's `fanficly://search?query=` route carries filter JSON the consumer can't read (documented limitation in AGENTS.md).
- **iPhone Duo.** Vertical toolbars need `Label` items, and the ellipsis symbol clashes with the system overflow menu (AGENTS.md "Not done yet").
- **Localization.** English only.

## Principles every item must respect

1. **Privacy posture.** Nothing leaves the device except requests to AO3 and the user's own iCloud. No analytics, no SDKs, no off-device AI.
2. **Good guest to AO3.** Everything goes through `AO3Client` and its 1 req/sec throttle. New features add as few requests as possible, never parallelize scrapes, and never retry a POST.
3. **Never guess in search.** See "Search never silently reinterprets words".
4. **Forward-only sync.** New persisted fields obey the restore rules (newer wins, OR for flags, never regress).
5. **Plain, calm UI.** VoiceOver labels on every icon-only control; no new nav-bar clutter in the reader.

## Non-goals

Servers or accounts of our own, ads, telemetry, a "trending" feed we'd have to scrape heavily, posting or editing works, off-device recommendation, images on by default, and auto-hiding reader chrome (tried twice, left alone).

## How items are written

Each item is a heading `### RM-nnn — Title` followed by a `Status:` line the tooling reads. IDs are permanent: never renumber, never reuse. New ideas get the next free number.

- **Status:** `open` (free to claim), `claimed` (an open PR or `roadmap/RM-nnn-*` branch exists; the PR is the claim, not this file), `parked` (built, but held back from release by the maintainer; not free to claim), or `done`.
- **Size:** `S` is about one file plus tests, `M` is a few files plus tests. Anything bigger must be split into new `S`/`M` items before it's started.
- **Validation:** `unit` = fully provable by XCTest on a Mac or in CI. `mac` = also needs a person to look at it in a simulator, so say so in the PR. Agents on a Linux orb can't compile Swift, so every item is validated by CI on the PR.

---

## Now (1.11, small and self-contained)

### RM-001 — Parser fixture hardening
- **Status:** done · **Size:** S · **Validation:** unit
- **Why:** Scraping is the app's only data source. `SubscriptionsParser` already fails closed (login page → `unauthorized`, no list and no shell → `parseFailed`); the other parsers silently return empty arrays on markup drift.
- **Scope:** Give `SearchResultsParser`, `WorkPageParser`, `MediaCategoryParser` and `WorkFiltersParser` the same treatment: a login or error page throws `AO3Error.unauthorized` or `parseFailed` rather than returning `[]`, and callers that would delete or overwrite data on an empty result keep skipping on a throw. Genuine zero-result pages (AO3's "No results found") must still return `[]`.
- **Done when:** each parser has tests for a genuine empty page, a login page and a garbage page; no caller regresses (search shows an error, not "No results", for a login page).
- **Touches:** `Networking/HTMLParsers/*`, `FanficlyTests/*ParserTests.swift`.

### RM-002 — "Read" and "In Library" badges on result rows
- **Status:** done · **Size:** S · **Validation:** unit + mac
- **Why:** Search and Browse can't tell you what you've already read or saved.
- **Scope:** `WorkRow` shows a small badge ("In Library", "Finished", or a percent) using the existing `Work` and `ReadingProgress` rows. Compute the lookup once per result page as a `[Int: Badge]` from one fetch, not one fetch per row. Put the pure mapping in a testable function.
- **Done when:** mapping tests cover saved, started, finished and unknown works; VoiceOver reads the badge as part of the row (`.accessibilityElement(children: .combine)` is only safe if the row holds no `Link` or button — it holds the bookmark button, so label the badge instead).
- **Touches:** `Search/SearchView.swift` (`WorkRow`), `Library/WorkPersistence.swift`.

### RM-003 — Reading-time estimate
- **Status:** done · **Size:** S · **Validation:** unit
- **Why:** Word counts alone are hard to judge. `ReadingStat` already records real active seconds and words read, so a personal words-per-minute exists.
- **Scope:** A pure `ReadingSpeed` helper: personal WPM from `ReadingStat` (clamped to 120–600, falling back to 250 until there are ≥ 3 finished works), and a formatted "~45 min" string. Show it in `WorkRow` and `WorkHeaderMetadata` next to the word count.
- **Done when:** tests cover the fallback, clamping, and formatting at 0, < 1 min, minutes, and hours. No new persisted data.
- **Touches:** `Reader/WorkHeaderMetadata.swift`, `Search/SearchView.swift`, new helper in `Reader/ReadingProgressStore.swift` (don't add a file).

### RM-004 — Lock-screen widget for last read
- **Status:** done · **Size:** S · **Validation:** mac
- **Why:** None of the six widgets support the lock screen.
- **Scope:** Add `accessoryRectangular` and `accessoryCircular` families to `FanficlyWidget` showing title and progress, using the same `WidgetProgressStore` data and resume URL. No new data path.
- **Done when:** previews exist for both families; the tap target is the existing `fanficly://resume/…` URL; the widget target still builds. State in the PR that it needs a look on a device or simulator.
- **Touches:** `FanficlyWidget/FanficlyWidget.swift`.
- **Parity exception:** iPhone, iPhone Duo and iPad only. The Mac has no lock screen, so the accessory families never show there. Windows has no lock-screen family of its own; its small "Continue reading" Widgets-board widget is the nearest equivalent (see `windows/ROADMAP.md`).

### RM-020 — Make the saved-search widget route work
- **Status:** done · **Size:** S · **Validation:** unit
- **Why:** AGENTS.md ("Other widgets and shortcut routes") documents that the saved-search widget puts saved-filter JSON in `fanficly://search?query=`, but `SearchView.consumePendingQuery` expects prompt syntax, so tapping a saved search doesn't run it.
- **Scope:** Have the widget write `AO3SearchFilters.promptText()` (the `key:value` rendering `SearchSyntax.parse` reads back exactly) instead of JSON, or decode JSON explicitly in the consumer; pick one and document the contract. Old widget URLs must not crash the consumer.
- **Done when:** a round-trip test (saved filters → URL → pending query → parsed filters equal), plus a test that a legacy JSON query degrades to a plain keyword search. Update the "Current limitation" note in AGENTS.md.
- **Touches:** `FanficlyWidget/FanficlyWidget.swift`, `WidgetDataStore.swift`, `Search/SearchView.swift`.

### RM-005 — Duo-ready toolbar labels
- **Status:** done · **Size:** M · **Validation:** mac
- **Why:** With the 27.1 SDK toolbars go vertical on the iPhone Duo and want a title plus symbol. The Duo ships Oct 23 2026.
- **Scope:** Convert the reader's toolbar items (chapters, Aa, minimize, export, options) from `Image` to `Label`, with `.labelStyle(.iconOnly)` where the bar is horizontal. Replace the `ellipsis.circle` options symbol with a non-ellipsis one so it stops clashing with the system overflow. Keep the parent to ≤ 2 items.
- **Done when:** `ReaderLayoutTests` pass on iPhone and iPad; the PR attaches the reader-layout screenshots artifact and says the Duo pose was not checked unless someone ran it.
- **Touches:** `Reader/ReaderView.swift`, `Search/SearchView.swift` (`WorkDetailView`), `Library/SavedWorkReader.swift`.

### RM-022 — Back up and restore followed authors (iPhone, iPad, Mac)
- **Status:** open · **Size:** S · **Validation:** unit
- **Why:** `iCloudSyncManager` backs up works, folders, subscriptions, progress, stats and more, but not `FollowedAuthor`, so followed authors are lost on a new device or a reinstall. The maintainer asked (2026-10-18) for followed authors to sync on every platform. The Windows app is getting the same change in its own library backup, and both apps read the same backup file, so they must agree on the format.
- **Scope:** Add an optional `followedAuthors: [FollowedAuthorBackup]?` to `LibraryBackup` (optional, so older backups and the other app's older builds still decode). Each entry: `username`, `displayName`, `followedAt`, `knownWorkIds`, `lastCheckedAt`. Use exactly the field names and JSON keys the Windows app uses (check its `Sync/LibraryBackup.cs` first; if Windows hasn't shipped yet, agree the names in that PR). Merge in `mergedBackup` by case-insensitive `username`: union of entries, `knownWorkIds` unioned (so a restored follow never re-alerts for works either device already knew), earliest `followedAt`, latest `lastCheckedAt`. Restore is forward-only like everything else: add missing follows, union `knownWorkIds`, never remove a local follow (deletions don't propagate, as for works).
- **Done when:** `PersistenceTests` cover backup → restore of a followed author on a second simulated device (`overrideBackupURL`), the `knownWorkIds` union (no duplicate alerts after restore), an older backup without the field still restoring, and the two-device merge keeping both sides' follows. The "Storage map" note in AGENTS.md that `FollowedAuthor` isn't serialized is updated.
- **Touches:** `Library/iCloudSyncManager.swift`, `FanficlyTests/PersistenceTests.swift`, `AGENTS.md`.

## Next (1.12)

### RM-006 — Tag and author blocklist
- **Status:** done · **Size:** M · **Validation:** unit
- **Why:** The only block today is one work at a time (`HiddenWork`).
- **Scope:** A local blocklist of tags and author usernames, applied in `ContentFilter.apply` alongside hidden works and the Mature filter. Add it from a work's tag chip or byline and manage it in Settings → Content. New `@Model` `BlockedTerm` (kind, value, createdAt) registered in `FanficlyApp.sharedModelContainer` and the `PersistenceTests` schema, included in the iCloud backup as a union (deletions don't propagate, like the rest).
- **Done when:** filter tests cover tag match (case-insensitive, AO3 canonical names), author match, no match, and an empty list; backup merge test shows two devices union their lists. A blocked tag never hides a work the user opened on purpose (direct links, library).
- **Touches:** `Settings/ContentFilter.swift`, `Models/Work.swift`, `Library/iCloudSyncManager.swift`, `Settings/SettingsView.swift`.

### RM-007 — Series page and "next in series"
- **Status:** done · **Size:** M · **Validation:** unit
- **Why:** Series are how many readers move between stories, and Fanficly can't follow one.
- **Scope:** A `SeriesParser` for `/series/<id>` (title, author, works in order) and `AO3Endpoints.series`; `AO3Client.fetchSeries` through the throttle; a `SeriesView` reached from a series link in the work header. Parse "Part N of <series>" from the work page's `dd.series` into `AO3WorkMetadata` (optional fields, so saved data and backups still decode).
- **Done when:** parser tests with inline HTML (series with 1 work, several, a work in two series, a deleted entry); endpoint test; `MockAO3Client` and `DemoAO3Client` implement the new method. Put `SeriesView` in an existing file.
- **Touches:** `Networking/*`, `Networking/HTMLParsers/`, `Reader/WorkHeaderMetadata.swift`, `Browse/BrowseView.swift`.

### RM-008 — Per-chapter comments
- **Status:** done · **Size:** M · **Validation:** unit
- **Why:** AGENTS.md lists this as a known follow-up: on multi-chapter works, comments are work-level and first-page only. `fetchComments`/`postComment` already take a `chapterId`.
- **Scope:** Resolve the current chapter's AO3 chapter id (already scraped as `div.chapter[id^=chapter-]`) and pass it through `CommentsView`; add "Load more" for comment pagination (`page=`). Comment posting stays a single non-retried POST.
- **Done when:** parser/endpoint tests for the chapter-scoped URL and page parameter; `CommentsView` still works for one-shot works with no chapter id.
- **Touches:** `Search/SearchView.swift` (`CommentsView`), `Networking/AO3Endpoints.swift`, `Networking/AO3Client.swift`.

### RM-009 — Notes and personal tags on library works
- **Status:** done · **Size:** M · **Validation:** unit
- **Why:** AO3 tags describe the story; readers also want "for a bad day" or "reread at Christmas".
- **Scope:** Optional `note: String?` and `personalTags: [String]` fields on `Work` (additive schema; defaults keep migration automatic). Edit them from the Library row's context menu; Library search matches them. Back up and restore with forward-only semantics: a non-empty value never gets overwritten by an empty one, and when both sides differ, local wins.
- **Done when:** persistence tests, backup merge tests (old backup without the fields decodes), library search test.
- **Touches:** `Models/Work.swift`, `Library/LibraryView.swift`, `Library/iCloudSyncManager.swift`.

### RM-010 — Bulk download for a folder
- **Status:** done · **Size:** M · **Validation:** unit
- **Why:** Offline reading before a flight means tapping download on each work.
- **Scope:** "Download all" on a custom folder, reusing the sequential, cancellable queue pattern from `RestoreDownloadCenter` (candidates: works with no `WorkPersistence.epubURL`). Progress banner, cancel keeps what finished. The 1 req/sec throttle paces it; no parallelism.
- **Done when:** the candidate selection and progress bookkeeping are pure and tested; cancelling mid-run keeps finished downloads.
- **Touches:** `Library/RestoreDownloadCenter.swift`, `Library/LibraryView.swift`.

### RM-011 — Yearly reading goal
- **Status:** done · **Size:** S · **Validation:** unit
- **Why:** The Stats tab reports; it doesn't invite.
- **Scope:** An optional goal (stories finished this year) stored in `@AppStorage`, shown as a progress ring on the Stats tab and in the wrap card. Pure progress/pace function in `ReadingStatsAggregator` ("on pace", "3 ahead").
- **Done when:** tests for pace at year start, mid-year, past the goal, and a zero goal (hidden). The setting is per-device and not synced, so there's no sync risk.
- **Touches:** `Library/LibraryView.swift` (`StatsView`, `WrapShareCard`), `Reader/ReadingProgressStore.swift`.

### RM-012 — Library export and import as a file
- **Status:** done · **Size:** S · **Validation:** unit
- **Why:** iCloud backup is opt-in and tied to one Apple ID; a plain file is a safe fallback and a way to move between accounts.
- **Scope:** Reuse the backup encoder: "Export library file…" writes the JSON to the share sheet; "Import…" runs it through the existing forward-only restore merge. No new merge rules.
- **Done when:** a round-trip test (export → restore into an empty in-memory container) and a test that importing an older file never moves progress backwards.
- **Touches:** `Library/iCloudSyncManager.swift`, `Settings/SettingsView.swift`.

### RM-023 — Marked for Later section (iPhone, iPad, Mac)
- **Status:** done · **Size:** M · **Validation:** unit + mac
- **Why:** On the AO3 website a logged-in reader has a Marked for Later list (works saved with "Mark for Later" to read next). The app has no way to see it. The maintainer asked (2026-10-18) for a Marked for Later section in every version of the app; the Windows app gets the same section as RM-112 on the `windows` branch, so the two should match in name and behavior.
- **Scope:** A login-gated "Marked for Later" sidebar tab that lists `/users/<name>/readings?show=to-read`, built like the Bookmarks tab: a paginated `AO3Client.fetchMarkedForLater(username:page:)` (new endpoint builder next to `userBookmarks`) that reuses `SearchResultsParser` with the readings page's blurb selector, a live-fetched list with infinite scroll, `ContentFilter.apply` on the rows, and rows that open the live `WorkDetailView`. Add the tab per "Add a new sidebar tab" in AGENTS.md (enum case with raw value `markedForLater`, which `app.selectedTabRaw` shares with Windows; title + symbol; a Go menu item), placed after Bookmarks. ⌘1–⌘9 are all taken, so the Go menu item gets no ⌘-number shortcut and existing shortcuts are not renumbered; Windows' RM-112 does the same. Put the view in an existing file (`SubscriptionsView.swift`, beside `BookmarksView`) so no `.xcodeproj` regeneration is needed. Read-only: adding or removing a mark is a later item.
- **Open question:** confirm the readings page's markup (blurb class, where the work id lives) from a real saved page before writing the fixture; don't guess it.
- **Done when:** parser tests on a real-page fixture (works listed, empty list, login page fails closed), endpoint tests for the URL and pagination, `MockAO3Client`/`DemoAO3Client`/`StubAO3Client` support, and the PR lists what to check on a device: the tab logged out (sign-in prompt) and logged in, on iPhone, iPad and the Mac.
- **Touches:** `Networking/AO3Endpoints.swift`, `Networking/AO3Client.swift`, `Networking/DemoAO3Client.swift`, `Subscriptions/SubscriptionsView.swift`, `RootView.swift`, `FanficlyApp.swift`, `FanficlyTests/` (incl. `StubAO3Client.swift`).

### RM-027 — Download count and saved-reader error wording (Windows #205 parity)
- **Status:** open · **Size:** S · **Validation:** unit
- **Why:** Windows fixed these in #205 (PR #396). The restore and folder download banner reads "Downloaded 1 stories", and a bookmarked work that fails to load in `SavedWorkReader` always says to connect to the internet, dropping the real reason (rate limited, signed out, AO3 down). Errors themselves already stay up on Apple, since they're alerts that wait for OK.
- **Scope:** `RestoreDownloadCenter.DownloadProgress`'s finished title and announcement say "1 story" / "N stories"; `SavedWorkReader.load()` leads with the error's message, then how to save the work offline, as `WorkDetailView` does.
- **Done when:** a test of the singular and plural wording.
- **Touches:** `Library/RestoreDownloadCenter.swift`, `Library/SavedWorkReader.swift`, `FanficlyTests/`.

### RM-028 — Say when the AO3 sign-in couldn't be saved (Windows #210 parity)
- **Status:** open · **Size:** S · **Validation:** unit
- **Why:** Windows fixed this in #210. On Apple, `CredentialStore.setUsername` and `saveCookies` drop Keychain errors (`try?`). Cookie saves already run again on every cookie change, so a failed one heals itself, but a failed username write is never retried: the reader stays signed in for the run and is signed out at the next launch without a word. The synced-settings half of #210 doesn't apply: `NSUbiquitousKeyValueStore` resolves its own conflicts and doesn't hand back a stale value over one just set.
- **Scope:** `CredentialStore` notes a failed username or cookie write, keeps the username for the run and writes it again with the next cookie save; `AuthState` exposes it, and Settings' account row says "You're signed in for this session only" until a write gets through, as Windows does.
- **Done when:** tests with a failing `LoginNameStore`/`CookieVault`: a failed username write is retried with the next cookie save, and sign-out clears the state.
- **Touches:** `Auth/Credentials.swift`, `Settings/SettingsView.swift`, `FanficlyTests/`.

## Later (needs design, or a person at a Mac)

### RM-013 — Leave kudos
- **Status:** done · **Size:** M · **Validation:** unit + mac
- **Scope:** A POST to `/kudos` with the scraped token, from the work's options menu, login-gated, once per work and remembered locally so it doesn't invite a double-tap. Same CSRF flow as comments. Never retried.
- **Open question:** AO3 returns guest-kudos differently from logged-in kudos; confirm against the live site by hand before shipping.

### RM-014 — Create and edit AO3 bookmarks
- **Status:** done · **Size:** M · **Validation:** unit + mac
- **Scope:** The Bookmarks tab is read-only today. Add "Bookmark on AO3" (with notes, tags, rec, private) as a POST to `/works/<id>/bookmarks`. Needs the form scraped for field names; must be tested against the live site by hand.

### RM-015 — Reading history import
- **Status:** done · **Size:** M · **Validation:** unit
- **Scope:** Login-gated list of `/users/<name>/readings` (AO3's history), parsed like the bookmarks page (reuse `SearchResultsParser` with a blurb selector). Read-only first. The Marked for Later list moved to RM-023; build on its fetch and parser.

### RM-016 — Open Spotlight results, and App Shortcuts
- **Status:** done · **Size:** M · **Validation:** mac
- **Scope:** Handle `CSSearchableItemActionType` (`work-<id>` identifiers from `WorkPersistence.indexWork`) by routing through the existing resume route; index every saved library work, not only followed ones (deindex on delete); add a "Continue reading" App Shortcut. Index data stays on-device.

### RM-017 — Localization groundwork
- **Status:** done · **Size:** M (the groundwork only) · **Validation:** mac
- **Scope:** Move user-facing strings to a String Catalog, one screen family per PR. Do not translate yet. AO3 tag and category names stay in AO3's exact English forms.

### RM-018 — Split the big view files
- **Status:** done · **Size:** M · **Validation:** unit
- **Why:** `SearchView.swift` holds search, `WorkDetailView` and `CommentsView`.
- **Scope:** Move types verbatim to their own files. This needs `xcodegen generate` and a committed `.xcodeproj`, which is why it isn't done in passing. Do it as the only change in the PR, with no behavior edits.

### RM-019 — Accessibility audit of non-reader screens
- **Status:** done · **Size:** S per screen · **Validation:** mac
- **Scope:** Walk Library, Stats, Subscriptions and Settings at the largest Dynamic Type size and with VoiceOver; fix truncation and unlabeled controls; add a UI test that asserts labels on a screen's icon-only buttons. One screen per PR.

### RM-021 — Shift-⌘ +/− to change the Mac UI size
- **Status:** done · **Size:** S · **Validation:** unit + mac
- **Platforms:** built for the Mac, where the commands show in the View menu. iPhone and iPad aren't a target (no window to zoom on iPhone, no Mac-style menu bar on either), but the same keys work there harmlessly with a hardware keyboard. Windows does the same in its own PRs.
- **Why:** Global UI zoom (`app.zoomScale` in `RootView`) is bound to hidden buttons for ⌘+, ⌘=, ⌘− and ⌘0 only. The request is to also change the interface size with ⇧⌘+ / ⇧⌘− (and ⇧⌘= for keyboards where + needs no shift), and to make the shortcuts discoverable.
- **Scope:** Add the Shift-⌘ bindings to the existing zoom in/out actions (no second zoom mechanism, same step and min/max clamp). Move the zoom commands into a "View" `CommandMenu` in `FanficlyApp` so they show in the Mac menu bar with their shortcuts, instead of hidden buttons. ⌘+/− moved to the reader's text size (see the answer below). Extract the clamp/step into a pure function.
- **Maintainer's answer (2026-10-19):** ⌘+/− change the reader's text size; only ⇧⌘+/− change the interface size. Windows does the same with Ctrl+/− and Ctrl+Shift+/−. On the Mac, Bigger Text shows as ⌘= (the ⌘+ key on a US layout), since "+" with ⌘ is typed as ⇧⌘=, Zoom In's keystroke.
- **Done when:** tests for the pure step/clamp function (up at max, down at min, 1.0 reset); the PR lists the shortcuts to try on a Mac, including a non-US layout if available. Mac Catalyst only; iPad hardware keyboards get the same bindings harmlessly.
- **Touches:** `RootView.swift`, `FanficlyApp.swift`, `Reader/ReaderTheme.swift`, `ReaderMetricsTests.swift`.

### RM-024 — Move the remaining screens' strings to the String Catalog
- **Status:** open · **Size:** S per screen family · **Validation:** unit + mac
- **Why:** RM-017 added `Fanficly/Localizable.xcstrings` and moved Settings (`SettingsView.swift`). Every other screen's strings are still inline only.
- **Scope:** One screen family per PR, following the convention in AGENTS.md: Search (incl. `WorkFilterSheet`), Browse and Popular, the reader, Library and Stats, Subscriptions and Bookmarks, Auth, the rest of Settings (`ReaderSettingsView`, `ContentSafetyViews`), then the widget and share extension (their own catalogs). Do not translate. AO3 tag and category names stay verbatim.
- **Done when:** each family's literals are catalog entries, `String` helper parameters that show text take `LocalizedStringKey`, its keys are added to `LocalizationTests`, and English reads the same.
- **Windows counterpart:** RM-109 (its groundwork) and the follow-up item added with it.

### RM-025 — Turn page-by-page pages with the mouse wheel (iPad, Mac)
- **Status:** open · **Size:** S · **Validation:** mac
- **Why:** Windows turns one page per wheel notch in page by page (with a 300 ms pause). On iPad and the Mac, a vertical wheel over the horizontal page `TabView` does nothing, so a Bluetooth scroll remote in mouse mode, or a plain mouse, can't turn pages there. Keyboard and touch-mode remotes already work (#281).
- **Scope:** Turn a page per wheel notch in page-by-page (`ReaderView.turnPageByPage`), rate-limited like Windows. iPhone accepts a mouse only with AssistiveTouch, so it gets the same code harmlessly.
- **Done when:** a pure rate-limit/accumulator function with tests; the PR says how to try it with a mouse on an iPad or Mac.
- **Touches:** `Reader/ReaderView.swift`, `Reader/ReaderKeyCommands.swift`.

### RM-026 — Volume buttons turn pages (iPhone, iPad)
- **Status:** claimed · **Size:** S · **Validation:** mac
- **Why:** Many cheap page turners and rings only send volume presses (their camera/volume mode), and their touch modes fake taps at fixed points, which miss the unfolded iPhone Duo screen entirely. Volume presses work on every screen.
- **Scope:** An opt-in "Volume buttons turn pages" reader setting (off by default): volume up turns forward and volume down back, as Page Down / Page Up do in each mode, and the volume is put back after each press. Paused while Listen is on.
- **Done when:** pure direction/baseline helpers with tests (`VolumeButtonTurnTests`); a person tries it on a device with a remote in volume mode.
- **Touches:** `Reader/VolumeButtonPageTurner.swift`, `Reader/ReaderView.swift`, `Settings/ReaderSettingsView.swift`.
- **Parity exception:** iPhone, iPhone Duo and iPad only. The Mac has no volume buttons for a remote to press, so the setting is hidden there.
- **Windows counterpart:** RM-124 (#305).

### RM-029 — Game controller support (iPhone, iPad, Mac)
- **Status:** open · **Size:** M · **Validation:** mac
- **Why:** Windows reads Xbox and other XInput controllers (`Platform/GamepadInput.cs`, Settings → Input, `SettingsScreen.ControllerMap`): A selects, B goes back or closes a dialog, the D-pad and left stick move focus (and turn pages in the reader), LB/RB switch sidebar tabs (in the reader, change chapter), LT/RT turn pages, the right stick scrolls, View toggles full screen and Menu shows or hides the sidebar. iPhone, iPad and the Mac all pair MFi, Xbox and PlayStation controllers through the GameController framework, and the app does nothing with them (#194).
- **Scope:** Observe `GCController` connections while the app is active and map the extended gamepad to app actions:
  - **In the reader:** LT/RT and D-pad left/right turn pages as ←/→ do (`ReaderKeyAction`), the right stick scrolls the scrolling modes, and LB/RB go to the previous/next chapter in every mode. `ReaderKeyAction` has no chapter action outside swipe by chapter, so add one wired to `jump(toChapter:)`; PR #378 (RM-033) adds ⌘←/→ chapter keys to the same file, so build on it once it lands rather than adding a second one. View toggles the reader's controls (`toggleChrome`), Apple's closest match to Windows' window full screen.
  - **Everywhere:** B goes back (pops the detail stack, or closes a sheet), LB/RB switch tabs through `RootView.select(_:)` in sidebar order, and Menu shows or hides the sidebar (give `RootView`'s `NavigationSplitView` a `columnVisibility` binding).
  - Make sure nothing fires twice when the system also turns a button into a key press (Windows steps aside the same way when XAML delivers controller keys itself). Show whether a controller is connected and what each button does in Settings, as Windows' Input section does. Consider `GCSupportsControllerUserInteraction` in `project.yml`.
- **Open question:** moving focus through the screens with the D-pad and selecting with A. Outside tvOS, iOS and Mac Catalyst don't route controller input to the focus system, so this part of Windows' navigation may not be possible. Check on the current SDK; if it isn't, write it here as a parity exception with that reason rather than faking focus.
- **Done when:** a pure button-to-action mapping with tests for each reading mode and outside the reader; the PR lists what to try with a controller on an iPhone, an iPad and a Mac.
- **Touches:** `Reader/ReaderKeyCommands.swift`, `Reader/ReaderView.swift`, `RootView.swift`, `Settings/SettingsView.swift`, `project.yml`, `ReaderKeyCommandsTests`.
- **Windows counterpart:** already built (`GamepadInput`, see `windows/AGENTS.md`, Gamepad).

### RM-030 — Home Screen quick actions for tabs (iPhone, iPad, Mac)
- **Status:** open · **Size:** M · **Validation:** mac
- **Why:** The Windows jump list has a "Go to" group (Search, Library, Popular, Subscriptions) under its "Continue “<title>”" entry (`Platform/JumpListService.cs`). RM-016 matched only the continue half, as an App Shortcut; a long press on the Apple app's icon offers no shortcuts (#194).
- **Scope:** Static `UIApplicationShortcutItems` in the app target's `info:` in `project.yml` for Search, Library, Popular and Subscriptions (Windows' order, the sidebar's SF Symbols), plus a dynamic "Continue reading" item set from the last-read entry when the app goes to the background. The app has no app or scene delegate today, so add a `UIApplicationDelegateAdaptor` whose scene configuration handles `windowScene(_:performActionFor:)` and `connectionOptions.shortcutItem` at launch, and hand the action to `RootView` the way `ContinueReadingRouter` does (a shared router read with `onChange(initial: true)`), which then calls `select(_:)` for a tab or `openResumeRoute` for the continue item. Put the story's title in the continue item only if a locked device can't show it; otherwise say "Continue reading" without it (the privacy rule of #141, and Windows' RM-121). If it grows, split the dynamic continue item into its own item.
- **Mac:** Catalyst may show an app's shortcut items in its Dock menu; check on a Mac. If it doesn't, write the Mac here as a parity exception (the Go menu already reaches every tab).
- **Done when:** a pure shortcut-type-to-`SidebarItem` mapping with tests; the PR lists what to try: each action from a cold launch and with the app already open, on an iPhone (and the Duo folded and unfolded), an iPad and the Mac's Dock.
- **Touches:** `project.yml`, `FanficlyApp.swift`, `RootView.swift`.
- **Windows counterpart:** already built (`JumpListService`).

### RM-031 — App Clip for shared work links (iPhone, iPad)
- **Status:** parked (built and merged: the app doesn't embed it until the maintainer puts it on the App Store; `AGENTS.md`, App Clip) · **Size:** M · **Validation:** mac
- **Why:** Someone sent a fanficly.app work link should be able to read that one work without installing Fanficly first (#292).
- **Scope:** The `FanficlyClip` target (`FanficlyClip/`, the app's own sources compiled with `APP_CLIP`): a `https://fanficly.app/works/<id>[?chapter=n]` link (`WorkLink`) opens the work in the app's reader behind the 17+ confirmation, with the "Get the full app" overlay; no library, account or follows. The installed app takes over the same links as universal links and, on its first launch, opens the work last read in the clip (`ClipHandoff`, through the app group). The website serves the link page and `apple-app-site-association`; `bin/app-clip.py` and the App Clip workflow set up the association file, capabilities and App Clip experiences.
- **Privacy policy when it ships:** while the clip is parked, `PRIVACY.md` leaves out the fanficly.app work-link page. When it un-parks, add back to "The App Clip": "Opened in a browser instead, it loads a page from the fanficly.app website (hosted on Cloudflare, which, like any web host, receives the request); that page has no analytics or tracking and links to the work on AO3." Add to "The fanficly.app website" in both `PRIVACY.md` and `windows/PRIVACY.md`: "The shared work-link page (fanficly.app/works/…) has no analytics, so the website's analytics record nothing about which works are shared or opened (Cloudflare, like any web host, still receives each request)." Then run `python3 .github/scripts/website-docs.py`. Keep `website/work.html` free of the analytics script.
- **Done when:** `WorkLinkTests`; CI builds the clip and checks its size; a person opens a fanficly.app link on a device without Fanficly once a build with the clip is on TestFlight.
- **Touches:** `FanficlyClip/`, `Fanficly/WorkLink.swift`, `Search/WorkDetailView.swift`, `RootView.swift`, `project.yml`, the entitlements, `bin/app-clip.py`, `../website/`.
- **Parity exception:** iPhone, iPhone Duo and iPad only. App Clips exist only on iOS and iPadOS, so the Mac has none; there the same fanficly.app link opens the installed app through universal links (the app's `applinks:fanficly.app`). Windows has no App Clip equivalent: RM-127 in `windows/ROADMAP.md` opens the same links in Fanficly for Windows.

### RM-032 — Light, Dark or System for the app (iPhone, iPad, Mac)
- **Status:** open · **Size:** S · **Validation:** unit + mac
- **Why:** Windows has Settings → Appearance → App theme (Light, Dark, or follow Windows; key `app.theme`, `AppearanceSettings`). The Apple app always follows the system appearance, and neither roadmap recorded the gap (#194).
- **Scope:** An "App theme" picker (System, Light, Dark; default System) in Settings, stored per device under `app.theme` with the Windows raw values (`system`, `light`, `dark`). It isn't in the backup on either app; adding it there is a separate item for both. `FanficlyApp` applies it as `.preferredColorScheme` on the root scene (nil for System; demo mode keeps forcing light). Reader page themes are unchanged: the reader keeps painting its own background and theming its bar with `.toolbarColorScheme`, never its own `.preferredColorScheme` (see AGENTS.md). A reader theme that follows the system (`systemColorScheme`, from `@Environment(\.colorScheme)`) then follows the app theme, which is what Windows does too. Every platform including iPhone Duo; no exception needed.
- **Overlap:** #271 (RM-036) added Settings' Appearance section, with App Color & Icon in it. Put this picker in that section and keep the two settings separate: RM-036 picks the accent color (`app.colorTheme`), this one light or dark (`app.theme`, as on Windows).
- **Done when:** a pure mapping from the stored value to a `ColorScheme?` with tests (unknown values fall back to System); the PR lists what to check on a device: switching the theme with a light and a dark reader theme open, Dark back to System without a relaunch (if SwiftUI keeps the old scheme, set the window's `overrideUserInterfaceStyle` instead), and the choice after a relaunch.
- **Touches:** `FanficlyApp.swift`, `Settings/SettingsView.swift`, `Localizable.xcstrings`.
- **Windows counterpart:** already built (`windows/src/Fanficly.App/Views/Settings/SettingsScreen.cs`, `AppearanceSettings`).

### RM-033 — Delete key for Library rows (iPad, Mac)
- **Status:** open · **Size:** S · **Validation:** mac
- **Why:** On Windows, Delete removes the focused Library or folder row (behind Undo, #169). The Apple Library's rows can't take keyboard focus outside Edit mode, so there's no row for Delete to act on (#188).
- **Scope:** Let a hardware keyboard select a Library and folder row (List selection outside Edit mode, without breaking a tap opening the work), then Delete (and ⌘⌫) deletes it through `UndoCenter.schedule`, as the swipe action does.
- **Done when:** a person tries it on an iPad with a keyboard and on the Mac; tapping a row still opens it on iPhone.
- **Touches:** `Library/LibraryView.swift`.
- **Windows counterpart:** none needed; Windows has it.

### RM-034 — Export All My Data: library spreadsheet and every downloaded EPUB (iPhone, iPad, Mac)
- **Status:** done · **Size:** M · **Validation:** unit
- **Why:** #417. The library file (RM-012) is JSON for importing back; people also want a list of their works with AO3 links they can open in a spreadsheet or a reading tracker, and their downloaded stories as EPUB files in one go.
- **Scope:** Settings → Library File → *Export Spreadsheet (CSV)…* (`LibraryCSV`): one row per library work, UTF-8 with a BOM, a header row, RFC 4180 quoting, `; ` between several values, ISO 8601 UTC dates, the column list shared with Windows (RM-128). Text cells that start like a formula get a leading apostrophe. Settings → Storage → *Export All Downloaded EPUBs…* (`BulkEPUBExporter`): shows the count and an estimated size, then writes one EPUB per downloaded story with #173's offline path (the saved AO3 file, or `EPUBBuilder` from the saved text), with progress and Cancel, and hands them to the share sheet as separate files. Same names as a single export; a shared name gets ` (<work id>)`. No AO3 requests.
- **Done when:** `LibraryExportTests`: escaping, the column list, a CSV round trip, a work's row, and one valid EPUB per downloaded work with no client at all.
- **Touches:** `Library/LibraryExport.swift`, `Settings/SettingsView.swift`, `Localizable.xcstrings`.
- **Windows counterpart:** RM-128 in `windows/ROADMAP.md`, built in the same PR.

### RM-035 — Import a whole folder of EPUBs (iPhone, iPad, Mac)
- **Status:** done · **Size:** M · **Validation:** unit + mac
- **Why:** Importing EPUBs went file by file. A backup from another reader, or the folder "Export All My Data" writes (#417), should go into the Library in one go (#418).
- **Scope:** The Library's Import menu has "Folder of EPUBs…" (and the empty Library an Import Folder… button): a `fileImporter` for `.folder`, then every `.epub` in it and its subfolders (`EPUBImportCenter.epubFiles`), read inside the folder's security scope through `NSFileCoordinator` (which downloads iCloud-only files first), parsed off the main actor one file at a time and saved through the existing `EPUBImportCenter.save` merge. Two copies of one work keep the one with more chapters. A banner shows "Importing 37 of 212…" with Cancel, VoiceOver hears the count every tenth of the way, backup and widgets refresh once at the end, and the alert gives imported, updated, skipped and failed counts with the first five failures listed. Offline, no AO3 requests. Every platform including iPhone Duo; no exception needed.
- **Done when:** `EPUBImportTests`' folder tests (nested subfolders, a text file, a broken EPUB, an unpacked EPUB folder, a work already in the Library and two copies of one work give the right counts and no duplicate works; Cancel keeps what was saved); a person imports a folder from Files on an iPhone and an iPad, from iCloud Drive with files not downloaded yet, and from Finder on the Mac.
- **Touches:** `Library/EPUBImportCenter.swift`, `Library/LibraryView.swift`.
- **Windows counterpart:** RM-129 in `windows/ROADMAP.md`.

### RM-036 — Color themes with matching app icons (iPhone, iPad, Mac)
- **Status:** done · **Size:** M · **Validation:** unit + mac
- **Why:** #271. Readers want the app in a color other than purple, red above all, with a home-screen icon to match.
- **Scope:** Settings → Appearance → App Color & Icon (`AppearanceSettingsView`): seven themes (`ColorTheme`: purple, the default and the original `AccentColor`; red (AO3's own); blue; green; teal; rose; graphite), each with a light and a dark accent at WCAG AA, swatches, a live preview and an icon picker. Picking a color offers the matching icon; the two can be set apart. The color is stored per device under `app.colorTheme` (not in the backup) and applied at the root with `.colorTheme(_:)`: SwiftUI's tint, `\.appAccent` for the places that need a `Color` (never `Color.accentColor`, which can't follow a theme picked at run time), `\.appOnAccent` for labels on an accent fill (near-black on the dark accents, where white is under AA), and each window's `tintColor`. The reader's page themes don't change. Icons are the purple artwork recolored by `bin/make-theme-icons.py` (light and dark; the tinted one is shared), listed in `project.yml`, and set with `setAlternateIconName`. Demo mode keeps the system blue its screenshots always had and hides the icon picker, so screenshots don't change.
- **Done when:** `ColorThemeTests`: the default, an unknown stored value, the shared raw values, contrast (accents as text, and labels on accent fills), icon names both ways, every preview image and alternate icon in the bundle. A person checks on a device: a theme recolors the app at once in light and dark and after a relaunch, an icon change on iPhone, iPhone Duo (both screens) and iPad, and the Dock icon on the Mac.
- **Touches:** `DesignSystem/ColorTheme.swift`, `Settings/AppearanceSettingsView.swift`, `Settings/SettingsView.swift`, `FanficlyApp.swift`, the views that used `Color.accentColor`, `Assets.xcassets`, `project.yml`, `bin/make-theme-icons.py`, `Localizable.xcstrings`.
- **Parity exception (Mac icon):** macOS has no way for an app to change its icon in Finder or Launchpad, and Mac Catalyst's `setAlternateIconName` fails as unsupported. The Mac sets the Dock icon while Fanficly runs (`NSApplication.applicationIconImage`, through the Objective-C runtime, drawn into the macOS icon shape) and again at each launch; Finder and Launchpad keep the purple icon. Settings says so under the icon picker.
- **Windows counterpart:** RM-132 in `windows/ROADMAP.md`, built in the same PR.

### RM-037 — Fanficly Cloud+ unlocks the colors (iPhone, iPad, Mac)
- **Status:** done · **Size:** M · **Validation:** unit + device
- **Why:** #271, and the maintainer's call (2026-12-10): reading stays free, and the optional extras (RM-036's colors and icons, and a Cloud+ badge on the shared Stats card) come with Fanficly Cloud+, the subscription that also covers Fanficly Cloud's assistant. It replaced a $4.99 one-time unlock that never shipped.
- **Scope:** an auto-renewable App Store subscription in the "Fanficly Cloud+" group, `io.github.yennster.fanficly.cloudplus.monthly` ($3.99 in the US) and `.yearly` ($34.99) (`Settings/CloudPlus.swift`: `CloudPlus` holds the pure rules, `CloudPlusStore` the StoreKit 2 calls). Launch reads the cached answer (`app.cloudPlus`), then `Transaction.currentEntitlements` (lapsed and refunded subscriptions don't count; a billing grace period does) and listens to `Transaction.updates` (another device, Ask to Buy, renewals, lapses, refunds). App Color & Icon gains a Fanficly Cloud+ section: each plan with the App Store's local price and period (SwiftUI's `purchase` action, with an `appAccountToken` option that signing in to Fanficly Cloud will fill), Restore Purchases (`AppStore.sync`), the renewal terms with Terms of Use and Privacy Policy links, and once subscribed a thank-you, Manage Subscription and the Cloud+ Badge on Shared Stats switch (`stats.cloudPlusBadge`, default on). Locked, a color can be tried in the preview only and an icon points to the plans; the app shows purple, keeping the stored choice for when it unlocks (`CloudPlus.effective`). Demo mode is unlocked (`-cloudPlusLocked` for the locked screen). `CloudPlus.storekit` sells both plans when Xcode runs the app.
- **Done when:** `CloudPlusTests`: the product ids, group, entitlement and keys, only purple free, locked shows purple, either plan unlocks and a refund or other product doesn't, the cached answer at launch, demo mode, and the StoreKit test file. A person checks with Xcode's StoreKit testing and then TestFlight: subscribe, restore on a second device, an expiry and a refund (Xcode's transaction manager) going back to purple, and the badge on a shared card.
- **Touches:** `Settings/CloudPlus.swift`, `Settings/AppearanceSettingsView.swift`, `Settings/SettingsView.swift`, `Library/StatsView.swift`, `FanficlyApp.swift`, `CloudPlus.storekit`, `project.yml`, `Localizable.xcstrings`, `../PRIVACY.md`.
- **Later:** done: signing in to Fanficly Cloud (Settings → Fanficly Cloud) adds the Cloud+ pass as a second source of `CloudPlusStore.isUnlocked`, so a web subscription unlocks the colors too.
- **Store setup (the maintainer's):** the subscription group and both plans in App Store Connect, submitted with the first version that has them.
- **Windows counterpart:** RM-133 in `windows/ROADMAP.md`, built in the same PR.

### RM-038 — Cute and incognito app icons (iPhone, iPad, Mac)
- **Status:** done · **Size:** S · **Validation:** unit + device
- **Why:** The maintainer's ask (2026-12-10): more icons with Fanficly Cloud+ than the colors' own: cute ones (cherry blossoms, flowers, a crown…) and incognito ones that don't look like a reading app.
- **Scope:** `AppIconOption` (`DesignSystem/AppIconOption.swift`) lists every icon in three groups: the seven color themes' (raw values shared with `ColorTheme`, so `app.iconTheme` reads the same), six cute ones (Cherry Blossom, Flowers, Crown, Hearts, Sparkle, Spellbook: the Fanficly book dressed up; Spellbook's magic stays generic, nothing from any story) and five incognito ones (Memo, Sunny, Shapes, Moon, Plant: nothing about books, and nothing copied from another app's icon or a brand, App Review 4.1). App Color & Icon shows them as App Icon, Cute Icons and Incognito Icons; picking a color offers its icon only while a color's icon shows, so a cute or incognito pick stays. All but purple need Cloud+. `bin/make-extra-icons.mjs` draws them (SVG through Playwright's Chromium) with light, dark and tinted versions and the Windows copies. iOS still shows "Fanficly" under the icon (Settings says so; Large home screen icons hide names).
- **Done when:** `AppIconOptionTests` (raw values shared with Windows and the color themes, groups, names both ways, every preview image and alternate icon in the bundle) and `CloudPlusTests`' icon case pass. A person sets a cute and an incognito icon on iPhone and iPad, and the Mac's Dock.
- **Touches:** `DesignSystem/AppIconOption.swift`, `DesignSystem/ColorTheme.swift` (`AppIconChanger`), `Settings/AppearanceSettingsView.swift`, `Settings/CloudPlus.swift`, `Assets.xcassets`, `project.yml`, `bin/make-extra-icons.mjs`, `Localizable.xcstrings`.
- **Parity exception (Mac icon):** RM-036's: the Mac shows the pick in the Dock while open.
- **Windows counterpart:** RM-134 in `windows/ROADMAP.md`, built in the same PR.

### RM-039 — Sign in to Fanficly Cloud and sync the library (iPhone, iPad, Mac)
- **Status:** done · **Size:** L · **Validation:** unit + device
- **Why:** the maintainer's ask (2026-12-10): everything should sync between the apps and Fanficly Cloud on its own, instead of exporting a spreadsheet and uploading it.
- **Scope:** Settings → Fanficly Cloud signs in (OAuth with PKCE, `webAuthenticationSession`, client `https://fanficly.app/oauth/apple.json`) and syncs AO3 works with their details, saved date, place, star, pin, follow, folders, note and tags, deletions, reading positions and reading stats both ways through `POST /api/v1/sync`, automatically (`Cloud/`; see AGENTS.md, Fanficly Cloud sync). Each sync brings the Cloud+ pass, a second source of `CloudPlusStore.isUnlocked`; a purchase carries the account as its `appAccountToken` and is linked to it.
- **Done when:** `CloudSyncTests`. A person checks on a device: sign in, a first sync of an existing library, an edit on the web and from an assistant reaching the app, a delete both ways, and Cloud+ bought on the web unlocking the colors.
- **Windows counterpart:** RM-135 in `windows/ROADMAP.md`, built in the same PR.

### RM-040 — Saved searches, hidden works, blocked tags and settings through Fanficly Cloud
- **Status:** open · **Size:** M · **Validation:** unit
- **Why:** RM-039 syncs the library, reading positions and stats; these still sync only through iCloud (and the Windows sync folder), so they don't reach Windows from an iPhone or the web.
- **Scope:** new record kinds in the sync protocol (server first, fanficly-cloud's roadmap item of the same name), with deletion markers like works'.
- **Windows counterpart:** RM-136.

### RM-041 — More than one window
- **Status:** done · **Size:** S · **Validation:** unit + device
- **Why:** the maintainer's ask (2026-12-26): open Fanficly again from the Home Screen for a second window, or more, as many as the system allows.
- **Scope:** `UIApplicationSupportsMultipleScenes` in `project.yml`; each window keeps its own tab (`RootView`), a saved search's route stays in its window (`SearchSession.pendingQuery`), launch work runs once per process, and one reader at a time holds the volume buttons. See AGENTS.md, More than one window.
- **Done when:** `TabStateTests.test_appSupportsMoreThanOneWindow`, `VolumeButtonTurnTests.test_oneReaderAtATimeHoldsTheButtons` and `test_spokenAudioTakesTheButtonsFromEveryReader`, `OneWindowClaimTests`. A person checks on a device: a second window on iPad and the unfolded iPhone Duo, File → New Window on the Mac, and switching tabs in one window leaving the other alone.
- **Open:** two readers on screen at once both count reading time in Stats, and two narrating share the lock screen's Now Playing. Both need a way to tell which window is being read.
- **Parity exception:** iPhone (other than the unfolded iPhone Duo) shows one window at a time; the system offers no second window there.
- **Windows counterpart:** RM-137.

## Engineering health (any release)

Not features, but worth doing; add as items when started.

- `AGENTS.md` is the only agent guide; `CLAUDE.md` just imports it. Update AGENTS.md.
- Keep the unit-test count in AGENTS.md roughly honest when a PR adds a test file.
- Every new `AO3ClientProtocol` method lands with `MockAO3Client`, `DemoAO3Client` and `StubAO3Client` support in the same PR.
- Release housekeeping (version bump, screenshots, App Store metadata) is done by the maintainer, never by a roadmap PR.
