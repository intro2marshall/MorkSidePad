#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/keyboard-check
jdk=tools/touch-sdk/jdk/Contents/Home/bin
mkdir -p "$out"
"$jdk/javac" --release 11 -d "$out" src/tablet/{FingerTap,LanVideoWatch,LanFlow}.java src/tests/Keyboard/Check.java
"$jdk/java" -cp "$out" local.padside.touch.Check
swiftc -swift-version 5 -parse-as-library src/Wireless/{LANRecovery,LANText}.swift src/tests/Keyboard/Checks.swift -o "$out/Checks"
"$out/Checks"
