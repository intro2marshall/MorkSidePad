#!/bin/zsh
# Explicit live, silent test. Refuse to send while a user audio path is active.
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=build/audio-check/usb
app=/Applications/MorkSidePad.app
mkdir -p "$out"
sed -e '/^func originText/,$d' -e 's@let appDir = Bundle.main.bundleURL@let appDir = URL(fileURLWithPath:"/Applications/MorkSidePad.app")@' src/DisplayCoordinator.swift >"$out/main.swift"
# Use only receiver verification and reverse-port helpers. The audio probe
# must not launch the receiver or open the wireless pairing path.
sed '/^func pacedUSB/,$d' src/USBRelay.swift >"$out/Relay.swift"
{ sed '/^    func start(/,$d' src/Receiver.swift; echo '}'; } >"$out/Receiver.swift"
cat src/tests/Audio/USBProbe.swift >>"$out/main.swift"
swiftc -swift-version 5 "$out"/main.swift "$out"/{Relay,Receiver}.swift src/Desktop/USBTablet.swift src/host/Sources/MacExtend/DisplaySizing.swift src/Wireless/{LANAudio,LANText}.swift src/Native/{TouchPipe,ReceiverReceipt}.swift src/Audio/{AudioSession,AudioWire,AudioPolicy,PlaybackScan,ProcessTap}.swift src/Flick/{Displays,Layout,Windows}.swift -o "$out/probe"
if [[ "${1:-}" == --compile-only ]]; then exit 0;fi
codesign --verify --strict --deep "$app"
python3 src/tests/Tuning/live.py
adb="$app/Contents/Helpers/adb"
"$adb" -d reverse --list | grep 'padside_usb_' >/dev/null || { echo "SKIP USB display inactive";exit 2; }
[[ "$(defaults read local.padside.xiaomi6pro sound.followPad 2>/dev/null || echo 0)" == 0 ]] || { echo "SKIP sound follow enabled";exit 2; }
if "$adb" -d reverse --list | grep 'padside_audio_' >/dev/null;then echo 'SKIP active audio link';exit 2;fi
cp "$app/Contents/Resources/PadTouch.sha256" "$out/"
"$out/probe" "$@"
