# Accessibility: Fanficly for iPhone, iPad and Mac

This covers Fanficly for iPhone, iPad and Mac. For the Windows app, see [Accessibility in Fanficly for Windows](https://fanficly.app/accessibility/windows).

Fanficly is built to be a calm, flexible reading app, with particular attention
to readers who need **larger text** or a **darker interface**.

## Larger Text

- Story text runs from 12 to 60 points, more than three times the 18-point
  default, with independent **line-spacing**, **paragraph-spacing**, and
  **column-width** controls to space it for comfortable reading.
- Story text starts at your device's **text size** (Settings › Accessibility ›
  Display & Text Size › Larger Text, or the Text Size control): 18 points at
  the standard size, and up to 56 points at the largest accessibility size.
  Once you've set a size or saved a profile, the reader keeps your choice.
- **Bold text** and **character-spacing (kerning)** controls give heavier
  strokes and looser letterforms for readers who need them. When **Bold Text**
  is on in your device's accessibility settings, story text is bold too.
- Several font families are available, including highly legible choices.

## Dark Interface

- Six reading themes — **Light**, **Sepia**, **Dark**, **OLED Black**,
  **Dracula Navy**, and **Match System** — let you choose a low-glare or
  true-black background for low-light reading and reduced eye strain.
- The reader's navigation bar and chapter indicator are themed to match, so
  there are no bright flashes when opening or leaving a story.

## Listen aloud

- **"Listen"** reads any chapter aloud with your device's high-quality
  text-to-speech, for hands-free reading or readers who prefer audio. It
  advances chapter to chapter on its own and keeps playing in the background and
  from the lock screen, with standard Now Playing controls.
- The spoken paragraph is **highlighted and scrolled into view** as it's read,
  so it's easy to follow along.
- Voice and speaking rate are adjustable in Reader settings, and on supported
  devices you can narrate with your own **Personal Voice**. Narration is fully
  on-device — no network, no data usage.

## Voice Control

Fanficly works with Voice Control on iPhone, iPad and Mac (Settings ›
Accessibility › Voice Control), so you can search, read, listen and manage your
Library by voice alone.

- **Every control has a name.** Say "Show names" to see them, then
  "Tap" and the name. Buttons that show only an icon or a value also answer to
  a shorter or more natural word:
  - In the reader: **"Tap Aa"** (or "Reader settings"), **"Tap Chapters"** (or
    "Contents"), and **"Tap Options"** (or "More" in a saved story) for
    Share, Download and the story's other options.
  - The Listen bar: **"Tap Play"**, **"Tap Pause"**, **"Tap Rewind"** (previous
    paragraph), **"Tap Skip"** (next paragraph), **"Tap Speed"**, **"Tap
    Timer"**, **"Tap Stop"**, and **"Tap Now reading"** (or the chapter it
    shows) to pick a chapter to listen to.
  - Search: **"Tap Filters"**, **"Tap Sort"**, **"Tap Clear text"**, and
    "Tap" with the text a filter shows, to remove that filter.
  - **"Tap Refresh"** on Subscriptions, Bookmarks, AO3 lists and Comments.
- **Turning pages.** In page by page, say **"Swipe left"** for the next page
  and **"Swipe right"** for the previous one, or "Show grid" and tap a number
  on the right or left third of the page. In the scrolling modes, say "Scroll
  down" and "Scroll up" (in swipe by chapter, "Swipe left" and "Swipe right"
  change chapter). On the Mac and on an iPad with a menu bar, the Reader menu
  has **Next Page**, **Previous Page**, **Next Chapter** and **Previous
  Chapter**: say "Click Reader", then "Click Next Page". Tap the middle of the page (or use
  "Show grid") to show or hide the reader's controls.
- **Swipe actions have named alternatives.** Everything you can do by swiping
  a row (delete, star, pin, unfollow) is also in its menu: say "Long press" and
  the story's title, then tap the action. "Tap" and a title opens the story.
- **Typing.** Dictate into the search box, then tap the keyboard's Search key
  (on a Mac, say "Press Return") or pick a suggestion by its name.
- "Show numbers" works everywhere too, if you'd rather not say names.

## More reading-comfort features

- Continuous-scroll, swipe-by-chapter, or page-by-page reading modes.
- A **Keep screen awake** toggle stops the display from dimming or locking while
  you read.
- Your exact reading position is saved and restored, down to the paragraph, so
  you never lose your place.
- **Reader profiles** save complete typography setups under a name, and
  iPhone, iPad, and Mac each keep their own settings — useful when different
  readers (or different lighting conditions) need very different text.
- **Keyboard support**: in the reader, the arrow keys, Page Up / Page Down
  and Space (Shift+Space back) turn pages or scroll a screenful with a
  hardware keyboard or a Bluetooth page turner, and the Mac app has a global interface zoom in the View menu (⇧⌘+ / ⇧⌘−; ⌘0 for actual size), separate from the story's text size (⌘= / ⌘− in the Reader menu).
- All reading preferences persist across the app and between sessions.

## Native by design

Fanficly is built with native SwiftUI, so the rest of the app inherits system
accessibility behaviors such as Dynamic Type, Bold Text, and Dark Mode. The
reader keeps its own text size (so you can read larger or smaller than the rest
of your device), starting from your system text size and following Bold Text as
described above. Improving support for assistive technologies like VoiceOver is
an ongoing effort.

## On the App Store

The App Store product page lists the accessibility features Fanficly claims on
iPhone, iPad and Mac, by Apple's criteria for each: VoiceOver, Voice Control,
Larger Text, Dark Interface and Differentiate Without Color Alone. The answers live in `fastlane/accessibility.json`;
[docs/RELEASING.md](https://github.com/yennster/fanficly/blob/main/apple/docs/RELEASING.md#accessibility-declarations) explains each
one and how they're published.

## Feedback

Accessibility is never "done." If something isn't working for you, please tell
us in [GitHub Discussions](https://github.com/yennster/fanficly/discussions) —
we want to hear about it.

---

This is the Markdown version of https://fanficly.app/accessibility, published from [apple/ACCESSIBILITY.md](https://github.com/yennster/fanficly/blob/main/apple/ACCESSIBILITY.md) in Fanficly's public repository.
