#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/214-host
mkdir -p "$out"
cp src/tablet/res/raw/padside_touch.bin "$out/PadTouch.hid"
swiftc -swift-version 5 src/tests/AirPlay/HostChecks.swift src/Native/AirPlayTouch.swift -o "$out/host-check"
"$out/host-check"
