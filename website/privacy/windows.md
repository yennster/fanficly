# Privacy Policy: Fanficly for Windows

Effective: 2026-12-28

This policy covers Fanficly for Windows, the app in the Microsoft Store. The iPhone, iPad and Mac app has [its own policy](https://fanficly.app/privacy).

## What we collect

**Nothing**, unless you choose to sign in to Fanficly Cloud, the optional account described [below](https://fanficly.app/privacy/windows#fanficly-cloud-optional-account).

The app itself talks to no server of ours. It has no analytics, automatic crash reporting, telemetry or advertising SDKs, and it logs no device identifiers anywhere off your PC. Diagnostics for a support request leave your PC only when you send them yourself (see [Getting help](https://fanficly.app/privacy/windows#getting-help)).

## What is stored on your PC

Everything below lives in Fanficly's own app storage: the package's local data folder when installed from the Microsoft Store, or `%LOCALAPPDATA%\Fanficly` when run from a developer build.

- **Your AO3 session.** If you sign in, your AO3 username and AO3's session cookies are stored encrypted with Windows Data Protection (DPAPI) for your Windows account only. Another Windows user on the same PC can't read them. Your password is sent once to AO3 when you sign in and is never stored. Signing out asks AO3 to end the session, then deletes the cookies and username.
- **Your library.** In a database file (`library.sqlite`) on your PC:
  - works you've saved, and their chapter text if you downloaded it
  - folders, stars and pins, and your own notes and tags on saved works
  - reading positions, recently viewed works and reading stats
  - followed works and authors, and the list of your AO3 subscriptions
  - saved searches and filters, works you've hidden, and tags and authors you've blocked
- **Downloads.** EPUB files you downloaded for offline reading, in a `Downloads` folder next to the library.
- **Your preferences** (theme, reader profiles and typography, sort order, voice and so on) are kept in a settings file. That file also holds:
  - your last 10 searches, which are never synced or backed up;
  - whether you confirmed you're 17 or older;
  - which works you've left kudos on, as work numbers only, deleted when you sign out;
  - the size and position of the window.
- **Your Fanficly Cloud sign-in**, if you sign in: the access and refresh tokens Fanficly Cloud issues, encrypted with Windows Data Protection for your Windows account only (`Credentials\cloud_session.bin`), and a record of what was last synced, your account's email and plan and the Cloud+ pass (`FanficlyCloud\sync-state.json`). Signing out deletes both.
- **Widget data.** The story you read last, your reading streak, your folders, saved searches, subscriptions and a recommendation are kept in a small file that Fanficly's own widgets read, so the Windows Widgets board can show them.
- **A local diagnostic log** (`Logs\fanficly.log`). It records errors, which can include a work's title or number, an author, a fandom or tag name, a saved search's name, or a web address. It also records one line for each request to AO3 with only the kind of page (for example `/works/{id}`), the response code and how long it took, never which work, author, tag or search it was, and connection details such as whether a proxy is in use and which HTTP version AO3 answered with. It never records passwords or cookies. It's capped at 512 KB, Fanficly never sends it anywhere, and clearing Recently Viewed deletes it.
- **A short record of recent app crashes** (`Logs\crashes.txt`): for each of the last 10 times the app closed on an error it couldn't handle, the date, the app build and the error's type name (for example `NullReferenceException`). No message, stack trace or story content is kept. Fanficly never sends it anywhere; it only goes into a message you send from Settings → About → Get Help.
- **A count of AO3 errors since launch** and the kind of the last one (for example `HTTP 503` or `Timed out`), kept in memory only and gone when the app closes.
- **The taskbar jump list.** Right-clicking Fanficly on the taskbar shows "Continue “title”" for the story you read last. Windows keeps that list on your PC.
- **A cached Popular list.** This is the daily snapshot of popular fandoms, ships and characters.

None of this is sent to us unless you sign in to Fanficly Cloud (below). Otherwise, the only way any of it leaves your PC is the optional sync described next. You can also choose to export your library as a file (Settings → Sync → Export Library File), as a spreadsheet of your works (Settings → Sync → Export Spreadsheet), or as EPUB files of your downloaded stories (Settings → Storage → Export All Downloaded EPUBs); those files are made on your PC and go only where you save them, and importing a library file only reads the file you pick.

## Getting help

Settings → About → Get Help adds diagnostics to a support request. You see them in the email or post before you send it, and you can edit or delete any of them. They hold only versions, settings, counts and kinds: the app version and build, the PC's maker model and processor type (never its name), the Windows version, language and text size, whether you are signed in to AO3 or your AO3 session has expired, whether you are signed in to Fanficly Cloud and have Cloud+ (never the account names), whether the library backup is on and whether its last run failed, how many works, downloaded works, folders, followed works and authors, AO3 subscriptions, hidden works and blocked tags or authors you have, whether the mature filter is on, your reader mode, font size and image setting, the AO3 error count and the crash record above. They never include your username, email address, work titles, links, notes or searches.

- **Email the developer** opens your own mail app with the diagnostics in a new message. Nothing is sent until you press Send, and you can edit or delete any of it first.
- **Ask in GitHub Discussions** opens a new discussion on GitHub in your browser with a shorter version of the diagnostics in the post: without Cloud+ or the mature filter, and with counts as ranges (for example "10–49 works"). GitHub Discussions are **public**: read and edit the text before you post it. GitHub's own [privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) covers what you post there.

## Sync (your folder, not ours)

Sync is **off** until you turn it on in Settings → Sync and choose a folder. That folder is usually one that a cloud service you already use keeps in sync, such as OneDrive, Google Drive, Dropbox, Box or iCloud Drive (with iCloud for Windows). If you turn sync on without choosing one, Fanficly uses a Fanficly folder in your OneDrive when OneDrive is set up on the PC. While sync is on, Fanficly writes these files there:

- **`library_backup.json`.** It holds:
  - your saved works, including downloaded chapter text
  - folders, your notes and tags on saved works, reading positions and reading stats
  - your AO3 bookmarks and subscriptions lists (each subscription tagged with the AO3 username it belongs to)
  - saved searches and filters, hidden works, and blocked tags and authors
  - the authors you follow, with the works of theirs Fanficly has already seen so it only tells you about new ones
  - a short record of what you deleted (work numbers and folder, saved search and filter names, with the date), kept for 90 days so a delete on one device reaches your others
  - your reader settings, your content settings, and whether you confirmed you're 17 or older
- **`library_backup.prev.json`.** The previous `library_backup.json`, kept each time Fanficly replaces it, so a bad write can be undone.
- **`fanficly-settings-sync.json`.** It holds:
  - your reader profiles
  - the story you read last and how far you got (its title, author, chapter and paragraph)
  - your reading-streak days

These files are as private as the folder you chose. They are governed by the terms of whichever service syncs that folder, which may be Microsoft for OneDrive, Google for Google Drive, Dropbox, Box or Apple for iCloud. We can't access, read or delete them. Turning sync off stops Fanficly from writing to the folder. **Clear Synced Data** in Settings → Sync deletes the library backup and its previous copy from the folder; delete `fanficly-settings-sync.json` yourself if you want that gone too. Uninstalling Fanficly doesn't touch the sync folder.

## Fanficly Cloud (optional account)

**Fanficly Cloud** ([cloud.fanficly.app](https://cloud.fanficly.app)) is an optional online account that keeps your library the same on all your devices (Windows, iPhone, iPad, Mac and the web) and lets an AI assistant such as Claude or ChatGPT read and update it when you ask. The app talks to it only after you sign in under Settings → Fanficly Cloud, and stops when you sign out.

Signing in opens Fanficly Cloud's own sign-in page in your web browser, where you enter your email and the 6-digit code it sends you; there is no password. The page then hands the sign-in back to Fanficly through a one-time address on your own PC (`127.0.0.1`), which only Fanficly listens on and only while it waits. While you're signed in, the app syncs with Fanficly Cloud a few seconds after you change your library, when you open the app, when you come back to its window after a minute or more away, and every ten minutes while it's open:

- **Sent to and received from Fanficly Cloud:** each AO3 work in your Library with its AO3 details (title, author, summary, tags, counts and dates), when you saved it, how far you've read, whether it's starred, pinned or followed, its folders, your notes and personal tags on it, and whether its text is downloaded on this PC; works you remove from your Library; your reading position in each work (chapter and paragraph); and your reading time per work per day with the work's title, author, fandoms, rating and word count, as the Stats tab keeps it
- **Never sent:** the text of chapters, imported books, your AO3 login, saved searches, hidden works, blocked tags, settings, and anything else not listed above
- **Received from Fanficly Cloud:** the same kinds of data from your other devices, the web and your assistant, which the app merges into your library, plus your account's email and plan and a signed **Cloud+ pass** that says whether your account has Cloud+, kept in app storage and checked on your PC

Fanficly Cloud keeps this data under its own [privacy policy](https://cloud.fanficly.app/privacy), which says who processes it and for how long. You can see it there and delete it at any time: Account → Delete account erases your account and everything it holds.

## What your PC sends to AO3

Fanficly makes requests directly to `archiveofourown.org` on your behalf, the way a web browser does. Every request identifies the app in its User-Agent (`Fanficly/<version>`, with a link to this repository), and the app never sends more than one request a second.

- **Reading:** the app fetches a work's pages, downloads its EPUB when you choose to download it for offline reading, and downloads the format you pick when you export it. "Report this work" opens AO3's report page in your web browser.
- **Search, Browse and Popular:** the app fetches AO3's search, fandom and tag pages. While you type in the search box, the last few words you typed are sent to AO3's tag autocomplete to suggest exact tags. AO3's own search form does the same lookup. Popular refreshes at most once a day.
- **Signing in:** the app sends your username and password to AO3's login form and keeps the session cookie AO3 returns.
- **Your account pages:** the app fetches your bookmarks, Marked for Later, reading history and subscriptions pages, but only while you're signed in and only when you open them or the app checks for updates.
- **New-chapter checks:** the app fetches the pages of works and authors you follow, your subscriptions list if you're signed in, and AO3's search results for saved searches you've turned alerts on for, so it can tell you about new chapters and works. This happens while Fanficly is open, about every four hours. When installed from the Store it also happens from a Windows background task with the same interval, which needs an internet connection and skips its run while Fanficly is open.
- **Comments, kudos, bookmarks and subscribing:** if you're signed in and choose to post a comment, leave kudos, save an AO3 bookmark or subscribe to a work, the app sends that action to AO3. Comment text and bookmark notes and tags go only to AO3, which hosts them and moderates comments.

Notifications about new chapters and new fics are created on your PC and shown by Windows. Nothing passes through a notification server of ours.

## Microsoft and Windows

- **The Store.** Fanficly is distributed through the Microsoft Store. The Store handles installs, updates and ratings under Microsoft's own privacy statement. When you choose to rate Fanficly, the rating dialog belongs to the Store.
- **Crash reports.** Like any Windows app, Windows' own error reporting may send crash data to Microsoft, depending on your Windows diagnostic data settings. Microsoft can share aggregated crash reports with app publishers. Fanficly adds nothing to those reports and sends no crash reports of its own.
- **Voices.** Listen uses the voices installed in Windows, and speech is generated on your PC.
- **Clipboard and drag and drop.** Fanficly reads the clipboard only when you press Ctrl+V outside a text box, and reads a dropped item only when you drop it on its window, in both cases just to find an AO3 work link to open. Nothing else is kept.

## Reader features

- **Story images (optional).** Some authors embed images in their works. Those images are hosted on third-party sites the author chose, not on AO3.
  - **Show images in stories** is **off** by default.
  - When it's on, the app fetches those images directly from the image host while you read, the way a web browser would, and that host sees your IP address.
  - While **Filter mature & explicit works** is on, Mature and Explicit works stay text-only.
  - The app loads only `https` images, never loads one from AO3 itself, and never sends your AO3 session cookie to an image host.
  - Images are never saved with works you download for offline reading.
  - With the setting off, the app never requests anything from a third-party image host.
- **Export.** Exporting a work downloads AO3's own EPUB, AZW3, MOBI, PDF or HTML file into a temporary folder on your PC, then hands it to the Windows share sheet, or copies it to a location you pick with "Save a copy as". Where it goes from there is up to you.
- **Listen.** Read-aloud uses Windows' on-device speech synthesis. No story text is sent anywhere to be spoken. While it plays, Windows' media controls show the chapter, author and work title, on your PC only.
- **Reading position and time.** Where you are in each story, and how long you've spent reading, are recorded on your PC as described above. They leave the PC only through the optional sync and, if you signed in, Fanficly Cloud.
- **Keep screen awake.** While you read, Fanficly asks Windows to keep the display on (you can turn this off in Settings). Nothing is recorded.

## Cookies

The only cookies Fanficly stores are AO3's own, set by AO3 when you sign in. Under GDPR and ePrivacy rules these are strictly necessary for a service you explicitly asked for, so no consent banner is needed. Fanficly sets no cookies of its own.

## Your rights under GDPR and CCPA

The app collects no data, so unless you use Fanficly Cloud we hold no copy of your information to give you, correct or delete. Your data is only on your PC and, if you turned sync on, in the folder you chose. If you signed in to Fanficly Cloud, what it holds is covered by its [privacy policy](https://cloud.fanficly.app/privacy), and you can see it and delete it on cloud.fanficly.app yourself (Account → Delete account); signing out in the app only stops this PC syncing.

**To delete everything Fanficly stored on your PC,** uninstall it. Windows then removes the app's local data folder, which holds the library, settings, downloads, log and encrypted sign-in. If you turned sync on, use **Clear Synced Data** first, or delete the Fanficly files from your sync folder yourself. If you ran a developer build, also delete `%LOCALAPPDATA%\Fanficly`.

**To get or delete your AO3 account data,** ask AO3 directly. They are responsible for your account.

## Age

AO3 requires its users to be at least 13. Fanficly is rated for ages 17 and up, because explicit works can be found through search, and it asks you to confirm your age the first time it starts. "Filter mature & explicit works" is on by default.

## Fanficly Cloud+

Settings → App color & icon has a "Get Fanficly Cloud+" button. It opens cloud.fanficly.app/plus in your web browser, where Fanficly Cloud+, a subscription to Fanficly Cloud, is sold under that service's own terms and privacy policy. Opening the page sends nothing from the app. The app itself sells nothing. Cloud+ unlocks here through the signed Cloud+ pass Fanficly Cloud sends while you're signed in (above), which the app checks on your PC; it keeps only the pass and whether Cloud+ is unlocked.

## The fanficly.app website

This section is about the website, not the app. The fanficly.app website is hosted on Cloudflare, which, like any web host, receives your IP address and browser details with each request in order to serve the page. The site uses Cloudflare Web Analytics to count page views. It sets no cookies, stores nothing in your browser, and does not identify you, fingerprint you or follow you to other sites. For each page view Cloudflare records the time, the page's address, the referring page, your country (worked out from your IP address, which Cloudflare discards rather than stores), your browser, operating system and device type, and how the page performed (load timings, Core Web Vitals and the browser's memory use). The app never loads the website's analytics; a link in the app that opens a fanficly.app page in your browser, such as this policy, counts as a page view like any other visit.

## Changes

If the app ever starts collecting data (we don't intend to), we will:

1. publish a new version of this policy here;
2. update the app;
3. explain the change in the app before it takes effect.

## Contact

Questions about this policy, and anything else: [GitHub Discussions](https://github.com/yennster/fanficly/discussions). See [Help and feedback](https://fanficly.app/support) for where to post what.

---

This is the Markdown version of https://fanficly.app/privacy/windows, published from [windows/PRIVACY.md](https://github.com/yennster/fanficly/blob/main/windows/PRIVACY.md) in Fanficly's public repository.
