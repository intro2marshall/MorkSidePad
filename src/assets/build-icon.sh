#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"/../..
if [[ -z ${DEVELOPER_DIR:-} && -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
out="$PWD/build/icon"
mkdir -p "$out/PadSide.icon/Assets" "$out/catalog"
cp src/assets/PadSide-White.png "$out/PadSide.icon/Assets/"
cp src/assets/icon.json "$out/PadSide.icon/"
xcrun actool "$out/PadSide.icon" --compile "$out/catalog" --platform macosx --target-device mac --minimum-deployment-target 14.0 --app-icon PadSide --output-partial-info-plist "$out/partial.plist" --warnings --errors --notices
cp "$out"/catalog/{Assets.car,PadSide.icns} src/assets/
mkdir -p desktop/src-tauri/icons
sips -s format png -z 128 128 "$out/catalog/PadSide.icns" --out desktop/src-tauri/icons/128x128.png >/dev/null
