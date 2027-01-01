#!/bin/zsh
# Wrap the Tauri executable and Swift native components in one identity.
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=14.0
umask 077
cd "$(dirname "$0")/.."
if [[ $# != 2 || ("$1" != --preview && "$1" != --development && "$1" != --release) ]]; then
  print -u2 'usage: scripts/assemble.zsh --preview|--development|--release matching.apk'
  exit 2
fi
mode="${1#--}"
apk="$2"
[[ -f "$apk" && "$apk" == *.apk ]] || { print -u2 "Missing matching receiver";exit 1; }
[[ "$mode" != release || "$apk" != *-dev.apk ]] || { print -u2 "A development receiver is not a release";exit 1; }
helpers="${MORK_PLATFORM_TOOLS:-${MORK_TOOLS:-$PWD/tools}/platform-tools}"
target="${CARGO_TARGET_DIR:-$PWD/build/rust}"
native="${MORK_NATIVE_DIR:-$PWD/build/native}"
stage="$PWD/build/$mode"
mkdir -p "$stage"
work=$(mktemp -d "$stage/stage.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
dest="$work/MorkSidePad.app"
mkdir -p "$dest"/Contents/{MacOS,Helpers,Resources,Frameworks,Library/LaunchAgents}
res="$dest/Contents/Resources"
plutil -lint src/Info.plist
cp src/Info.plist "$dest"/Contents/
python3 scripts/check-apk.py "$apk" "$mode"
cp "$native/libMorkNative.dylib" "$dest/Contents/Frameworks/"
cp "$target/release/morksidepad" "$dest/Contents/MacOS/MorkSidePad"
cp src/Native/gesture-lease.sh "$res/"
cp src/assets/{PadSide.icns,Assets.car} "$res/"
cp src/tablet/res/raw/padside_touch.bin "$res/PadTouch.hid"
python3 src/Native/descriptor.py --verify
shasum -a 256 "$apk" | cut -d' ' -f1 > "$res/PadTouch.sha256"
# A release may accept previously verified, signed receivers in addition to
# the matching APK. Never import a digest from a connected device.
if [[ -n "${MORK_COMPAT_DIGESTS:-}" ]];then
  grep -Eqv '^[a-f0-9]{64}$' "$MORK_COMPAT_DIGESTS" && exit 2
  cp "$MORK_COMPAT_DIGESTS" "$res/CompatibleReceivers.sha256"
fi
cp build/padstream-arm64 "$res/PadStream-arm64"
if [[ -n "${ANDROID_NDK_HOME:-}" ]];then
  cp build/padstream-arm "$res/PadStream-arm"
  cp build/padstream-amd64 "$res/PadStream-amd64"
fi
cp src/transport/LICENSE.Go src/LICENSE.MacExtend "$res/"
cp LICENSES/MIT.txt "$res/LICENSE.MorkSidePad.txt"
cp docs/dependencies/NOTICE.desktop.txt "$res/NOTICE.desktop.txt"
python3 src/Keyboard/Tools/build_lexicon.py "$res/PadPinyin.sqlite"
cp src/Keyboard/Lexicon/NOTICE "$res/NOTICE.Pinyin.txt"
cp "$helpers/NOTICE.txt" "$res/NOTICE.adb.txt"
cp "$helpers/adb" "$dest/Contents/Helpers/adb"
codesign --verify --strict "$dest/Contents/Helpers/adb"
cp src/host/.build/release/macextend "$dest/Contents/Helpers/padhost"
# Remove object-file paths from the copy before the helper is signed.
if [[ "$mode" == release ]]; then /usr/bin/strip -S "$dest/Contents/Helpers/padhost"; fi
cp src/AirWake/local.padside.xiaomi6pro.airwake.plist "$dest/Contents/Library/LaunchAgents/"
plutil -lint "$dest"/Contents/Library/LaunchAgents/*.plist
swiftc -target "$(uname -m)-apple-macosx14.0" -O -swift-version 5 src/AirWake/{main,WakeGate}.swift src/Native/{PadTarget,AirDisplay}.swift -o "$dest/Contents/Helpers/PadAirWake"
swiftc -target "$(uname -m)-apple-macosx14.0" -O -swift-version 5 src/proof/main.swift src/Native/{ProofPanel,ProofWire,TouchProof,PadTarget,AirDisplay}.swift -o "$dest/Contents/Helpers/PadProof"
identity="-"
identifier=local.padside.xiaomi6pro
if [[ "$mode" == release ]]; then
  : "${MORK_MAC_IDENTITY:?Use the public fingerprint of your existing code signing identity}"
  [[ "$MORK_MAC_IDENTITY" =~ ^[0-9A-Fa-f]{40}$ ]] || exit 2
  identity="$MORK_MAC_IDENTITY"
  print -r -- "$identity" > "$res/Signing.pin"
else
  identifier="local.morksidepad.$mode"
  plutil -replace CFBundleIdentifier -string "$identifier" "$dest/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "MorkSidePad ($mode)" "$dest/Contents/Info.plist"
fi
function seal_component() {
  local id="$1" file="$2"
  typeset -a args
  args=(--force --timestamp=none --identifier "$id" --sign "$identity")
  if [[ "$identity" != "-" ]]; then
    local requirement="identifier \"$id\" and certificate root = H\"$identity\""
    args+=(--requirements "=designated => $requirement")
  fi
  codesign "${args[@]}" "$file"
  codesign --verify --strict "$file"
  if [[ "$identity" != "-" ]];then codesign --verify --strict -R="$requirement" "$file";fi
}
seal_component "$identifier.native" "$dest/Contents/Frameworks/libMorkNative.dylib"
seal_component "$identifier.airwake" "$dest/Contents/Helpers/PadAirWake"
seal_component "$identifier.proof" "$dest/Contents/Helpers/PadProof"
seal_component "$identifier.host" "$dest/Contents/Helpers/padhost"
if [[ "$mode" == release ]]; then
  zsh scripts/pair-helper.zsh "$dest/Contents/Helpers/MorkSidePad Wi-Fi"
fi
seal_component "$identifier" "$dest"
codesign --verify --deep --strict --verbose=2 "$dest"
[[ "$("$dest/Contents/MacOS/MorkSidePad" --build-mode)" == "$mode" ]] || {print -u2 "App and bridge modes differ";exit 2;}
"$dest/Contents/MacOS/MorkSidePad" --check-keyboard
if [[ "$mode" == release ]]; then
  "$dest/Contents/MacOS/MorkSidePad" --check-wireless-helper
fi
# A stage is never silently installed or launched.
if [[ -d "$stage/MorkSidePad.app" ]];then
  mv "$stage/MorkSidePad.app" "$stage/previous-$(date +%s)-$$.appdata"
fi
mv "$dest" "$stage/MorkSidePad.app"
print "Built build/$mode/MorkSidePad.app"
