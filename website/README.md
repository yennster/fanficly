# Fanficly website

The marketing site at <https://fanficly.app>: one static page
(`index.html` + `styles.css`) with no build step, hosted on Cloudflare Workers.

## Preview locally

```bash
npx serve website
```

## Deploy

The site is a Cloudflare Worker, `fanficly-website`, with static assets and one
small script, `worker.js`, that runs only for the pages it can answer in
Markdown (`wrangler.jsonc`, below). Workers Builds deploys it: it's connected to this
repository with root directory `website`, no build command and deploy command
`npx wrangler deploy`. Merging into `main` publishes to https://fanficly.app;
other branches get preview URLs. The build watch path `website/*` skips
commits that don't touch this folder, so app commits don't redeploy the site.
Preview locally with `npx wrangler dev` in this folder; the **Website** workflow
dry-runs the deploy.

- `wrangler.jsonc`: `html_handling: "auto-trailing-slash"` serves `/privacy`
  from `privacy.html` and redirects `/privacy.html` there (a 307).
- `_redirects`: the `/works/` rewrite below (`200` rewrites).
- `_headers`: response headers (cache, security, the association file's type).
- `.assetsignore`: files here that must not be served (README, configs, the script).
- `worker.js`: runs only for the paths in `run_worker_first` (the landing,
  privacy, accessibility and support pages). A request whose `Accept` header
  prefers `text/markdown` gets the page's `.md` copy; everything else is passed
  to the static files untouched, with `Vary: Accept` and a `Link` header to the
  Markdown. Keep its `MARKDOWN` map and `run_worker_first` in step.

Analytics is the Cloudflare Web Analytics beacon in each page's `<head>`
(a manual snippet; the generated pages get it from `website-docs.py`). Keep
the zone's automatic RUM injection off, and `work.html` free of analytics:
`_headers` sends it with `no-transform`, which stops any injection. Keep Bot
Fight Mode off too: it sets cookies, and the privacy policy says the site sets none.

`www.fanficly.app` redirects to `fanficly.app` with a Redirect Rule on the
Cloudflare zone (`_redirects` can't match a host). The old
`fanficly.jennyspeelman.dev` redirects from the Vercel project.

`vercel.json` and `.vercelignore` are left from the Vercel hosting and go once
the Vercel project no longer serves `fanficly.app`; until then keep a header or
rewrite change in step in both files.

## Shared work links and the App Clip

`https://fanficly.app/works/<id>` (optionally `?chapter=n`) is the link the
Apple app's App Clip opens (#292; `apple/Fanficly/WorkLink.swift`). On an
iPhone or iPad iOS opens the installed app or the App Clip; anywhere else
`_redirects` rewrites every `/works/` path to `work.html`, which links to the
work on AO3 and carries Safari's App Clip banner. It makes no requests of its
own and isn't indexed.

`/.well-known/apple-app-site-association` lists the app's universal links and
the App Clip, served as `application/json` (`_headers`). It holds the Apple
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

For AI assistants and agents:

- `robots.txt` welcomes every crawler and states Cloudflare's content signals
  (`Content-Signal: search=yes, ai-input=yes, ai-train=yes`).
- The landing, privacy, accessibility and support pages have Markdown copies
  (`/index.md`, then the page's address plus `.md`: `/privacy.md`,
  `/privacy/windows.md` and so on), each linked from its page's `<head>` with
  `rel="alternate" type="text/markdown"`, and `worker.js` serves the copy to a
  request that asks for `text/markdown`. `_headers` gives each copy a
  canonical `Link` to its HTML page so search engines don't list both.
  `website-docs.py --check` fails if `worker.js`'s map or `run_worker_first`
  stops matching the pages. The work-link page (`/works/*`) has no copy.
- `llms-full.txt` is `llms.txt` followed by every page in full.

The `.md` copies and `llms-full.txt` are generated by
`python3 .github/scripts/website-docs.py`, like the policy pages: `index.md`
from `index.html` (so rerun the script after editing the landing page, or the
**Website** workflow fails), the others from their Markdown sources, and
`llms-full.txt` from `llms.txt` and all of them. Don't edit them by hand.

Cloudflare's own Markdown for Agents setting would do the same without the
script, but it needs a Pro plan; the zone is on Free.
