#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/flick-tests/tablet
mkdir -p "$out"
# Keep the fixture isolated from production AX, display and trackpad objects.
cat src/Flick/Transfer.swift src/tests/Flick/TabletTests.swift > "$out/Batch.swift"
cat src/Flick/Controller.swift > "$out/Controller.swift"
cat >> "$out/Controller.swift" <<'STUB'

extension FlickController {
    func enterFixture(){started=true;sync(ready:true,changing:false)}
}
STUB
swiftc -parse-as-library -swift-version 5 "$out"/{Controller,Batch}.swift src/Flick/Layout.swift -o "$out/Checks"
"$out/Checks"
