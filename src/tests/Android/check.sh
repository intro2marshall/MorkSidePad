#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
out=$(mktemp -d "${TMPDIR:-/tmp}/mork-tablet.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
if [ -n "${JAVA_HOME:-}" ]; then
  PATH="$JAVA_HOME/bin:$PATH"
elif [ -x tools/touch-sdk/jdk/Contents/Home/bin/javac ]; then
  PATH="$PWD/tools/touch-sdk/jdk/Contents/Home/bin:$PATH"
fi
javac --release 11 -encoding UTF-8 -d "$out" \
  src/tablet/PanelProfile.java src/tablet/Outbound.java src/tablet/ProjectionLease.java src/tablet/ContactFrame.java \
  src/tablet/FrameTelemetry.java src/tablet/TouchTuning.java src/tablet/RenderClock.java \
  src/tablet/MenuAim.java src/tablet/ReportPump.java src/tablet/ScrollGate.java \
  src/tests/Android/TabletChecks.java src/tests/Native/ContactTests.java src/tests/Tuning/TuningTests.java
for suite in TabletChecks ContactTests TuningTests; do
  java -cp "$out" "local.padside.touch.$suite"
done
