#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
host=src/host/Sources/MacExtend
out="$PWD/build/lan/mock-mirror"
mkdir -p "$out"
# Replace the whole CG display API with a deterministic fake. There is
# deliberately no live version of this test.
sed -E 's/kCGNullDirectDisplay/mockNull/g;s/CG(Begin|Cancel|Configure|Complete|Main|Display)/MockCG\1/g' "$host/PadMirror.swift" > "$out/Pair.swift"
sed -E 's/kCGNullDirectDisplay/mockNull/g;s/CG(Begin|Cancel|Configure|Complete|Main|Display)/MockCG\1/g' src/tests/Wireless/MirrorTests.swift > "$out/main.swift"
swiftc -swift-version 5 "$host"/{Config,Protocol}.swift "$out/Pair.swift" "$out/main.swift" -o "$out/test"
nm -u "$out/test" > "$out/imports"
if grep -E '_(CG(Begin|Complete|Cancel|Configure|Display|MainDisplay))' "$out/imports"; then exit 2; fi
"$out/test"
