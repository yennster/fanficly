# Releasing Fanficly (iOS, iPad, Mac)

Releases run in GitHub Actions on macOS runners, so no particular Mac is
needed. Two workflows, both started by hand from the Actions tab (or
`gh workflow run`). Nothing runs on a push, a merge to `main` or a pull
request, so merging never ships anything.

| Workflow | What it does | Secrets |
| --- | --- | --- |
| **Release** (`release.yml`) | Signed builds to TestFlight or the App Store version, metadata, signing setup | yes, after approval |
| **Store assets** (`store-assets.yml`) | Regenerates screenshots (captured in Xcode Cloud), app previews and creative art; optionally uploads them | the Xcode Cloud capture and the optional upload |
| **Restore the creative art** (`creative-restore.yml`) | Downloads the live iOS version's header and search-results art, keeps it in git, and puts it back on the editable version | yes, after approval |
| **App Clip** (`app-clip.yml`) | The App Clip's capabilities, website association file and App Clip experiences (see App Clip) | yes, after approval |

Every job that touches secrets runs in the **`app-store` environment**: it
waits until the repo owner approves it, and only runs from `main`. The
secrets live only in that environment. The workflows also refuse to run for
anyone but the owner.

## Where things live

Paths here are relative to `apple/`, where the Apple app lives; the workflows
are in the repo root's `.github/workflows/` and run every step from `apple/`.

- **Lanes:** `fastlane/Fastfile` (tracked; nothing secret in it).
- **Store copy:** `fastlane/metadata/` (iOS) and `fastlane/metadata-mac/`
  (Mac), tracked. The App Review contact details and demo login are not: they come from
  secrets at upload time.
- **Certificates and profiles:** fastlane match, encrypted with
  `MATCH_PASSWORD`, in the private repo `yennster/fanficly-certificates`.
  The workflows reach it with a deploy key.
- **App Store Connect:** an API key (Admin role, because match creates
  certificates with it).
- **Generated art:** built in CI and kept as workflow artifacts, never
  committed, except the raw captures (`docs/screenshots/`) and the README set
  (`screenshots/final/`), which the Store assets run pushes to a
  `store-assets/run-N` branch to merge with a PR.

## One-time setup

1. App Store Connect → Users and Access → Integrations → App Store Connect API
   → **+**, role **Admin**. Download the `.p8` (only once) and note the Key ID
   and Issuer ID.
2. On your own computer, with `gh` logged in as the repo owner:
   ```bash
   bin/setup-release-secrets.sh
   ```
   It creates the certificates repo and the environment if they're missing,
   adds the deploy key, generates `MATCH_PASSWORD` (save it in your password
   manager), and stores the API key, Team ID and App Review contact as
   environment secrets. Nothing goes through a file in the repo.
3. Run **Release** with lane `signing_setup` once. It creates an Apple
   Distribution certificate, a Mac Installer Distribution certificate, and
   App Store profiles for the app, widget and share extension on iOS and Mac
   Catalyst, and stores them in the match repo. Run it again when a
   certificate expires. Apple allows a few distribution certificates per
   team; if it says the limit is reached, revoke an old one in the Developer
   portal first (that can't be undone, and builds signed with it keep
   working).
4. Run **Release** with lane `pull_metadata`. It downloads the live store
   copy for both platforms as the `metadata` artifact; commit it to
   `fastlane/metadata/` and `fastlane/metadata-mac/`.

## Cutting a release

Only when the maintainer asks for one. One release ships every app with one
set of notes: iPhone, iPad and Mac through App Store Connect, Windows through
the Microsoft Store, and a refresh of every platform's screenshots and docs.

1. Bump `MARKETING_VERSION` in `apple/project.yml` (and
   `windows/store/version.txt` if Windows moves to a new version) in a PR and
   merge it. Apple build numbers are automatic: Xcode Cloud numbers each
   archive with its build-run number, so iOS and Mac get different ones (the
   GitHub release lists both). They count up across every Xcode Cloud build,
   so they stay above the 1.11.1 Mac build (141) that the runner built.
