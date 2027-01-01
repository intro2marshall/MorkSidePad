#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/compatibility
mkdir -p "$out"
src=src/host/Sources/MacExtend
swiftc -swift-version 5 src/tests/Compatibility/WatchBuiltIn.swift -o "$out/watch-built-in"
"$out/watch-built-in" --self-test
swiftc -swift-version 5 -parse-as-library src/tests/Compatibility/Compatibility.swift \
  "$src"/{Config,DisplaySizing,Protocol,StreamStats}.swift src/Native/AirDisplay.swift \
  src/Desktop/USBTablet.swift -o "$out/compatibility"
"$out/compatibility"
swiftc -swift-version 5 -parse-as-library src/tests/SizingTests.swift "$src"/{Config,DisplaySizing}.swift -o "$out/sizing"
"$out/sizing"
[[ ${MORK_OFFLINE:-0} == 1 ]] && exit 0
swiftc -parse-as-library -O src/tests/Compatibility/Pattern.swift "$src"/{Config,Log,Encoder,AnnexB,Protocol}.swift -o "$out/pattern"
