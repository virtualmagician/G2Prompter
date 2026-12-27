#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/G2MicTests.XXXXXX")"
source Vendor/compile.sh
swiftc -I Vendor/liblc3/include -swift-version 6 -target "$(uname -m)-apple-macos26.0" -module-cache-path "${G2_MODULE_CACHE:-$tmp/cache}" -parse-as-library Sources/{Preferences,Subtitles,Lens,Player,Voice,Glasses,G2Wire,G1Session,G2Session,Follower,G2Audio}.swift Tests/MicLink.swift "$tmp/liblc3.a" -o "$tmp/G2MicCheck"
say -v Samantha --data-format=LEI16@16000 -o "$tmp/recovery.wav" "Now look just a little to one side. The star seems brighter."
"$tmp/G2MicCheck" "$tmp/recovery.wav"
