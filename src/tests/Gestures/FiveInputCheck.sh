#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
mkdir -p build/checks
out=$(mktemp -d build/checks/five-input.XXXXXX)
trap 'rm -rf "$out"' EXIT
jdk=tools/touch-sdk/jdk/Contents/Home/bin
sed '/^import android\./d' src/tablet/GestureInput.java > "$out/GestureInput.java"
{
    echo 'package local.padside.touch; import java.nio.ByteBuffer; class ContactEncoder {'
    sed -n '/^    static ByteBuffer message(/p; /^    static ByteBuffer contact(/,/^    }/p; /^    static int norm(/p' src/tablet/DisplayActivity.java
    echo '}'
} > "$out/ContactEncoder.java"
"$jdk/javac" --release 8 -encoding UTF-8 -d "$out" src/tablet/TabletStroke.java \
    "$out"/{GestureInput,ContactEncoder}.java src/tests/Gestures/{FiveInputTests,StrokeTests}.java
"$jdk/java" -cp "$out" local.padside.touch.StrokeTests
"$jdk/java" -cp "$out" local.padside.touch.FiveInputTests
