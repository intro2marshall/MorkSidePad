#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/checks build/touch/motion-test
zsh src/tests/Gestures/check.sh
cp src/tests/FingerMotionTests.swift build/touch/motion-test/main.swift
swiftc -swift-version 5 build/touch/motion-test/main.swift src/host/Sources/MacExtend/{FingerMotion,TouchOptions}.swift -o build/touch/motion-test/run
build/touch/motion-test/run
cp src/verify-scroll.swift build/checks/main.swift
swiftc -swift-version 5 build/checks/main.swift src/host/Sources/MacExtend/{InputInjector,Config,Log,Protocol,PadMirror,FingerMotion,TouchOptions,TouchTargets,TabletCommands,TouchOverlay}.swift -o build/scrolltest
ln -sfn scrolltest build/checkpanel
for name in screens verify-touch refresh-sweep verify-dpi; do
    swiftc -swift-version 5 src/"$name".swift -o build/"$name"
done
swiftc -swift-version 5 -parse-as-library src/tests/SizingTests.swift src/host/Sources/MacExtend/{DisplaySizing,Config}.swift -o build/checks/SizingTests
build/checks/SizingTests
swiftc -swift-version 5 -parse-as-library src/tests/SizeProbe.swift src/SizeComparison.swift src/host/Sources/MacExtend/DisplaySizing.swift -o build/checks/SizeProbe
swiftc -swift-version 5 src/tests/CheckLive.swift -o build/checks/CheckLive
swiftc -swift-version 5 src/tests/Native/InspectTablet.swift -o build/checks/InspectTablet
src/tests/Flick/run.sh
