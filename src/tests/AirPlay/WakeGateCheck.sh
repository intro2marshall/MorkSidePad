#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/214-wake
mkdir -p "$out"
# Compile the real agent but never run it or register a service here.
swiftc -swift-version 5 src/AirWake/{main,WakeGate}.swift src/Native/{PadTarget,AirDisplay}.swift -o "$out/PadAirWake"
plutil -lint src/AirWake/local.padside.xiaomi6pro.airwake.plist
swiftc -swift-version 5 src/AirWake/WakeGate.swift src/tests/AirPlay/WakeGateChecks.swift -o "$out/gate"
"$out/gate"
swiftc -swift-version 5 src/Native/AirWakeSettings.swift src/tests/AirPlay/WakeSettingsChecks.swift -o "$out/settings"
"$out/settings"
