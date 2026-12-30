# The Fanficly extension for Safari, Chrome and Opera

Saves AO3 works to a reader's Fanficly library from a desktop browser. It is a
Fanficly Cloud+ feature (and part of the trial); everything it saves reaches the
apps through Fanficly Cloud's sync.

- **On a work's page** the toolbar popup shows the work as a card: save it, put
  it in folders, star it, add it to a hand-picked shelf and write a note. A work
  already saved opens with an "In your library" badge and its saved date, and
  saving again sends only what changed.
- **On a list page** (search, tags, bookmarks, Marked for Later, history,
  series, collections) it lists every work there, ticks the new ones, and saves
  them in one call, into a folder if picked.
- **Anywhere else** it shows the library: Reading now with progress and Read
  later, each opening the work on AO3. One box searches the library, or, given
  an AO3 work link, saves that link (into a folder if picked).

![The work card on a work's page](docs/work-page.png)
![Saving every new work on a list page](docs/list-page.png)
![The work card in dark mode](docs/dark-work-page.png)
![Reading now, a library search and a pasted link](docs/anywhere-else.png)
![Signed out, on the free plan, and after saving](docs/states.png)

The pictures are the popup as the end-to-end test renders it
(`SCREENSHOTS=<folder> npm run e2e`), framed on a stand-in AO3 page.

## Rules it keeps

- **It never asks AO3 for anything.** It reads the page the reader already has
  open (`src/ao3.js`, injected with `activeTab` only when they open the popup),
  and only a work's details: title, author, tags, counts, summary and dates,
  never the story. It has no access to AO3 at any other time.
- **One holder of tokens.** The background worker signs in, keeps the tokens in
  the browser's extension storage and makes every API call; the popup never
  sees a token.
- **Text from AO3 and the library is set with `textContent`**, never as HTML.
  The popup's CSP allows only its own files and Fanficly Cloud.

## Sign-in

OAuth 2.1 with PKCE as the public client `https://fanficly.app/oauth/browser.json`
(`website/oauth/browser.json`). The popup asks the worker to open
`/authorize`; sign-in ends on `https://cloud.fanficly.app/extension/signed-in`,
where `src/callback.js` hands the address to the worker and takes the code out
of the address bar. The worker checks the `state`, trades the code with the
verifier only it holds, closes that tab and brings back the reader's AO3 tab.
Safari has no `identity.launchWebAuthFlow`, so both browsers use this one flow.

Fanficly Cloud lets this client save and look up works (`save` with resource
`link` and `works` or a pasted link's `id`, `folders` with `add`, `get` with
resource `work` and `ids`), read Reading now and search the library (`get`
`reading_now`, `GET works`), answers `account` on any plan so the popup can say
Cloud+ is needed, and refuses it the apps' sync. The worker's `PATHS` allowlist
holds exactly these.

## Checks

```sh
cd extension
npm ci
npm test                         # the AO3 page reader against fixtures (jsdom)
npm run e2e                      # the extension in Chromium against a stand-in Cloud
SCREENSHOTS=shots npm run e2e    # also saves the popup in each state
npm run build                    # dist/: the store zip, and the Safari copy (safari/ and its zip)
```

The end-to-end test loads a copy of the extension pointed at
`test/e2e/fake-cloud.js` and serves AO3 pages from `test/fixtures/`. It grants
the copy AO3 as a host permission, because a test can't click the toolbar
button that grants `activeTab`. `.github/workflows/extension.yml` runs all of
it and uploads the zip and the screenshots.

## Releasing (the maintainer's)

`.github/workflows/extension-release.yml` sends a version to the stores. Raise
`version` in `manifest.json`, merge, then run the workflow from `main` and
approve its jobs:

- **Chrome Web Store** (`chrome`): uploads `dist/fanficly-extension-<version>.zip`
  through the Chrome Web Store API v2 (`scripts/chrome-web-store.sh`). It waits
  as a draft unless `submit` is ticked. Edge Add-ons takes the same zip.
- **Safari** (`safari`): Apple's command-line packager turns `dist/safari/`
  into the "Fanficly for Safari" Mac app, fastlane signs it with the match
  profiles and uploads it to TestFlight (`safari/fastlane/Fastfile`).
  Submitting stays a click in App Store Connect. The Safari copy's manifest is
  named "Fanficly for Safari", because the packager wants the app's name.
- **Opera add-ons**: by hand, with the same zip. If the store still refuses
  Manifest V3, Opera readers install the Chrome Web Store listing.

The Chrome Web Store API can't create an item, so version 1.0.0 was set up in
the dashboard. The workflow's chrome job holds no key: it trades GitHub's OIDC
token for a ten-minute token of a Google service account (Workload Identity
Federation). The provider's attribute condition admits only this workflow on
`main`, run by the maintainer in its environment:

```text
assertion.repository == 'yennster/fanficly' &&
assertion.job_workflow_ref == 'yennster/fanficly/.github/workflows/extension-release.yml@refs/heads/main' &&
assertion.environment == 'chrome-web-store' && assertion.actor == 'yennster'
```

These IDs aren't secret (only that workflow can use them), so the workflow
holds them; a repository variable of the same name overrides one:

| Name | Value |
| --- | --- |
| `CWS_PUBLISHER_ID` | `a76ec43d-5bd8-45cc-9447-30622cc8d31e` (Developer Dashboard, Settings) |
| `CWS_EXTENSION_ID` | `donmeicjcopigdbiboloanmclnmhlkpl` |
| `GCP_WORKLOAD_IDENTITY_PROVIDER` | `projects/249866093260/locations/global/workloadIdentityPools/github/providers/fanficly` (project `fanficly-releases-515574`) |
| `GCP_SERVICE_ACCOUNT` | `chrome-web-store@fanficly-releases-515574.iam.gserviceaccount.com`, added under the dashboard's Settings, Service account |

The safari job uses the Apple release secrets (`ASC_*`, `MATCH_*`,
`APPLE_TEAM_ID`). Run it once with `safari_signing_setup` to add the app's
profiles to the match repo.

Before the first release, `website/oauth/browser.json` must be live on
fanficly.app and Fanficly Cloud must have the extension's API.
