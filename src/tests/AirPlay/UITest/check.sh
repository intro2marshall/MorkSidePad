#!/bin/zsh
# Exercise the actual AirControls callbacks against a deterministic JVM fixture.
# No Android runtime, display, Bluetooth or network activity is needed.
set -euo pipefail
cd "$(dirname "$0")/../../../.."
tests=src/tests/AirPlay/UITest
jdk=tools/touch-sdk/jdk/Contents/Home/bin
mkdir -p build/214-ui
out=$(mktemp -d build/214-ui/check.XXXXXX)
trap 'rm -rf "$out"' EXIT
# Resolve Android names to test doubles and reuse the production host digest.
sed '/^import android\./d' src/tablet/AirControls.java > "$out/AirControls.java"
{
    printf 'package local.padside.touch; import java.security.*; import java.util.*; import java.nio.charset.StandardCharsets; class NativeTouch {\n'
    sed -n '/^    static byte\[\] host(BluetoothDevice device)/,/^    }/p' src/tablet/NativeTouch.java
    printf '}\n'
} > "$out/NativeTouch.java"
"$jdk/javac" --release 8 -encoding UTF-8 -d "$out" \
    "$out"/{AirControls,NativeTouch}.java "$tests"/{Mocks,ChecksUI,AutomaticChecks}.java \
    src/tablet/{AirContinuity,AirClients,AirCadence,AirPacer}.java src/tests/AirPlay/Checks.java
"$jdk/java" -cp "$out" local.padside.touch.ChecksUI
"$jdk/java" -cp "$out" local.padside.touch.AutomaticChecks
"$jdk/java" -cp "$out" local.padside.touch.Checks
