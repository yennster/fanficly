# Fanficly website

The marketing site at <https://fanficly.app>: one static page
(`index.html` + `styles.css`) with no build step, hosted on Vercel.

## Preview locally

```bash
npx serve website
```

## Deploy

The Vercel project `fanficly` is connected to this GitHub repo with its Root
Directory set to `website`. Merging into `main` publishes to
https://fanficly.app; every other branch gets a preview URL. `vercel.json`'s
`ignoreCommand` skips the build when a commit doesn't touch this folder, so app
commits don't redeploy the site.

`www.fanficly.app` and the old `fanficly.jennyspeelman.dev` redirect to
`fanficly.app` (also in `vercel.json`).

### Moving to Cloudflare

The site is moving from Vercel to Cloudflare Workers (static assets, no
script), so the Fanficly Cloud services can share the `fanficly.app` zone.
Until the cutover Vercel keeps serving production and both configs live here:

| Vercel | Cloudflare |
| --- | --- |
| `vercel.json` `cleanUrls` | `wrangler.jsonc` `html_handling: "auto-trailing-slash"` (redirects `/page.html` with a 307, not a 308) |
| `vercel.json` `rewrites` (`/works/`) | `_redirects` (`200` rewrites) |
| `vercel.json` `headers` | `_headers` |
| `vercel.json` `redirects` (www, old host) | a Redirect Rule on the zone (`_redirects` can't match a host) |
| `ignoreCommand` | Workers Builds build watch path `website/**` |
| `.vercelignore` keeps Cloudflare's files off Vercel | `.assetsignore` keeps the config files off the site |

The Worker `fanficly-website` is connected with Workers Builds: root directory
`website`, no build command, deploy command `npx wrangler deploy`, production
branch `main`; other branches get preview URLs. Preview it locally with
`npx wrangler dev` in this folder. Keep a change to one host's config in step
with the other until `vercel.json` is removed after the cutover.

## Shared work links and the App Clip

`https://fanficly.app/works/<id>` (optionally `?chapter=n`) is the link the
Apple app's App Clip opens (#292; `apple/Fanficly/WorkLink.swift`). On an
iPhone or iPad iOS opens the installed app or the App Clip; anywhere else
`vercel.json` rewrites every `/works/` path to `work.html`, which links to the
work on AO3 and carries Safari's App Clip banner. It makes no requests of its
own and isn't indexed.

`/.well-known/apple-app-site-association` lists the app's universal links and
the App Clip, served as `application/json` (`vercel.json`). It holds the Apple
team ID, so the **App Clip** workflow writes it (task `website-association`,
`apple/bin/app-clip.py`) and pushes it to a branch to merge; Apple's CDN
fetches it from here, so it must stay on `fanficly.app`, not behind a redirect.
CI checks it against `apple/project.yml`.

## Images

Everything in `assets/` comes from the app's own screenshots, resized and
saved as JPEG so the page stays light:

| File | Source |
| --- | --- |
| `iphone-*.jpg`, `ipad-reader.jpg` | `apple/docs/screenshots/{iphone,ipad}/` (demo-mode captures) |
| `mac-reader.jpg` | `apple/docs/screenshots/mac/03-reader.png`, rotated upright and cropped below the status bar to 16:10 |
| `windows-*.jpg` | The app window cropped out of the Microsoft Store screenshots (`windows/store/screenshots/en-us/`, 3840×2160) |
| `og.jpg` | Microsoft Store screenshot `01-read-like-a-book.png` at 1200×675 |
| `icon.png`, `apple-touch-icon.png`, `favicon-64.png` | `apple/Fanficly/Assets.xcassets/AppIcon.appiconset/icon-1024.png` |

When the app's screenshots change, regenerate these rather than linking the
full-size PNGs.

Copy on the page follows the App Store and Microsoft Store listings. Don't add
features the apps don't have.

## Privacy, accessibility and support pages

| Page | Built from | Linked from |
| --- | --- | --- |
| `/privacy` (`privacy.html`) | `PRIVACY.md` | App Store privacy policy URL, Settings → Privacy in the Apple app |
| `/privacy/windows` (`privacy/windows.html`) | `windows/PRIVACY.md` | Microsoft Store privacy policy URL |
| `/accessibility` (`accessibility.html`) | `apple/ACCESSIBILITY.md` | App Store accessibility URL (App Accessibility) |
| `/accessibility/windows` (`accessibility/windows.html`) | `windows/ACCESSIBILITY.md` | |
| `/support` (`support.html`) | `SUPPORT.md` | App Store support URL, Microsoft Store support contact |

The Markdown is the source; don't edit these HTML files. After changing one of
the Markdown files, run `python3 .github/scripts/website-docs.py` from the
repository root and commit what it rewrites. The **Website** workflow
(`website.yml`) fails while a page is stale. Links between the files become
links between the pages; other repository links go to GitHub. The script knows
only the Markdown these files use and stops on anything else (a table, a code
block), so keep them to headings, paragraphs, lists, emphasis, code and links.

## Search and answer engines

`index.html` carries the title, description, Open Graph tags and JSON-LD
(a `WebSite` node that gives Google the site name, `SoftwareApplication`, and
an `FAQPage` that mirrors the FAQ section word for word; keep the two in sync).
`robots.txt`, `sitemap.xml` (which also lists the page's screenshots for image
search; add a new one there and bump `lastmod` when the page changes) and
`llms.txt` (a plain summary for AI assistants) sit next to it. Update `llms.txt` and the JSON-LD
`featureList` when the apps gain or lose a feature.
