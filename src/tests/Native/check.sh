#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../../.."
out=build/native-check
sdk=tools/touch-sdk/bin
jdk=tools/touch-sdk/jdk/Contents/Home/bin
mkdir -p "$out"
if [[ "$#" == 1 && "$1" == "--direct" ]];then
  # An independent process reads the real screen and IORegistry together.
  # No test window, new Bluetooth attachment or touch events.
  codesign --verify --deep --strict /Applications/MorkSidePad.app
  cmp src/tablet/res/raw/padside_touch.bin /Applications/MorkSidePad.app/Contents/Resources/PadTouch.hid
  swiftc -swift-version 5 src/tests/Native/InspectTablet.swift -o "$out/inspect"
  "$out/inspect" --direct
  exit 0
fi
python3 src/Native/descriptor.py --verify
python3 src/tests/Native/verify_descriptor.py
"$jdk/javac" --release 11 -d "$out" src/tablet/ContactFrame.java src/tests/Native/ContactTests.java
"$jdk/java" -cp "$out" local.padside.touch.ContactTests
swiftc -swift-version 5 src/tests/Native/Checks.swift src/Native/{TouchProof,TouchPipe,TouchAttachment,ProofWire}.swift -o "$out/Checks"
"$out/Checks"
swiftc -swift-version 5 -parse-as-library src/tests/Native/RecallTests.swift src/Native/{RememberedPad,PadTarget,ReceiverReceipt}.swift -o "$out/Recall"
"$out/Recall"
cp src/tests/FingerMotionTests.swift "$out/main.swift"
swiftc -swift-version 5 "$out/main.swift" src/host/Sources/MacExtend/{FingerMotion,TouchOptions}.swift -o "$out/FingerMotion"
"$out/FingerMotion"
if [[ "$#" == 1 && "$1" == "--hardware" ]];then
  # Briefly display this app's own test panel on the verified tablet. Only
  # run when the screen is available for this. No finger events are created.
  swiftc -swift-version 5 src/tests/Native/PanelCheck.swift src/Native/{TouchProof,ProofPanel}.swift -o "$out/PanelCheck"
  "$out/PanelCheck"
  "$jdk/javac" --release 11 -cp "$sdk/android.jar" -d "$out" src/tests/Native/UsbCheck.java
  "$jdk/java" -cp "$sdk/d8.jar" com.android.tools.r8.D8 --min-api 31 --lib "$sdk/android.jar" --output "$out/usbcheck.jar" "$out/local/padside/touch/UsbCheck.class"
  swiftc -swift-version 5 src/tests/Native/USBCheck.swift src/Native/TouchPipe.swift -o "$out/USBCheck"
  "$out/USBCheck" | tee "$out/usb-result.txt"
  grep -q '^PASS Mac TouchPipe' "$out/usb-result.txt"
fi
