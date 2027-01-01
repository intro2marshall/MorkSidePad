#!/bin/zsh
# Build the disposable AppKit test target. Running it is a separate step.
set -euo pipefail
cd "${0:A:h}/../../../.."
out=build/keyboard-check/live
mkdir -p "$out"
{ cat src/tests/Keyboard/Fixture.swift; echo; cat src/tests/Keyboard/Mobile/LiveProbe.swift; } >"$out/Fixture.swift"
swiftc -swift-version 5 -parse-as-library -D MOBILE_KEYBOARD_TRIAL "$out/Fixture.swift" -o "$out/probe"
