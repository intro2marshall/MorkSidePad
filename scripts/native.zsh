#!/bin/zsh
set -euo pipefail
export MACOSX_DEPLOYMENT_TARGET=14.0
cd "$(dirname "$0")/.."
out="${MORK_NATIVE_DIR:-$PWD/build/native}"
mkdir -p "$out"
typeset -a flags link pairing
pairing=(src/PairService/{Wire,Trust,Client}.swift)
link=(-emit-library -Xlinker -install_name -Xlinker "@rpath/libMorkNative.dylib" -o "$out/libMorkNative.dylib")
case "${1:-}" in
  --preview) flags=(-Onone -D WORKBENCH) ;;
  --development) flags=(-O -D DEVELOPMENT); pairing+=(src/PairService/Vault.swift) ;;
  --check) flags=(-typecheck); link=() ;;
  "") flags=(-O) ;;
  *) print -u2 'usage: scripts/native.zsh [--preview|--development|--check]';exit 2;;
esac
swiftc -target "$(uname -m)-apple-macosx14.0" -swift-version 5 -parse-as-library -module-name MorkNative \
    src/DisplayCoordinator.swift src/Desktop/*.swift src/Flick/*.swift src/Audio/*.swift \
    "${pairing[@]}" src/Wireless/*.swift src/Keyboard/*.swift src/Native/*.swift \
    src/{Instance,DisplayTone,StatusGlyph,PanelState,QuickPanel,USBRelay,Receiver,UIScale,SizeComparison,PracticeWindow}.swift \
    src/host/Sources/MacExtend/{TouchOptions,StreamStats,DisplaySizing}.swift \
    "${flags[@]}" "${link[@]}"
