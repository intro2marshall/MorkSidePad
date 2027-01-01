#!/bin/zsh
# Compile both apps from the same checkout, without starting either app.
set -euo pipefail
cd "${0:A:h}/.."
mode="${1:---development}"
[[ $# -le 1 && ("$mode" == --development || "$mode" == --release || "$mode" == --preview) ]] || {
  print -u2 'usage: scripts/build.zsh [--development|--preview|--release]';exit 2
}
export MORK_TOOLS="${MORK_TOOLS:-$PWD/tools}"
export MORK_NATIVE_DIR="$PWD/build/native-${mode#--}"
export CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/build/rust}"
export MACOSX_DEPLOYMENT_TARGET=14.0
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}"
export ANDROID_NDK_HOME="${ANDROID_NDK_HOME:-$ANDROID_SDK_ROOT/ndk/29.0.14206865}"
[[ -f "$ANDROID_NDK_HOME/source.properties" ]] || {print -u2 'NDK r29 is required';exit 2;}
if [[ ! -x "$MORK_TOOLS/platform-tools/adb" ]];then
  export MORK_PLATFORM_TOOLS="${MORK_PLATFORM_TOOLS:-$ANDROID_SDK_ROOT/platform-tools}"
fi
[[ -x "${MORK_PLATFORM_TOOLS:-$MORK_TOOLS/platform-tools}/adb" ]] || {print -u2 'Android platform tools are required';exit 2;}
for tool in cargo npm node swift swiftc go codesign python3;do
  command -v "$tool" >/dev/null || { print -u2 "Missing tool: $tool";exit 1; }
done
if [[ "$mode" == --release ]];then
  : "${MORK_MAC_IDENTITY:?Set MORK_MAC_IDENTITY to the public code-signing fingerprint}"
  if [[ -z "${MORK_RECEIVER_APK:-}" ]];then
    : "${MORK_ANDROID_KEYSTORE:?Point MORK_ANDROID_KEYSTORE at an external identity}"
    : "${MORK_ANDROID_ALIAS:?Supply the Android signing alias}"
  fi
else
  unset MORK_MAC_IDENTITY MORK_RECEIVER_APK MORK_PREVIOUS_APK MORK_COMPAT_DIGESTS
fi
mkdir -p build
version=$(plutil -extract CFBundleShortVersionString raw -o - src/Info.plist)
typeset -a inputs native_flags
inputs=()
[[ "${MORK_OFFLINE:-0}" == 1 ]] && inputs+=(--offline)
python3 scripts/prepare-airplay.py "${inputs[@]}"
zsh src/assets/build-icon.sh >/dev/null
if [[ "$mode" == --release ]];then
  if [[ -z "${MORK_RECEIVER_APK:-}" ]];then zsh src/tablet/build.sh --release;fi
  apk="${MORK_RECEIVER_APK:-$PWD/build/android/MorkSidePad-$version.apk}"
  native_flags=()
else
  zsh src/tablet/build.sh --development
  apk="$PWD/build/android/MorkSidePad-$version-dev.apk"
  native_flags=("$mode")
fi
python3 scripts/check-apk.py "$apk" "${mode#--}"
zsh src/transport/build.sh
# Keep build-machine paths out of the binaries distributed from Releases.
(cd src/host; swift build -c release -j "${MORK_JOBS:-4}" \
  -Xswiftc -file-prefix-map -Xswiftc "$PWD=/MorkSidePad/src/host")
zsh scripts/native.zsh "${native_flags[@]}"
(cd desktop; npm ci --no-audit --no-fund; npm run build; npm test)
(
  # Cargo's encoded form preserves spaces in checkout, registry and home paths.
  if [[ -z "${CARGO_ENCODED_RUSTFLAGS:-}" && -z "${RUSTFLAGS:-}" ]]; then
    export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=/build"$'\x1f'"--remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=/cargo"$'\x1f'"--remap-path-prefix=$PWD=/MorkSidePad"
  fi
  cd desktop/src-tauri
  cargo build -j "${MORK_JOBS:-4}" --release --locked
)
zsh scripts/assemble.zsh "$mode" "$apk"
print "Receiver: $apk"
print "Mac: $PWD/build/${mode#--}/MorkSidePad.app"
