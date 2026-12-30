#!/bin/sh
# The packages every store takes, in dist/:
#   fanficly-extension-<version>.zip   the Chrome Web Store, Edge and Opera take it as it is
#   safari/ and fanficly-for-safari-<version>.zip
#                                      the same files for Safari. Apple's packager wants the
#                                      manifest's name to be the App Store app's name, so only
#                                      that changes. The release workflow packages safari/ with
#                                      the command-line packager; the zip is for App Store
#                                      Connect's web packager.
# Only what the extension runs goes in.
set -eu
cd "$(dirname "$0")/.."
version=$(node -p "require('./manifest.json').version")
files="manifest.json icons fonts src/ao3.js src/background.js src/callback.js src/config.js src/popup.html src/popup.css src/popup.js"
mkdir -p dist
out="dist/fanficly-extension-$version.zip"
rm -f "$out"
# shellcheck disable=SC2086
zip -q -r -X "$out" $files

rm -rf dist/safari
mkdir -p dist/safari/src
# shellcheck disable=SC2086
for f in $files; do cp -R "$f" "dist/safari/$f"; done
node -e '
const fs = require("fs"), p = "dist/safari/manifest.json", m = JSON.parse(fs.readFileSync(p, "utf8"));
m.name = "Fanficly for Safari";
fs.writeFileSync(p, JSON.stringify(m, null, 2) + "\n");'
safari="dist/fanficly-for-safari-$version.zip"
rm -f "$safari"
(cd dist/safari && zip -q -r -X "../$(basename "$safari")" .)
echo "$out"
echo "$safari"
