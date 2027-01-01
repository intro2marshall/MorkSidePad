#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=build/audio-check
mkdir -p "$out"
jdk=tools/touch-sdk/jdk/Contents/Home/bin
swiftc -parse-as-library -swift-version 5 src/Flick/{Layout,Windows}.swift src/Native/TouchPipe.swift src/Audio/{AudioPolicy,AudioWire}.swift src/tests/Audio/RouteTests.swift -o "$out/routes"
"$out/routes"
swiftc -parse-as-library -swift-version 5 src/Audio/ProcessTap.swift src/tests/Audio/ProcessTapTests.swift -o "$out/converter"
"$out/converter"
swiftc -parse-as-library -swift-version 5 src/Wireless/{LANText,LANAudio}.swift src/tests/Audio/LANAudioTests.swift -o "$out/wifi"
"$out/wifi"
swiftc -parse-as-library -swift-version 5 src/Native/TouchPipe.swift src/Audio/{AudioWire,AudioSession}.swift src/Wireless/{LANText,LANAudio}.swift src/tests/Audio/SessionTests.swift -o "$out/session"
"$out/session"
"$jdk/javac" --release 11 -d "$out" src/tablet/{AudioFrames,LanAudio}.java src/tests/Audio/AndroidAudioTests.java
"$jdk/java" -cp "$out" local.padside.touch.AndroidAudioTests
