#!/usr/bin/env python3
"""Builds fanficly.app's privacy, accessibility and support pages from the repository's Markdown.

The Markdown files stay the source of truth (the apps' docs and the stores link
the website's copies): edit them, then run

    python3 .github/scripts/website-docs.py           # rewrite the pages
    python3 .github/scripts/website-docs.py --check   # fail if a page is stale

from the repository root. The website workflow runs --check on every pull
request that touches the Markdown, the pages or this script.

Standard library only, so it runs anywhere. It understands the Markdown these
files use (headings, paragraphs, nested bullet and numbered lists, bold,
italics, inline code, links and autolinks) and stops with an error on anything
else (a table, a code block, a quote, raw HTML) rather than publish it wrong.
"""

from __future__ import annotations

import html
import posixpath
import re
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SITE = "https://fanficly.app"
REPO_BLOB = "https://github.com/yennster/fanficly/blob/main/"
REPO_TREE = "https://github.com/yennster/fanficly/tree/main/"


@dataclass(frozen=True)
class Page:
    source: str  # Markdown file, relative to the repository root
    url: str  # path on fanficly.app
    output: str  # HTML file, relative to the repository root
    description: str


PAGES = [
    Page("PRIVACY.md", "/privacy", "website/privacy.html",
         "Fanficly's privacy policy for iPhone, iPhone Duo, iPad and Mac. Fanficly collects nothing: no servers, no analytics, no tracking."),
    Page("windows/PRIVACY.md", "/privacy/windows", "website/privacy/windows.html",
         "Fanficly's privacy policy for Windows. Fanficly collects nothing: no servers, no analytics, no tracking."),
    Page("apple/ACCESSIBILITY.md", "/accessibility", "website/accessibility.html",
         "Accessibility in Fanficly for iPhone, iPhone Duo, iPad and Mac: larger text, dark themes, VoiceOver and Listen."),
    Page("SUPPORT.md", "/support", "website/support.html",
         "Get help with Fanficly, report a bug, or ask for a feature in GitHub Discussions."),
    Page("windows/ACCESSIBILITY.md", "/accessibility/windows", "website/accessibility/windows.html",
         "Accessibility in Fanficly for Windows: Narrator, keyboard, larger text, dark themes and Listen."),
]
BY_SOURCE = {page.source: page for page in PAGES}


class MarkdownError(Exception):
    pass


# ---------- Inline ----------

def slug(text: str) -> str:
    """GitHub's heading anchor: lowercase, punctuation dropped, spaces to hyphens."""
    text = re.sub(r"<[^>]+>", "", text).lower()
    text = re.sub(r"[^\w\- ]", "", text)
    return text.replace(" ", "-")


def resolve_link(target: str, source: str) -> str:
    if re.match(r"^[a-z]+:", target) or target.startswith("#"):
        return target
    path, _, anchor = target.partition("#")
    resolved = posixpath.normpath(posixpath.join(posixpath.dirname(source), path))
    if resolved.startswith(".."):
        raise MarkdownError(f"{source}: link {target!r} leaves the repository")
    suffix = f"#{anchor}" if anchor else ""
    if resolved in BY_SOURCE:
        return BY_SOURCE[resolved].url + suffix
    if path.endswith("/") or (ROOT / resolved).is_dir():
        return REPO_TREE + resolved + suffix
    return REPO_BLOB + resolved + suffix


def inline(text: str, source: str) -> str:
    codes: list[str] = []

    def stash(fragment: str) -> str:
        codes.append(fragment)
        return f"\x00{len(codes) - 1}\x00"

    # Code spans first, so nothing inside them is formatted.
    text = re.sub(r"`([^`]+)`", lambda m: stash(f"<code>{html.escape(m.group(1), quote=False)}</code>"), text)
    if UNSUPPORTED_INLINE.search(text):
        raise MarkdownError(f"{source}: unsupported inline Markdown (image, strikethrough, escape or _emphasis_): {text!r}")

    def link(m: re.Match) -> str:
        label, target = m.group(1), m.group(2)
        href = html.escape(resolve_link(target, source))
        return stash(f'<a href="{href}">') + label + stash("</a>")

    text = re.sub(r"\[([^\]]+)\]\(([^()\s]+)\)", link, text)
    if re.search(r"\]\(", text):
        raise MarkdownError(f"{source}: a link this script can't read (a space or parenthesis in its target?): {text!r}")
    text = re.sub(r"<(https?://[^>\s]+)>",
                  lambda m: stash(f'<a href="{html.escape(m.group(1))}">{html.escape(m.group(1))}</a>'), text)
    if re.search(r"<[A-Za-z/!]", text):
        raise MarkdownError(f"{source}: raw HTML isn't supported: {text!r}")
    text = html.escape(text, quote=False)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    text = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", text)
    return re.sub(r"\x00(\d+)\x00", lambda m: codes[int(m.group(1))], text)


