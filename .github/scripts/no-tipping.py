#!/usr/bin/env python3
"""Fail when what readers see asks for tips or donations, or frames anything as support for the developer.

Covers the website, the READMEs and policy docs, the store listings, What's New, the extension's
text, App Review notes and both apps' strings and screens. GitHub Sponsors links are allowed, and "Search Tips" is the
apps' search help.
"""
import re
import subprocess
import sys

PATHS = [
    "website", "README.md", "apple/README.md", "windows/README.md", "extension", "CITATION.cff",
    "PRIVACY.md", "SUPPORT.md", "windows/PRIVACY.md", "apple/ACCESSIBILITY.md", "windows/ACCESSIBILITY.md",
    "apple/fastlane/metadata", "apple/fastlane/metadata-mac", "windows/store/listing",
    "changelog/whats-new.json", "apple/Fanficly/Localizable.xcstrings", "apple/fastlane/subscriptions.json",
    "apple/appstore", "windows/src/Fanficly.App/Strings", "windows/src/Fanficly.App/Views",
]
SKIP = re.compile(r"(^|/)(node_modules|fonts)/|package-lock\.json$|\.(png|jpe?g|webp|ico|svg|woff2?|ttf|zip)$")
BANNED = re.compile(
    r"\btip(s|ping|ped)?\b|tip ?jar|\bdonat\w*|ko-?fi|buy ?me ?a ?coffee|patreon|gratuit"
    r"|support(ing)? (me|the dev\w*|(the )?development|fanficly|an? indie|my work|this app|the app)"
    r"|keeps? (it|fanficly) free|pay what you (want|like)",
    re.IGNORECASE,
)
ALLOWED = re.compile(r"search tips?", re.IGNORECASE)

files = [f for f in subprocess.run(["git", "ls-files", "-z", "--", *PATHS], capture_output=True, text=True, check=True).stdout.split("\0") if f]
found = 0
for path in files:
    if SKIP.search(path):
        continue
    try:
        lines = open(path, encoding="utf-8").read().splitlines()
    except UnicodeDecodeError:
        continue
    for n, line in enumerate(lines, 1):
        for m in BANNED.finditer(ALLOWED.sub("", line)):
            print(f"{path}:{n}: {m.group(0)!r}")
            found += 1
if found:
    sys.exit(f"{found} mention(s) of tipping or supporting the developer. Cloud+ is a paid plan with its own features, never a tip or a donation.")
print(f"Checked {len(files)} files: no tipping or donation wording.")
