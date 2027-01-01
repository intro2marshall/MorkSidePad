#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../../.."
jdk=tools/touch-sdk/jdk/Contents/Home/bin
mkdir -p build/lock-tablet
out=$(mktemp -d build/lock-tablet/standby.XXXXXXXX)
trap 'rm -rf -- "$out"' EXIT
sed '/^import android\./d' src/tablet/LanStandby.java > "$out/LanStandby.java"
"$jdk/javac" --release 8 -encoding UTF-8 -d "$out" "$out/LanStandby.java" src/tests/Lock/StandbyTest/Checks.java
"$jdk/java" -cp "$out" local.padside.touch.Checks
