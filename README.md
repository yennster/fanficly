# Fanficly: an AO3 reader app for iPhone, iPhone Duo, iPad, Mac and Windows

Fanficly is an ad-free app for reading fanfiction from [Archive of Our Own (AO3)](https://archiveofourown.org) on iPhone, iPhone Duo, iPad, Mac and Windows. It's free to download and read, and its source code is public. It needs no account and has no ads and no analytics: everything runs on your device and talks directly to AO3. [Fanficly Cloud](https://cloud.fanficly.app/), a separate and optional online service, adds a web library and a connector for AI assistants, and keeps your library in sync across devices when you sign in from the app; its optional paid plan, Fanficly Cloud+, also unlocks the app's extra colors and icons.

<a href="https://apps.apple.com/app/id6775897153"><img src="website/assets/badges/app-store.svg" alt="Download on the App Store" height="50"></a> <a href="https://apps.microsoft.com/detail/9PH24K7ZCZTX"><img src="website/assets/badges/microsoft-store.svg" alt="Get it from Microsoft" height="50"></a>

[App Store](https://apps.apple.com/app/id6775897153) (iPhone, iPhone Duo, iPad and Mac) · [Microsoft Store](https://apps.microsoft.com/detail/9PH24K7ZCZTX) (Windows) · [fanficly.app](https://fanficly.app)

<img src="apple/screenshots/showcase.png" alt="Fanficly on iPhone: search, privacy and reader settings">

## What it does

- **Search that does what you typed.** Keywords go to AO3's own search, and live tag suggestions turn words into exact filters with one tap. `teen wolf` means Teen Wolf.
- **A reader made for long stories.** Scroll, swipe by chapter or turn pages like a book, with two-page spreads on wide screens, themes, fonts, named typography profiles and find in the story.
- **Your library, offline.** Save stories, read them without a connection, sort them into folders, and pick up at the exact paragraph you left.
- **New chapter alerts.** Follow works and authors without an account and get a notification when something new is posted. Turn on alerts for a saved search to hear about new fics that match it.
- **Listen.** Stories read aloud with the device's own voices, nothing sent anywhere.
- **Stats and a yearly wrap.** Stories finished, time and words read, your streak and your top fandoms, all computed on your device.
- **Optional AO3 account.** Sign in for your AO3 subscriptions, bookmarks, comments and kudos. Your password is never stored.

## Pick your platform

Every app has the same core features. Open a platform for its screenshots, extras and docs. The iPhone, iPhone Duo, iPad and Mac sections share one guide: [features](apple/README.md#features) · [build and run](apple/README.md#development) · [accessibility](https://fanficly.app/accessibility) · [roadmap](apple/docs/ROADMAP.md) · [privacy](https://fanficly.app/privacy).

<details>
<summary><b>iPhone</b>: the SwiftUI app, iOS 17 and later</summary>
<br>

| Search | Reader | Library | Browse |
| :---: | :---: | :---: | :---: |
| <img src="apple/docs/screenshots/iphone/02-search-results.png" width="180" alt="Search results on iPhone"> | <img src="apple/docs/screenshots/iphone/03-reader.png" width="180" alt="A story in the reader on iPhone"> | <img src="apple/docs/screenshots/iphone/04-library.png" width="180" alt="The Library on iPhone"> | <img src="apple/docs/screenshots/iphone/05-browse.png" width="180" alt="Browse by fandom on iPhone"> |

Home-screen and lock-screen widgets, the Safari share sheet, and lock-screen controls while a story is read aloud.

**Docs:** [the Apple app guide](apple/README.md) · [all iPhone screenshots](apple/docs/screenshots/iphone/)

</details>

<details>
<summary><b>iPhone Duo</b>: the same app, folded and unfolded</summary>
<br>

| Folded: search | Folded: reader | Folded: library |
| :---: | :---: | :---: |
| <img src="apple/docs/screenshots/duo-outer/02-search-results.png" width="200" alt="Search results on iPhone Duo's outer display"> | <img src="apple/docs/screenshots/duo-outer/03-reader.png" width="200" alt="The reader on iPhone Duo's outer display"> | <img src="apple/docs/screenshots/duo-outer/04-library.png" width="200" alt="The Library on iPhone Duo's outer display"> |

<img src="apple/docs/screenshots/duo-inner/03-reader.png" width="640" alt="Unfolded, the reader shows two pages like an open book">

Unfolded, the reader becomes an open book with the fold as its spine. Folding or unfolding keeps your place in the story.

**Docs:** [the Apple app guide](apple/README.md) · screenshots: [folded](apple/docs/screenshots/duo-outer/), [unfolded](apple/docs/screenshots/duo-inner/)

</details>

<details>
<summary><b>iPad</b>: sidebar layout and Split View</summary>
<br>

| Search | Reader | Library | Browse |
| :---: | :---: | :---: | :---: |
| <img src="apple/docs/screenshots/ipad/02-search-results.png" width="190" alt="Search results on iPad"> | <img src="apple/docs/screenshots/ipad/03-reader.png" width="190" alt="A story in the reader on iPad"> | <img src="apple/docs/screenshots/ipad/04-library.png" width="190" alt="The Library on iPad"> | <img src="apple/docs/screenshots/ipad/05-browse.png" width="190" alt="Browse by fandom on iPad"> |

A sidebar beside every screen, two-page spreads in landscape, and page turns from a hardware keyboard or a Bluetooth page turner.

**Docs:** [the Apple app guide](apple/README.md) · [all iPad screenshots](apple/docs/screenshots/ipad/)

</details>

<details>
<summary><b>Mac</b>: the same app through Mac Catalyst</summary>
<br>

| Search | Reader settings |
| :---: | :---: |
| <img src="apple/screenshots/final/mac/01-search-plain-english.png" width="400" alt="Search on the Mac"> | <img src="apple/screenshots/final/mac/03-customize-every-page.png" width="400" alt="Reader settings on the Mac"> |

A resizable window, ⌘1–9 for the tabs, ⌘+ / ⌘− for the story's text size, interface zoom from the View menu (⇧⌘+ / ⇧⌘−, ⌘0), arrow keys, Page Up / Page Down or a Bluetooth page turner to turn pages, ⌘← / ⌘→ for chapters, ⌘L to listen, ⌘F to search and ⌘R to refresh.

**Docs:** [the Apple app guide](apple/README.md) · [all Mac screenshots](apple/screenshots/final/mac/)

</details>

<details>
<summary><b>Windows</b>: WinUI 3, Windows 10 and 11, x64 and ARM64</summary>
<br>

<img src="windows/docs/screenshots/showcase.jpg" alt="Fanficly on a Windows desktop and tablet">

Widgets on Windows 11, taskbar jump lists, sync through OneDrive or any folder you already sync, keyboard, controller and Narrator support. The backup format matches the Apple app, so a PC and an iPhone can share one library.

**Docs:** [features and setup](windows/README.md) · [build and run](windows/README.md#development) · [accessibility](https://fanficly.app/accessibility/windows) · [roadmap](windows/ROADMAP.md) · [privacy](https://fanficly.app/privacy/windows) · screenshots: [desktop](windows/docs/screenshots/desktop/), [tablet](windows/docs/screenshots/tablet/), [narrow window](windows/docs/screenshots/compact/)

</details>

The screenshots come from each app's demo mode and are regenerated by the release tooling, so they track what shipped.

## For developers

| App | Folder | Built with | Developer docs |
| --- | --- | --- | --- |
| iPhone, iPhone Duo, iPad and Mac | [`apple/`](apple/) | SwiftUI, Swift 6 (Mac via Catalyst) | [README](apple/README.md#development) · [contributing](apple/CONTRIBUTING.md) · [releasing](apple/docs/RELEASING.md) |
| Windows | [`windows/`](windows/) | C#, .NET 10, WinUI 3, Native AOT | [README](windows/README.md#development) · [contributing](windows/CONTRIBUTING.md) · [Store](windows/MICROSOFT_STORE.md) |

The two apps share behavior, not code: the Windows app is a port of the Swift app, which stays the reference implementation. Both are developed on `main`.

<details>
<summary>Repository layout</summary>

```text
apple/        the iPhone, iPhone Duo, iPad and Mac app (Xcode project from project.yml)
windows/      the Windows app (Fanficly.Windows.slnx)
website/      fanficly.app (static site on Cloudflare Workers)
CITATION.cff  machine-readable summary of the app (GitHub's "Cite this repository")
.github/      CI: ci.yml for apple/, windows-*.yml for windows/; release.yml and
              store-assets.yml release the Apple app (apple/docs/RELEASING.md);
              scripts/roadmap.sh lists both roadmaps
```

CI is split by app: a change under `apple/` runs the Apple workflow, a change under `windows/` runs the Windows ones, and a pull request that touches both runs both.

</details>

## FAQ

### What is Fanficly?

Fanficly is an app for reading fanfiction from Archive of Our Own (AO3). It searches AO3 with live tag suggestions and every AO3 filter, keeps a library you can read offline, remembers your place in each story down to the paragraph, and reads stories aloud with your device's own voices.

### Is Fanficly free?

Fanficly is free to download and read on the [App Store](https://apps.apple.com/app/id6775897153) and the [Microsoft Store](https://apps.microsoft.com/detail/9PH24K7ZCZTX), and it has no ads. Every reading feature stays free. **Fanficly Cloud+**, an optional paid subscription (the paid plan of Fanficly Cloud), makes your AI assistant's library edits unlimited, adds the Fanficly extension for Safari, Chrome and Opera to save AO3 works from a desktop browser, deeper reading stats and a yearly recap on the web, and includes every app color with a matching icon and a Cloud+ badge for shared stats.

### Which devices does Fanficly run on?

iPhone and iPad with iOS 17 or later (including iPhone Duo, folded and unfolded), Macs with macOS 14 Sonoma or later, and PCs with Windows 10 (version 2004 or later) or Windows 11, on x64 and ARM64.

### Does Fanficly work with Bluetooth page turners?

Yes. Page turners and scroll remotes that pair as a Bluetooth keyboard (arrow keys, Page Up and Page Down, or Space) turn the page in page-by-page mode and scroll a screenful in the scrolling modes, on iPhone, iPad, Mac and Windows. Ring and handheld scrollers in touch mode swipe and tap like a finger. Remotes that only send volume presses (a camera or volume mode) turn pages too once you switch on Volume buttons turn pages in the reader settings, on iPhone, iPad and Windows; the Mac has no volume buttons for them to press.

### Do I need an AO3 account?

No. Searching, reading, saving works, keeping them for offline reading, and following works and authors all work without an account. Signing in to AO3 is optional and adds your AO3 bookmarks, subscriptions, comments and kudos. Your password goes only to AO3 and is never stored.

### Can I read AO3 fanfiction offline?

Yes. Keep a work on your device for offline reading and its chapters are stored there.

### Will Fanficly tell me when a story updates?

Yes. Follow a work or an author and Fanficly checks in the background, then sends a notification when a new chapter or a new work is posted. Turn on alerts for a saved search and it tells you when a new fic matching it is posted. This needs no account.

### Does Fanficly collect my data?

No. Fanficly needs no account, and it has no analytics, no ads and no tracking. Your library, reading progress and settings stay on your devices. On Apple devices, reader profiles, your last-read position and your reading-streak days sync through your own iCloud, and you can turn on a full library backup there too. On Windows, sync is off until you pick a folder, such as OneDrive or any folder you already sync. Fanficly Cloud, our optional online service, sees only what you choose to send it, and never the text of a story.

### What is Fanficly Cloud?

Fanficly Cloud is an optional online service at [cloud.fanficly.app](https://cloud.fanficly.app/), separate from the app: you never need it to read. It keeps your reading log on the web and connects it to AI assistants such as Claude and ChatGPT through an MCP connector, so you can ask about your own reading and have the assistant save, tag and organize works. Sign in from the app (Settings → Fanficly Cloud) and your library, notes, folders, reading progress and reading time sync automatically between your devices, the web and your assistant. It also has reading stats, shelves you can share, ratings, reviews and a reading profile, all private until you share them. A free account includes all of that with 30 assistant edits a month. Fanficly Cloud+, its paid plan, costs $2.99 a month or $24.99 a year on the web and adds unlimited assistant edits, deeper stats, a yearly recap, smart shelves, recommendations, a weekly digest and notes search. Fanficly Cloud never fetches or stores story text, and Cloud+ never sells or unlocks stories.

### How does Fanficly get stories from AO3?

AO3 has no public API, so Fanficly reads the same web pages the AO3 website serves, at most one request a second, with a User-Agent that names the app and links to this repository.

### Is Fanficly affiliated with AO3?

No. Fanficly is an independent app, not affiliated with, endorsed by or sponsored by AO3 or the Organization for Transformative Works. Every work is hosted and moderated by AO3.

### Where do I report a bug or ask for a feature?

In [GitHub Discussions](https://github.com/yennster/fanficly/discussions). Bug reports, feature requests, questions and comments all go there, and anyone can read them. The [support page](https://fanficly.app/support) says what to include.

### Is Fanficly's source code available?

Yes. The source code for every app is public in this repository under the [PolyForm Noncommercial License 1.0.0](LICENSE), which allows reading, changing and sharing it for any noncommercial purpose.

## Privacy

The apps collect nothing. Each store listing links its own policy: [fanficly.app/privacy](https://fanficly.app/privacy) for iPhone, iPhone Duo, iPad and Mac, and [fanficly.app/privacy/windows](https://fanficly.app/privacy/windows) for Windows. The website builds them from [PRIVACY.md](PRIVACY.md) and [windows/PRIVACY.md](windows/PRIVACY.md).

## Contributing

PRs welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md), then the guide for the app you're changing. Be kind, be patient with reviewers. See [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

Fanficly is not affiliated with AO3 or the Organization for Transformative Works.

## License

[PolyForm Noncommercial License 1.0.0](LICENSE).
