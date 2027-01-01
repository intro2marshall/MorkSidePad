"""Check the exact installed release pair. No signing material or permission changes."""
import argparse
import hashlib
import os
from pathlib import Path
import plistlib
import re
import subprocess as sp
import sys

if not __debug__:
    sys.exit("Run without Python optimization to keep safety assertions enabled")
root = Path(__file__).resolve().parents[3]
os.chdir(root)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--direct", action="store_true", help="also verify active USB Bluetooth touch association")
parser.add_argument("--apk", type=Path, help="matching release APK, defaults to build/android/")
args = parser.parse_args()
app = Path("/Applications/MorkSidePad.app")
contents = app / "Contents"
resources = contents / "Resources"
adb = Path(os.environ.get("MORK_TOOLS", root / "tools")) / "platform-tools/adb"
if not adb.is_file():
    sdk = os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME") or Path.home() / "Library/Android/sdk"
    adb = Path(sdk) / "platform-tools/adb"

def run(*argv):
    result = sp.run(argv, text=True, stdout=sp.PIPE, stderr=sp.DEVNULL, timeout=15)
    if result.returncode:
        raise SystemExit(f"{Path(argv[0]).name} preflight failed")
    return result.stdout.strip()

def device(cmd):
    return run(adb, "-d", "shell", cmd)

def count(name):
    return len(run("pgrep", "-x", name).splitlines())

run("codesign", "--verify", "--strict", "--deep", app)
info = plistlib.loads((contents / "Info.plist").read_bytes())
source = plistlib.loads(Path("src/Info.plist").read_bytes())
for field in ("CFBundleIdentifier", "CFBundleVersion", "CFBundleShortVersionString"):
    assert info[field] == source[field], field
assert info["CFBundleIdentifier"] == "local.padside.xiaomi6pro" and info["LSMultipleInstancesProhibited"]
# The pin is a public certificate fingerprint sealed in the app. It does not
# replace independent provenance checks before installing an unfamiliar build.
pin = (resources / "Signing.pin").read_text().strip()
assert re.fullmatch(r"[0-9A-Fa-f]{40}", pin)
for item, suffix in [("", ""), ("Contents/Helpers/PadProof", ".proof"),
                     ("Contents/Helpers/padhost", ".host"), ("Contents/Helpers/PadAirWake", ".airwake"),
                     ("Contents/Frameworks/libMorkNative.dylib", ".native")]:
    rule = f'identifier "{info["CFBundleIdentifier"]}{suffix}" and certificate root = H"{pin}"'
    run("codesign", "--verify", "--strict", "-R=" + rule, app / item)
helper_rule = f'identifier "{info["CFBundleIdentifier"]}.wifi" and certificate leaf = H"{pin}"'
run("codesign", "--verify", "--strict", "-R=" + helper_rule, contents / "Helpers/MorkSidePad Wi-Fi")
assert "PASS Wi-Fi component" in run(contents / "MacOS/MorkSidePad", "--check-wireless-helper")
assert (resources / "PadTouch.hid").read_bytes() == Path("src/tablet/res/raw/padside_touch.bin").read_bytes()
assert count("MorkSidePad") == 1 and count("padhost") == 1
print("PASS Mac", info["CFBundleShortVersionString"], "one controller and host, signed helpers and native bridge")
version = info["CFBundleShortVersionString"]
apk = args.apk or Path("build/android") / f"MorkSidePad-{version}.apk"
expected = (resources / "PadTouch.sha256").read_text().strip()
assert re.fullmatch(r"[a-f0-9]{64}", expected) and hashlib.sha256(apk.read_bytes()).hexdigest() == expected
run(sys.executable, "scripts/check-apk.py", apk, "release")
digest = device("p=$(pm path local.padside.touch | sed -n 's/^package://p'); test -f \"$p\" && sha256sum \"$p\"")
assert digest.split(maxsplit=1)[0] == expected, "installed receiver differs from bundled release"
assert "local.padside.touch/local.padside.touch.DisplayActivity" in device("dumpsys window | grep 'mCurrentFocus=' | head -1")
print("PASS Android exact signed release APK, matching HID, foreground display")
if args.direct:
    assert "granted=true" in device("dumpsys package local.padside.touch | grep BLUETOOTH_CONNECT:")
    assert count("PadProof") == 1
    assert sum("padside_trial_" in line for line in run(adb, "-d", "reverse", "--list").splitlines()) == 1
    assert "PASS exactly one new Bluetooth" in run("build/checks/InspectTablet", "--direct")
    print("PASS one Bluetooth service associated with the multitouch secondary desktop. Finger gestures require separate live verification.")
