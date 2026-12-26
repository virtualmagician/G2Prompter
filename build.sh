#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-dist/G2 Prompter.app}"
mkdir -p "$(dirname "$dest")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/G2Prompter.XXXXXX")"
app="$tmp/G2 Prompter.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp "Resources/Night Sky.srt" LICENSE "$app/Contents/Resources/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"
cp Vendor/liblc3/LICENSE "$app/Contents/Resources/liblc3-LICENSE.txt"
source Vendor/compile.sh
swiftc -I Vendor/liblc3/include -swift-version 6 -module-cache-path "${G2_MODULE_CACHE:-$tmp/cache}" -target "$(uname -m)-apple-macos15.0" -O -whole-module-optimization Sources/*.swift "$tmp/liblc3.a" -o "$app/Contents/MacOS/G2Prompter"
codesign --force --sign - --identifier com.marcotempest.G2Prompter "$app"
codesign --verify --strict "$app"
ditto "$app" "$dest"
codesign --verify --strict "$dest"
printf 'Built %s\n' "$dest"
