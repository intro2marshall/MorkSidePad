#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
/bin/sh src/tests/Gestures/PickerLease.sh
out=build/checks/gestures
mkdir -p "$out"
jdk=tools/touch-sdk/jdk/Contents/Home/bin
"$jdk/javac" --release 11 -d "$out" src/tablet/TabletStroke.java src/tests/Gestures/StrokeTests.java
"$jdk/java" -cp "$out" local.padside.touch.StrokeTests
swiftc -swift-version 5 -parse-as-library src/host/Sources/MacExtend/{Config,Protocol,TouchOptions}.swift src/tests/Gestures/SettingsTests.swift -o "$out/settings"
"$out/settings"
