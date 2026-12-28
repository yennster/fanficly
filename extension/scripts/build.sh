#!/bin/sh
# One zip for every store: the Chrome Web Store and Edge Add-ons take it as it
# is, and App Store Connect's Safari Web Extension Packager turns it into the
# Safari app for Mac, iPhone and iPad. Only what the extension runs goes in.
set -eu
cd "$(dirname "$0")/.."
version=$(node -p "require('./manifest.json').version")
mkdir -p dist
out="dist/fanficly-extension-$version.zip"
rm -f "$out"
zip -q -r -X "$out" manifest.json icons fonts \
  src/ao3.js src/background.js src/callback.js src/config.js src/popup.html src/popup.css src/popup.js
echo "$out"
