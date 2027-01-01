#!/bin/zsh
# Prepare temporary focus fixtures only. Does not start audio or show windows.
set -euo pipefail
cd "$(dirname "$0")/../../.."
dir=build/lan/290
mkdir -p "$dir"
swiftc -O -swift-version 5 -parse-as-library src/tests/Audio/FocusProbe.swift src/Flick/{Displays,Layout}.swift -o "$dir/focus-probe"
swiftc -O -swift-version 5 -parse-as-library src/tests/Audio/SpeakerCheck.swift src/Audio/{ProcessTap,PlaybackScan}.swift src/Flick/{Displays,Layout,Windows}.swift -o "$dir/speaker-check"
"$dir/speaker-check"
