#!/bin/zsh
# Purely local checks. Never start a live trial or bring an app to the front.
set -euo pipefail
cd "${0:A:h}/../../../.."
out="$PWD/build/keyboard-check/mobile"
mkdir -p "$out"
jdk=tools/touch-sdk/jdk/Contents/Home/bin
"$jdk/javac" --release 11 -d "$out" src/tablet/KeyboardRegion.java src/tests/Keyboard/Mobile/RegionTest.java
"$jdk/java" -cp "$out" local.padside.touch.RegionTest
python3 src/Keyboard/Tools/build_lexicon.py "$out/PadPinyin.sqlite"
sources=(src/Wireless/LANText.swift src/Keyboard/PadPinyin.swift src/Keyboard/PadComposition.swift src/Keyboard/PadKeyboardLayout.swift)
sw=(swiftc -O -swift-version 5 -parse-as-library)
"${sw[@]}" "${sources[@]}" src/tests/Keyboard/Mobile/Checks.swift -o "$out/check"
"$out/check" "$out/PadPinyin.sqlite"
if [[ ${MORK_OFFLINE:-0} == 1 ]]; then
  # Type-check AppKit fixtures without creating a window, view or NSApplication.
  sources+=(src/Keyboard/PadKeyboardView.swift)
  "${sw[@]}" -typecheck "${sources[@]}" src/tests/Keyboard/Mobile/Redraw.swift
  cat src/Keyboard/PadKeyboardSurface.swift src/tests/Keyboard/Mobile/Integration.swift > "$out/HiddenIntegration.swift"
  "${sw[@]}" -typecheck "${sources[@]}" "$out/HiddenIntegration.swift"
  print 'PASS mobile redraw and integration fixtures type-checked only'
  exit 0
fi
sources+=(src/Keyboard/PadKeyboardView.swift)
"${sw[@]}" "${sources[@]}" src/tests/Keyboard/Mobile/Redraw.swift -o "$out/redraw"
"$out/redraw" "$out/PadPinyin.sqlite"
cat src/Keyboard/PadKeyboardSurface.swift src/tests/Keyboard/Mobile/Integration.swift > "$out/HiddenIntegration.swift"
"${sw[@]}" "${sources[@]}" "$out/HiddenIntegration.swift" -o "$out/integration"
"$out/integration" "$out/PadPinyin.sqlite"
if [[ ${1:-} == "--preview" || ${1:-} == "--metrics" ]]; then
  "${sw[@]}" "${sources[@]}" src/tests/Keyboard/Mobile/Preview.swift -o "$out/preview"
  "$out/preview" "$out"
  print "Preview: $out/split-candidate.png"
fi
if [[ ${1:-} == "--metrics" ]]; then
  "${sw[@]}" "${sources[@]}" src/tests/Keyboard/Mobile/Benchmark.swift -o "$out/bench"
  for iteration in {1..12}; do "$out/bench" "$out/PadPinyin.sqlite" 4; done > "$out/metrics.jsonl"
  python3 src/tests/Keyboard/Mobile/summarize.py "$out/metrics.jsonl"
fi
