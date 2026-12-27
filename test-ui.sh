#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/G2ViewTest.XXXXXX")"
source Vendor/compile.sh
swiftc -I Vendor/liblc3/include -swift-version 6 -module-cache-path "${G2_MODULE_CACHE:-$tmp/cache}" -parse-as-library Sources/{DevicePanel,Follower,G2Audio,G1Session,G2Session,G2Wire,Glasses,Interface,Lens,Player,Preferences,Screens,Subtitles,Voice}.swift Tests/ScriptSwitch.swift "$tmp/liblc3.a" -o "$tmp/ScriptSwitch"
"$tmp/ScriptSwitch" "$tmp"
