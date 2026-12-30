# AGENTS.md — the Fanficly repository

Fanficly is an AO3 reader with two native apps on one `main` branch. This file holds the repository-wide rules; each app has its own guide with its architecture, tests and gotchas. `CLAUDE.md` just imports this file, so edit this one, never that one.

| Changing | Read | Claude Code loads it |
| --- | --- | --- |
| `apple/` (SwiftUI app for iPhone, iPad, Mac) | [`apple/AGENTS.md`](apple/AGENTS.md) | through `apple/CLAUDE.md` once you work in `apple/` |
| `windows/` (WinUI 3 app) | [`windows/AGENTS.md`](windows/AGENTS.md) | through `windows/CLAUDE.md` once you work in `windows/` |

Read the app's guide before changing anything in its folder; its paths are relative to that folder.

## Layout

```text
apple/        the Apple app: project.yml, Fanficly*/, bin/ (its scripts), docs/ROADMAP.md,
              docs/screenshots/{iphone,ipad,mac,duo-*}, screenshots/ (store art), appstore/
windows/      the Windows app: Fanficly.Windows.slnx, src/, tests/, store/, ROADMAP.md,
              docs/screenshots/ (README pictures, written by windows-screenshots.yml)
extension/    the Fanficly extension for Safari, Chrome and Opera (Fanficly Cloud+): saves AO3 works
              from the page a reader has open; extension/README.md
website/      fanficly.app; Cloudflare Workers Builds deploys it from main when website/ changes. Its
              privacy, accessibility and support pages are generated (rule below)
changelog/    whats-new.json: every release's What's New, bundled into both apps (Settings →
              About → What's New; neither pops it up after an update) and the source of
              the store notes; changelog/README.md
CITATION.cff  machine-readable app summary (GitHub's "Cite this repository", search and AI indexes)
PRIVACY.md    the Apple app's privacy policy. The website publishes it, windows/PRIVACY.md and
              both apps' ACCESSIBILITY.md at fanficly.app/privacy, /privacy/windows,
              /accessibility and /accessibility/windows (the store listings link those)
SUPPORT.md    where to get help (GitHub Discussions); GitHub shows it, the website
              publishes it at fanficly.app/support
.agents/      Linux orb setup (the Apple app's Python tooling in apple/bin/.venv)
.github/      dependabot.yml (keeps the SHA-pinned actions current), ci.yml (apple/**) and ci-rerun.yml (re-runs ci.yml's jobs a lost runner
              failed), windows-ci.yml / windows-store.yml / windows-screenshots.yml
              (windows/**), release.yml / store-assets.yml / xcode-cloud.yml (Apple releases
              and Xcode Cloud upkeep, run by hand; apple/docs/RELEASING.md),
              xcode-cloud-duo.yml (iPhone Duo tests in Xcode Cloud, by hand),
              xcode-cloud-setup.yml (the Xcode Cloud CI and release workflows), extension.yml and
              extension-release.yml (the extension's checks, and its store uploads, run by hand),
              wording.yml (no tipping wording), the PR template
```

## Rules for both apps

- **Keep a PR to one app.** CI is path-filtered: `ci.yml` runs for `apple/**`, the Windows workflows for `windows/**` (plus their own files). Shared files (this one, the root README, `.github/scripts/roadmap.sh`) can change with either.
- **Privacy is the headline feature.** No servers, analytics, crash reporters or SDKs with a network side-channel. Each app's privacy policy is a store listing's policy: keep it accurate.
- **Be a good guest to AO3.** Every request goes through the app's AO3 client and its 1 request/second throttle; never retry a POST.
- **Search never guesses.** Typed words stay keywords; only picked suggestions and explicit `key:value` tokens become filters.
- **The Swift app is the reference.** The Windows app ports its behavior; don't change `apple/` from a Windows PR.
- **Releases are the maintainer's.** Don't push `windows-v*` or `v*` tags, upload to a store, or change store metadata, version numbers or signing unless the maintainer asks.
- **No tips or donations.** Nothing a reader sees asks for a tip or a donation or calls Cloud+
  support for the developer; Cloud+ is a paid plan with its own features. The GitHub Sponsors link
  may stay. `wording.yml` runs `.github/scripts/no-tipping.py` over the website, READMEs, store text,
  App Review notes, What's New, the Apple string catalog and the Windows strings and screens.
- **Describe the app the same way everywhere.** The root README's opening and FAQ, `CITATION.cff`, `website/index.html` (its meta tags and FAQ data) and `website/llms.txt` are what search engines and AI answer engines quote. When a fact in one changes (platforms, minimum OS, price, a headline feature), update the others in the same PR.
- **One What's New for every app.** A release's highlights go in `changelog/whats-new.json`
  (short, grouped by theme, `platforms` for a theme only one app has); both apps show it and
  the store notes come from it. Shared like this file, it can change with either app.
- **The policy pages are generated.** After editing `PRIVACY.md`, `SUPPORT.md`, either
  `windows/PRIVACY.md`, either `ACCESSIBILITY.md`, `website/index.html` or `website/llms.txt`,
  run `python3 .github/scripts/website-docs.py` and commit the pages it rewrites in `website/`
  (the HTML pages and their `.md` copies, `index.md` and `llms-full.txt`). `website.yml` fails
  while they're stale.
- **Roadmap IDs are permanent.** Apple items are `RM-001` up, Windows items `RM-101` up; never renumber or reuse one.
