#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=build/tuning-check
jdk=tools/touch-sdk/jdk/Contents/Home/bin
mkdir -p "$out"
swiftc -swift-version 5 src/tests/Tuning/FrameWindowTests.swift src/host/Sources/MacExtend/FrameWindow.swift -o "$out/FrameWindow"
"$out/FrameWindow"
"$jdk/javac" --release 11 -d "$out" src/tablet/{ContactFrame,MenuAim,ReportPump,TouchTuning,RenderClock,ScrollGate}.java src/tests/Tuning/TuningTests.java
"$jdk/java" -cp "$out" local.padside.touch.TuningTests
swiftc -swift-version 5 src/tests/Tuning/Checks.swift src/Native/{ReceiverReceipt,TouchLayout,PadTarget}.swift -o "$out/Checks"
"$out/Checks"
if [[ "${1:-}" == --encoder ]]; then
  swiftc -swift-version 5 src/tests/Tuning/EncoderCadence.swift src/host/Sources/MacExtend/{Config,Encoder,Log}.swift -o "$out/EncoderCadence"
  "$out/EncoderCadence"
fi
