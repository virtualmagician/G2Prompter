#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/G2SpeechTest.XXXXXX")"
swiftc -swift-version 6 -target "$(uname -m)-apple-macos26.0" -parse-as-library -module-cache-path "${G2_MODULE_CACHE:-$tmp/cache}" Sources/{Subtitles,Lens,Follower}.swift Tests/Recognize.swift -o "$tmp/read"
say -v Samantha -o "$tmp/line.aiff" "Look up tonight. Give your eyes a little time. At first, a handful of stars appear. Then the sky fills with light. Stay a little longer."
"$tmp/read" "$tmp/line.aiff"
