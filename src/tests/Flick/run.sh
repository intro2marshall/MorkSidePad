#!/bin/zsh
# No device or Accessibility access needed unless explicitly passed --live or --focus.
set -euo pipefail
case "${#}:${1:-}" in
    0:|1:--live|1:--focus) ;;
    *) print -u2 'Usage: src/tests/Flick/run.sh [--live|--focus]'; exit 2 ;;
esac

cd "${0:A:h}/../../.."
out="$PWD/build/flick-tests"
mkdir -p "$out/modules"
compiler=(swiftc -swift-version 5 -parse-as-library -module-cache-path "$out/modules")
"${compiler[@]}" src/Flick/SwipeDetector.swift src/tests/Flick/SwipeTests.swift -o "$out/SwipeTests"
"$out/SwipeTests"
"${compiler[@]}" src/Flick/{Layout,Windows,Transfer}.swift src/tests/Flick/LayoutTests.swift -o "$out/LayoutTests"
"$out/LayoutTests"
zsh src/tests/Flick/tablet.sh

roundtrip=(src/Flick/{Layout,Displays,Windows,Transfer,SwipeDetector}.swift src/tests/Flick/RoundTrip.swift)
if [[ "${1:-}" == --live || "${1:-}" == --focus ]]; then
    "${compiler[@]}" src/tests/Flick/Fixture.swift -o "$out/Fixture"
    "${compiler[@]}" "${roundtrip[@]}" -o "$out/RoundTrip"
    "$out/RoundTrip" "$1"
else
    "${compiler[@]}" -typecheck "${roundtrip[@]}"
fi