# ---------- Blocks ----------

LIST_ITEM = re.compile(r"^( *)([-*]|\d+\.) +(.*)$")
HEADING = re.compile(r"^(#{1,6}) +(.*?)(?: +#+)? *$")
UNSUPPORTED = re.compile(r"^\s*(```|~~~|>|\||<(?!https?://)[A-Za-z!/]|---+\s*$|\*\*\*+\s*$|\+ |\d+\) )")
UNSUPPORTED_INLINE = re.compile(r"!\[|~~|\\[\\`*_{}\[\]()#+\-.!]|(?<![\w`])_[^_\s][^_]*_(?![\w`])")


def render_list(lines: list[str], source: str) -> str:
    """Renders consecutive list lines; nesting comes from indentation."""
    items: list[tuple[int, bool, str, str]] = []  # (indent, ordered, number, text)
    for line in lines:
        m = LIST_ITEM.match(line)
        if m:
            marker = m.group(2)
            items.append((len(m.group(1)), marker[0].isdigit(), marker.rstrip("."), m.group(3)))
        elif items:
            indent, ordered, number, text = items[-1]
            items[-1] = (indent, ordered, number, f"{text} {line.strip()}")
        else:
            raise MarkdownError(f"{source}: list text before the first item: {line!r}")

    out: list[str] = []
    stack: list[tuple[int, str]] = []  # (indent, tag)
    for indent, ordered, number, text in items:
        while stack and indent < stack[-1][0]:
            out.append(f"</li></{stack.pop()[1]}>")
        if not stack or indent > stack[-1][0]:
            tag = "ol" if ordered else "ul"
            start = f' start="{number}"' if ordered and number != "1" else ""
            out.append(f"<{tag}{start}>")
            stack.append((indent, tag))
        else:
            out.append("</li>")
        out.append(f"<li>{inline(text, source)}")
    while stack:
        out.append(f"</li></{stack.pop()[1]}>")
    return "".join(out)


def render(markdown: str, source: str) -> tuple[str, str]:
    """Returns the page title (the first heading) and the body HTML."""
    title = ""
    blocks: list[str] = []
    paragraph: list[str] = []
    listing: list[str] = []
    used_ids: dict[str, int] = {}

    def flush() -> None:
        if paragraph:
            blocks.append(f"<p>{inline(' '.join(l.strip() for l in paragraph), source)}</p>")
            paragraph.clear()
        if listing:
            blocks.append(render_list(listing, source))
            listing.clear()

    for number, line in enumerate(markdown.splitlines(), 1):
        if not line.strip():
            flush()
            continue
        if UNSUPPORTED.match(line):
            raise MarkdownError(f"{source}:{number}: unsupported Markdown: {line!r}")
        heading = HEADING.match(line)
        if heading:
            flush()
            level, text = len(heading.group(1)), heading.group(2)
            if not title:
                title = text
            anchor = slug(text)
            if anchor in used_ids:
                used_ids[anchor] += 1
                anchor = f"{anchor}-{used_ids[anchor]}"
            else:
                used_ids[anchor] = 0
            blocks.append(f'<h{level} id="{anchor}">{inline(text, source)}</h{level}>')
        elif LIST_ITEM.match(line) and not listing:
            flush()  # a list can follow a paragraph without a blank line, as on GitHub
            listing.append(line)
        elif listing:
            listing.append(line)
        else:
            paragraph.append(line)
    flush()
    if not title:
        raise MarkdownError(f"{source}: no heading to use as the page title")
    return title, "\n".join(blocks)