2. Write the release's What's New in `changelog/whats-new.json` (see
   `changelog/README.md`) in the same PR, or one before it: an entry at the
   top whose `version` is the new `MARKETING_VERSION`, with its `date` (the
   apps hide an entry without one, so add it in the version bump) and
   three to five short themes (an icon, a title, one line; `platforms` for a
   theme only one app has). Both apps show it once after the update and keep
   it in Settings → About → What's New, and the store notes come from it
   (`• Title: detail` per theme), so the stores and the apps say the same
   thing. Keep it short and grouped by theme, not every merged PR.
3. Without an entry, the What's New text writes itself (and the apps show no
   pop-up for the release): the Release run's first job runs
   `apple/bin/release-notes.py`, which reads everything that landed on `main`
   since the last `v*` tag (every merged PR, any commit pushed without one,
   and every issue closed as completed) and writes into
   `apple/build/release/`:
   - `notes.txt`, the App Store "What's New": the PRs that changed the Apple
     app's code (`apple/Fanficly*/`);
   - `notes-windows.txt`, the Microsoft Store's (1,500 characters at most):
     the PRs that changed `windows/src/`;
   - `changes.md`, the full list, for the GitHub release.
   Tests, docs, CI and website changes stay out of the store notes. Each line
   is the PR title, tidied, and a feature that landed in both apps is listed
   once. When a title doesn't read well in a store, give the PR a line
   `Release note: <text>` in its description, or add it to
   `.github/release-notes.tsv` (`none` leaves it out). Check the notes before
   releasing with `GITHUB_REPOSITORY=yennster/fanficly apple/bin/release-notes.py`
   (needs `gh`), or on the run's summary page.
