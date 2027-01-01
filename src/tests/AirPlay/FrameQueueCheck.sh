#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
jdk=tools/touch-sdk/jdk/Contents/Home/bin
mkdir -p build
out=$(mktemp -d build/air-frames.XXXXXX)
trap 'rm -rf "$out"' EXIT
"$jdk/javac" --release 8 -d "$out" src/tablet/{AirFrameQueue,AirInvite}.java src/tests/AirPlay/{FrameQueueChecks,InviteChecks}.java
"$jdk/java" -Xmx96m -cp "$out" local.padside.touch.FrameQueueChecks
"$jdk/java" -cp "$out" local.padside.touch.InviteChecks
