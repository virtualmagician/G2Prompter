#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/G2PrompterTests.XXXXXX")"
swiftc -swift-version 6 -module-cache-path "${G2_MODULE_CACHE:-$tmp/cache}" Sources/{Subtitles,Lens,Follower,G2Wire,G1Session,G2Session,Preferences}.swift Tests/main.swift -o "$tmp/check"
"$tmp/check"
source Vendor/compile.sh
swiftc -I Vendor/liblc3/include -swift-version 6 -module-cache-path "${G2_MODULE_CACHE:-$tmp/cache}" -parse-as-library Sources/{Preferences,Subtitles,Lens,Player,Voice,Glasses,G2Wire,G1Session,G2Session,Follower,G2Audio}.swift Tests/Session.swift "$tmp/liblc3.a" -o "$tmp/G2SessionCheck"
"$tmp/G2SessionCheck"