4. Run **Release** with lane `release` and platform `all`:
   ```bash
   gh workflow run release.yml -f lane=release -f platform=all
   ```
   `-f notes="…"` replaces the generated text in every store.
   Approve the runs as GitHub asks: `app-store` for the builds, `app-store`
   again for the store art upload, then `microsoft-store`. It:
   - builds and uploads the iPhone/iPad and Mac apps and pushes the store
     copy with the new What's New (no App Store submit);
   - starts **Windows screenshots** and **Store assets** onto a
     `release-docs/vX.Y.Z` branch and waits for both; Store assets uploads
     the new Apple screenshots, previews and art to the editable versions;
   - starts **Windows Store release** from that branch with the Windows notes
     and the new screenshots, which submits to the Microsoft Store for
     certification;
   - meanwhile, once the Apple builds are up, tags `vX.Y.Z` and publishes the
     GitHub release (both stores' notes plus `changes.md`). That tag is where the next release's notes start, for
     every app.
   Platform `apple`, `ios`, `mac` or `windows` releases just that part, with
   no art refresh.
5. Once the Store assets upload has finished, Submit for Review in App Store
   Connect (iOS and macOS). No lane submits there, and submitting earlier
   locks the version before the new art is on it. The `release` and
   `metadata_only` lanes set the version to release automatically, so it
   goes live to everyone as soon as App Review approves it (they also turn
   off phased release).
6. Update any doc text that changed with the release on the
   `release-docs/vX.Y.Z` branch, and merge it with a PR.

Lane `beta` builds and uploads to TestFlight only, with the same notes as
the TestFlight "What to Test", and doesn't tag. `metadata_only` pushes copy
and screenshots without a build.

When a `release` run stops after its builds reached App Store Connect (a
store step failed, so the tag job never ran), lane `tag_only` finishes it
without building again: it tags `vX.Y.Z` on `sha` (the commit the builds came
from) and publishes the GitHub release, listing `build` as the build numbers.
```bash
gh workflow run release.yml -f lane=tag_only -f sha=<commit> -f build="219 for iOS, 220 for Mac"
```

When a platform's App Store version couldn't be made with the others (its
previous version was still in review, say), lane `attach_build` makes it later
from the build already uploaded, without archiving again: it creates the
version for `platform`, attaches `build`, sets `notes` as What's New, and
uploads the screenshots from Store assets run `art_run` when given. Submitting
for review stays in App Store Connect.
```bash
gh workflow run release.yml -f lane=attach_build -f platform=mac -f build=220 -f art_run=<run id> -f notes="$(cat notes.txt)"
```

## Subscriptions (Fanficly Cloud+)

The app sells one thing, Fanficly Cloud+ (RM-037): an auto-renewable
subscription group, "Fanficly Cloud+", with a yearly plan
(`io.github.yennster.fanficly.cloudplus.yearly`, $34.99 in the US) and a
monthly one (`io.github.yennster.fanficly.cloudplus.monthly`, $3.99). In the
app it unlocks the colors, their icons and the stats badge; the same Cloud+ is
sold on the web for Fanficly Cloud. `fastlane/subscriptions.json` describes
it: the group's reference name and display name per locale, and for each plan
the product ID the app looks for, the reference name, the period, its level in
the group (1 is the highest, the yearly plan), Family Sharing, the price in
the base territory, the App Review note, each locale's display name and
description, and the App Review screenshot's path. The `subscriptions` lane
makes App Store Connect match it through the App Store Connect API (fastlane
has no action for subscriptions, so `fastlane/subscriptions.rb` makes the
calls, and CI runs its tests, which also check the file against
`CloudPlus.storekit` and the product IDs in `CloudPlus.swift`):

```bash
gh workflow run release.yml -f lane=subscriptions_check -f platform=apple   # lists what would change
gh workflow run release.yml -f lane=subscriptions -f platform=apple         # makes the changes
```

Locally, `bundle exec fastlane subscriptions dry_run:true`.

Each run creates the group if it's missing, creates each plan if it's missing
and keeps its reference name, period, level, review note and Family Sharing in
step (Family Sharing can't be turned off once it's on). The group's display
name and each plan's display name and description live in versions (App Store
Connect API 4.4.1): the run writes them into the draft version, starts a new
version only when the text changed, and waits while one is with App Review. It
makes the up-front plan available everywhere, new territories included, when
no availability is set yet (a later choice in App Store Connect is left
alone). Prices: a territory with no price gets Apple's equalized price for the
base territory's price; when the base price in the file changes, every
territory not yet at its new equalized price gets it, the base territory last,
so a run cut short is finished by the next. A price set by hand for one
territory stays while the base price is unchanged. When a price rises, people
already subscribed keep what they pay (`preserveCurrentPrice`); a lower price
reaches them at renewal. It uploads the review screenshot when the file names
one that exists and differs from the one there. Until a screenshot is there,
App Store Connect lists the plan as Missing Metadata (any screenshot of
Settings → App Color & Icon showing the plans will do; save it as
`fastlane/subscriptions/cloud-plus-review.png`).

It never submits. Apple reviews a group's **first** subscriptions only together
with an app version, chosen on the website: open the version, and under
**In-App Purchases and Subscriptions** select both Cloud+ plans before
submitting the version. Before any of this works, the Account Holder must
accept the Paid Apps Agreement (Business, in App Store Connect) and fill in tax
and banking. App Store Connect also wants the app's privacy policy URL and,
for subscriptions, the standard Terms of Use (EULA) linked in the app
description; both are in `fastlane/metadata`.

## Accessibility declarations

The App Store product page lists the accessibility features the app supports
(Apple's Accessibility Nutrition Labels), per device: iPhone (which covers the
iPhone Duo), iPad and Mac. The answers live in
`fastlane/accessibility.json`, one true/false per feature, and the
`accessibility` lane publishes them through the App Store Connect API
(`accessibilityDeclarations`; fastlane has no action for it, so
`fastlane/accessibility_declarations.rb` makes the calls, and CI runs its
tests). A published declaration goes live on the product page at once, with
no App Review and no new version, so only run it when the maintainer asks:

```bash
gh workflow run release.yml -f lane=accessibility
```

It always publishes all three device families: the workflow's `platform`
input doesn't apply to it.

