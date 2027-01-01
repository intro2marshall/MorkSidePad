#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=build/airplay-check
mkdir -p "$out"
jdk=tools/touch-sdk/jdk/Contents/Home/bin
"$jdk/javac" --release 11 -d "$out" src/tablet/{AirCadence,AirPacer,AirContinuity,AirClients}.java src/tests/AirPlay/Checks.java
"$jdk/java" -cp "$out" local.padside.touch.Checks
python3 - <<'PY'
import base64,re,pathlib
read=pathlib.Path
command=read('src/airplay/AirPlayTouch.command')
descriptor=read('src/tablet/res/raw/padside_touch.bin').read_bytes()
assert base64.b64decode(re.search(r'const descriptor="([^"]+)"',command.read_text())[1],validate=True)==descriptor
assert len(descriptor)==247 and command.stat().st_mode&0o100
print("PASS paired digitizer descriptor and executable command")
PY
zsh -n src/airplay/AirPlayTouch.command
swiftc -swift-version 5 src/Native/AirDisplay.swift src/tests/AirPlay/DisplayChecks.swift -o "$out/target"
"$out/target"
swiftc -parse-as-library -swift-version 5 src/Native/AirDisplay.swift src/tests/Wireless/DisplaySample.swift -o "$out/sample"
cp src/tests/AirPlay/Inspect.swift "$out/main.swift"
swiftc -swift-version 5 src/Native/AirDisplay.swift "$out/main.swift" -o "$out/inspect"
echo "PASS independent high-refresh animation fixture and read-only hardware inspector compiled"
if [[ "${1:-}" == --direct || "${1:-}" == --scroll ]]; then
  "$out/inspect" --direct --list
fi
if [[ "${1:-}" == --scroll ]]; then
  zsh src/tests/Latency/build.sh
  swiftc -O -swift-version 5 src/tests/Latency/main.swift src/tests/AirPlay/AirTarget.swift src/Native/AirDisplay.swift -o "$out/marker"
  python3 -u src/tests/Latency/measure.py --airplay --scroll --sustained
fi
if [[ "${1:-}" == --one-tap ]]; then
  zsh src/tests/AirPlay/WakeGateCheck.sh
  zsh src/tests/AirPlay/FrameQueueCheck.sh
  zsh src/tests/AirPlay/StandbyTest/check.sh
  zsh src/tests/AirPlay/HostCheck.sh
  zsh src/tests/AirPlay/LinkCheck.sh
  zsh src/tests/AirPlay/LinkMacCheck.sh
  zsh src/tests/AirPlay/UITest/check.sh
fi