# ---------- Page ----------

TEMPLATE = """<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <!-- Generated from {source} by .github/scripts/website-docs.py. Edit the
       Markdown and rerun the script; don't edit this file. -->
  <title>{title} · Fanficly</title>
  <meta name="description" content="{description}">
  <meta name="robots" content="index, follow">
  <meta name="theme-color" content="#2C2170">
  <link rel="canonical" href="{site}{url}">
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="Fanficly">
  <meta property="og:locale" content="en_US">
  <meta property="og:title" content="{title}">
  <meta property="og:description" content="{description}">
  <meta property="og:url" content="{site}{url}">
  <meta property="og:image" content="{site}/assets/og.jpg">
  <meta property="og:image:width" content="1200">
  <meta property="og:image:height" content="675">
  <meta property="og:image:type" content="image/jpeg">
  <meta property="og:image:alt" content="Fanficly on Windows showing a story as a two-page spread">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="{title}">
  <meta name="twitter:description" content="{description}">
  <meta name="twitter:image" content="{site}/assets/og.jpg">
  <meta name="twitter:image:alt" content="Fanficly on Windows showing a story as a two-page spread">
  <link rel="icon" type="image/png" href="/assets/favicon-64.png">
  <link rel="apple-touch-icon" href="/assets/apple-touch-icon.png">
  <link rel="stylesheet" href="/styles.css">
  <script defer src="https://static.cloudflareinsights.com/beacon.min.js" data-cf-beacon='{{"token": "d7999f36b36e4fd280a8aeff9b68cb84"}}'></script>
</head>
<body class="doc-page">

<header class="nav solid">
  <a class="brand" href="/" aria-label="Fanficly home">
    <img src="/assets/icon.png" alt="" width="34" height="34">
    <span>Fanficly</span>
  </a>
  <nav aria-label="Pages">
{nav}
  </nav>
</header>

<main class="doc">
{body}
<p class="doc-source">This page is published from <a href="{blob}{source}">{source}</a> in Fanficly's public repository, where you can see every change to it.</p>
</main>

<footer class="foot">
  <p class="foot-links">
    <a href="/">Fanficly</a>
    <a href="/privacy">Privacy (Apple)</a>
    <a href="/privacy/windows">Privacy (Windows)</a>
    <a href="/accessibility">Accessibility (Apple)</a>
    <a href="/accessibility/windows">Accessibility (Windows)</a>
    <a href="/support">Support</a>
  </p>
</footer>
</body>
</html>
"""

NAV = [("/privacy", "Privacy"), ("/accessibility", "Accessibility"), ("/support", "Support")]


def build(page: Page) -> str:
    source_path = ROOT / page.source
    title, body = render(source_path.read_text(encoding="utf-8"), page.source)
    section = page.url.split("/")[1]
    def current(href: str) -> str:
        if href == page.url:
            return ' aria-current="page"'
        return ' aria-current="true"' if href == "/" + section else ""

    nav = "\n".join(f'    <a href="{href}"{current(href)}>{label}</a>' for href, label in NAV)
    return TEMPLATE.format(
        source=page.source, title=html.escape(re.sub(r"[*`]", "", title)),
        description=html.escape(page.description), site=SITE, url=page.url,
        nav=nav, body=body, blob=REPO_BLOB,
    )


def main(argv: list[str]) -> int:
    check = "--check" in argv[1:]
    stale = []
    for page in PAGES:
        try:
            content = build(page)
        except MarkdownError as error:
            print(f"error: {error}", file=sys.stderr)
            return 2
        output = ROOT / page.output
        current = output.read_text(encoding="utf-8") if output.exists() else None
        if current == content:
            continue
        if check:
            stale.append(page)
        else:
            output.parent.mkdir(parents=True, exist_ok=True)
            output.write_text(content, encoding="utf-8")
            print(f"wrote {page.output} from {page.source}")
    if stale:
        for page in stale:
            print(f"error: {page.output} is out of date with {page.source}", file=sys.stderr)
        print("Run: python3 .github/scripts/website-docs.py", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
