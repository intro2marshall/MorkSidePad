#!/bin/zsh
# Run the production service, session and sender lifecycle without Android,
# a native library, radio, local network, or a real app data directory.
set -euo pipefail
cd "${0:A:h}/../../../.."
jdk=tools/touch-sdk/jdk/Contents/Home/bin
tests=src/tests/AirPlay/StandbyTest
mkdir -p build/215-session
out=$(mktemp -d build/215-session/test.XXXXXXXX)
trap 'rm -rf -- "$out"' EXIT
for name in AirStandby AirSession AirWakeActivity PadScreenAdmin; do
    sed -e '/^import android\./d' -e 's/android\.util\.Log\./Log./g' "src/tablet/$name.java" > "$out/$name.java"
done
"$jdk/javac" --release 11 -encoding UTF-8 -d "$out" "$out"/{AirStandby,AirSession,AirWakeActivity,PadScreenAdmin}.java \
    src/tablet/{RaopCallbackHandler,AirClients,AirFrameQueue,AirContinuity,AirInvite}.java \
    "$tests"/{Fixtures,SessionChecks,ScreenFixtures,ScreenChecks}.java
"$jdk/java" -cp "$out" local.padside.touch.SessionChecks "$out"
