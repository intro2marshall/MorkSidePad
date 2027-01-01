#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=build/touch-latency
tools=${MORK_TOOLS:-"$PWD/tools"}
if [[ -f "$tools/touch-sdk/bin/d8.jar" ]]; then
    jdk="$tools/touch-sdk/jdk/Contents/Home/bin"
    d8="$tools/touch-sdk/bin/d8.jar"
    platform="$tools/touch-sdk/bin/android.jar"
else
    sdk=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-"$HOME/Library/Android/sdk"}}
    jdk="${JAVA_HOME:?JAVA_HOME must point to JDK 17 or later}/bin"
    d8="$sdk/build-tools/${MORK_BUILD_TOOLS:-35.0.1}/lib/d8.jar"
    platform="$sdk/platforms/android-${MORK_ANDROID_API:-35}/android.jar"
fi
mkdir -p "$out"
"$jdk/javac" --release 11 -d "$out" src/tests/Latency/PadClock.java
"$jdk/java" -cp "$d8" com.android.tools.r8.D8 --min-api 31 --lib "$platform" --output "$out/clock.jar" "$out/local/padside/touch/PadClock.class"
swiftc -O -swift-version 5 src/tests/Latency/main.swift src/Native/PadTarget.swift -o "$out/marker"
swiftc -O -swift-version 5 src/tests/Native/InspectTablet.swift -o "$out/InspectTablet"