The lane leaves a family alone when its published answers already match,
publishes a leftover draft rather than making another, and otherwise creates
and publishes a new declaration (the old one becomes REPLACED). Locally,
`bundle exec fastlane accessibility dry_run:true` lists what would change.

Claim a feature only when people can do the app's common tasks (search, open
and read a story, Listen, manage the Library) with it, as Apple's criteria
ask. When a change adds or removes one, update the JSON in the same PR and
`ACCESSIBILITY.md` with it. What the file says today, and why:

| Feature | Claimed | Why |
| --- | --- | --- |
| VoiceOver | yes | Labeled controls, page turns and chapter jumps as VoiceOver actions, an accessible Listen player and widgets; `NonReaderAccessibilityTests` checks icon-only buttons. |
| Voice Control | yes | Every control has a name Voice Control can show and say (input labels for icon-only buttons and controls that show only a value, such as Aa and the Listen bar's speed), rows answer to their story's title, swipe actions are also in each row's context menu ("Long press"), the reader turns pages with "Swipe left", "Show grid" taps or the Reader menu's Next / Previous Page on the Mac and iPad (#439). |
| Larger Text | yes | Story text starts at the system text size and goes up to 60 pt (#174), the rest of the app follows Dynamic Type, and `NonReaderAccessibilityTests` opens the main screens at the largest accessibility size. |
| Dark Interface | yes | System colors follow Dark Mode, plus the Dark, OLED Black and Dracula Navy reading themes. |
| Differentiate Without Color Alone | yes | Status always has a symbol or text with its color (Finished, Starred, Downloaded, errors). |
| Sufficient Contrast | no | Story text is 10:1 to 18:1, but the reader's page counters and story details are its text color at 50–55% opacity (about 2.7:1 on Sepia) and don't follow Increase Contrast. |
| Reduced Motion | no | Page turns and the Undo toast follow Reduce Motion, but Listen's scroll to each paragraph, the import overlay's zoom and the restore banner's slide don't. |
| Captions, Audio Descriptions | no | The app has no video or recorded audio (Listen speaks the story text shown on screen). |

## Regenerating the store art

Run **Store assets**:

- `store_art` (default) captures every screenshot in demo mode in Xcode
  Cloud, on the newest Xcode 27+ like every build (iPhone 17 Pro Max, iPad Pro
  13-inch portrait, the landscape iPad standing in for the Mac, and iPhone
  Duo; `bin/xcode-cloud-store-art.py`), frames them, records the three
  app-preview videos with their captions, and renders the product-page header
  and search-results art. The capture job waits for approval in `app-store`
  (it needs the API key) and pushes a temporary `store-art/capture-*` branch
  for Xcode Cloud to build, deleted when it's done.
- Tick **upload** to put it all on the editable App Store versions (iOS and
  Mac screenshots, previews, Duo screenshots, creative assets). The upload job
  waits for approval in `app-store`. An editable version must exist: run a
  `release` or `metadata_only` first. Tick **skip_mac** while the Mac has no
  editable version (say, its previous version is still in review): the
  upload stops at the first platform it can't reach, so the Duo screenshots,
  previews and creative art would otherwise not go up.
- `upload_only` with **art_run** set to an earlier run's ID uploads that run's
  `store-art` artifact again, with no capture or generating, for an upload
  that failed or was skipped.
- The `store-art` artifact has every image and video; check
  `build/preview-contact-sheets/`, since the preview captions are timed to the
  recordings (`bin/record-app-previews.sh` explains how to re-tune them).

Limits: the iPhone Duo's pose can only be set by hand in Device Hub, so Xcode
Cloud captures the display it boots on and the committed captures stay for the
other. Xcode Cloud has no `simctl` for the test itself, so the 9:41 status bar
is set by `ci_scripts/ci_pre_xcodebuild.sh` before the tests, best effort; a
simulator it misses shows the real time. A device that errors keeps its
committed captures; the run's `capture-results` artifact has its Xcode Cloud
log bundle. The app previews are simulator video
recordings, which Xcode Cloud can't make, so they still record on GitHub's
runner (they show the iPhone and iPad, not the Duo). The art needs Apple's SF Pro and New York fonts, which the workflow
installs from developer.apple.com.

## App Clip

**Parked for now (2026-11-30):** the app doesn't embed the clip and none of the
steps below run (`identifiers` and `experiences` refuse to). `AGENTS.md`, App
Clip, lists what to switch back on first. The rest of this section is for when
it ships.

The App Clip (`FanficlyClip`, #292) ships inside the iOS app: the **Release**
archive builds and embeds it, and nothing about it is set up by hand. Its
setup outside the archive runs from the **App Clip** workflow
(`app-clip.yml`, `bin/app-clip.py`), from `main`, with the `app-store`
secrets; without "apply" each step only reports. In order, once:

1. Task `identifiers`, with apply: turns on Associated Domains for the app's
   bundle ID (its `applinks:fanficly.app` entitlement needs it). The clip's
   own bundle ID (`io.github.yennster.fanficly.Clip`) can't be made an App
   Clip ID through the public API, so Xcode Cloud's cloud-managed signing
   registers it with its capabilities the first time **Release** archives the
   app with the clip; run `identifiers` again afterwards to check. The
   fastlane fallback build (`build_signed`) reads the clip's profile from
   match, so it fails for iOS from this change until lane `signing_setup` has
   run once after that.
2. Task `website-association`: writes
   `website/.well-known/apple-app-site-association` with the team ID and the
   bundle IDs from `project.yml`, and pushes it to an `app-clip/aasa-run-N`
   branch; merge it with a PR and Cloudflare serves it at fanficly.app.
   CI (`ci.yml`'s tooling job) runs `bin/app-clip.py aasa --check`, so the
   file can't drift from `project.yml` and the entitlements.
3. After a **Release** (or `beta`) build with the clip is in App Store
   Connect and the iOS version is editable, task `experiences`, with apply:
   creates the default App Clip experience on that version and the advanced
   experience for `https://fanficly.app/works` from
   `appclip/experiences.json`, with the card image cut from
   `screenshots/creative/header-3840x1646.png`. Run it again after editing
   the file. Apple reviews advanced experiences before they go live.

App Clip Codes aren't generated: a shared link is how the clip is meant to
open. Apple's App Clip Code Generator runs only on a Mac, and a clip with
physical invocations (codes, NFC) must stay under 15 MB instead of 100 MB.

## Xcode Cloud

Xcode Cloud also builds the app, configured in App Store Connect (Xcode Cloud →
Manage Workflows), not in this repo. Each workflow stores the project's path,
which must be `apple/Fanficly.xcodeproj`. If a build fails with "Fanficly.xcodeproj
does not exist at the root of the repository", run the **Xcode Cloud project
path** workflow (`xcode-cloud.yml`, `bin/xcode-cloud-project-path.py`): without
"apply" it lists each workflow's path, with it it points the outdated ones at
`apple/`. It uses the same `app-store` secrets, so it only runs from `main`.
The workflows' start conditions are kept in code and set through the API (see
Keeping to 100 compute hours a month); a change made in App Store Connect is
overwritten by the next **Xcode Cloud workflows** run.

The **Duo tests** workflow is kept in code too (`bin/xcode-cloud-duo.py`), as a
fallback started by hand only: GitHub's `ci.yml` runs `ReaderLayoutTests` on
the iPhone Duo for every PR that changes the reader's layout, on its
`xcode-27` runner. To run the Duo in Xcode Cloud instead (for example when
GitHub's runner has no Duo, or to try a newer Xcode Cloud Xcode), run the
**Xcode Cloud Duo tests** workflow (`xcode-cloud-duo.yml`, from `main` with the
`app-store` secrets) with the branch: it brings the Xcode Cloud workflow up to
date (the newest Xcode with a Duo), tests that branch in the pose the
simulator boots in, waits, and uploads the screenshots as the `duo-tests`
artifact. Run it once without a branch after a new Xcode lands.

### Keeping to 100 compute hours a month

Xcode Cloud's plan has 100 compute hours a month from December 4, 2026
(250 before then), and pull requests from
Claude's threads push often, so the PR tests run on GitHub instead (`ci.yml`
on the `xcode-27` runner: Xcode 27 with the iPhone Duo, free for this public
repo) and no Xcode Cloud workflow starts on its own for a push or a PR:

| Workflow | Starts | Doesn't start for |
| --- | --- | --- |
| **CI** | by hand only (Start Build in App Store Connect), a fallback for GitHub's `ci.yml` | any push or PR |
| **Duo tests** | by hand only (**Xcode Cloud Duo tests** with a branch), a fallback for `ci.yml`'s Duo job | any push or PR |
| **Store art** | a release, or **Store assets** run by hand | anything else |
| **Release (iOS)**, **Release (Mac)** | a release | anything else |

GitHub's `ci.yml` runs its macOS jobs only for PRs that change what gets built
(the app's code, tests, `project.yml`, `Signing.xcconfig`, `ci_scripts/`), the
Duo's only for ones that change the reader's layout, and a newer push to the
same PR cancels the run it supersedes. Any Xcode Cloud workflow made by hand
in App Store Connect is left startable by hand only: the **Xcode Cloud
workflows** workflow runs `bin/xcode-cloud-ci.py others` after updating the
others.

Xcode Cloud builds what is committed, and the committed `Fanficly.xcodeproj`
only lists the files it had when XcodeGen last ran. So
`ci_scripts/ci_post_clone.sh` installs XcodeGen and regenerates the project
from `project.yml` before every Xcode Cloud build, as GitHub CI does; new
Swift files build there without a Mac.

### Xcode 27 or later for every build

An iOS app built with an SDK older than a device runs in compatibility mode on
that device. 1.11.0 was built with the GitHub runner's Xcode 26.6, so the
iPhone Duo showed it as a letterboxed iPhone app instead of its Duo layout.
So every Apple build uses Xcode 27 or later: the PR tests on GitHub's
`xcode-27` runner (`ci.yml`), and the rest in Xcode Cloud, kept in code:

- **Release (iOS)** and **Release (Mac)** (`bin/xcode-cloud-release.py`):
  **Release** archives both at once, Xcode Cloud signs them with cloud-managed
  signing (`ci_post_clone.sh` writes its team into `Signing.xcconfig`) and
  uploads them, and fastlane attaches each build to its App Store version, or
  gives it its TestFlight notes (`ios_build:`, `mac_build:`).
- **CI** (`bin/xcode-cloud-ci.py`): the unit and UI tests, started by hand
  only, as a fallback for GitHub's `ci.yml` (see Keeping to 100 compute hours
  a month).
- **Store art** (`bin/xcode-cloud-store-art.py`): the App Store screenshots,
  started only by **Store assets**.
- **Duo tests** (`bin/xcode-cloud-duo.py`): the iPhone Duo's
  `ReaderLayoutTests`, started by hand only, as a fallback for `ci.yml`'s Duo
  job (see above).

Each uses Xcode Cloud's "Latest Release" Xcode when it has the iPhone Duo,
else the newest Xcode 27+ that does (`bin/xcode_cloud.py`). The **Xcode Cloud
workflows** workflow (`xcode-cloud-setup.yml`) updates all of them when their
scripts change on `main`, and by hand; **Release** refreshes its two first.
Older Xcodes are refused by `bin/xcode_cloud.py`, by `ci_post_clone.sh` in
every Xcode Cloud build, and by fastlane's `check_xcode` (`build_signed`,
`unit_tests`, `reader_layout_tests`). Only the app-preview videos still build
on GitHub's runner (see Regenerating the store art). All of this uses Xcode
Cloud compute hours.

## Running lanes on a Mac

`cd apple`, `bundle install`, then the same lanes. Put the API key in
`fastlane/api_key.json` (`key_id`, `issuer_id`, `key` = the `.p8` text) and
`fastlane/AuthKey_<key_id>.p8` (both git-ignored), and export
`APPLE_TEAM_ID` and `MATCH_PASSWORD`. Release lanes rewrite
`Signing.xcconfig` for the build and put it back afterwards.
