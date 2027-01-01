#!/usr/bin/env python3
"""Match a receiver to this source tree without exposing signing data."""
from pathlib import Path
import os, plistlib, re, subprocess, sys, zipfile
from hashlib import sha256

root = Path(__file__).resolve().parents[1]
app = plistlib.loads((root/"src/Info.plist").read_bytes())
local = Path(os.environ.get('MORK_TOOLS',root/'tools'))/'touch-sdk'
if (local/'bin/android.jar').is_file():
    tools = local/'bin'
    signer = [local/'jdk/Contents/Home/bin/java','-jar',tools/'apksigner.jar']
else:
    sdk = Path(os.environ.get("ANDROID_SDK_ROOT") or os.environ.get("ANDROID_HOME") or Path.home()/"Library/Android/sdk")
    tools = sdk/'build-tools'/os.environ.get('MORK_BUILD_TOOLS','35.0.1')
    signer = [tools/'apksigner']

def certificate(filename):
    output = subprocess.check_output([*signer, 'verify','--print-certs',filename],text=True)
    matches = re.findall(r'^Signer #\d+ certificate SHA-256 digest: ([a-f0-9]{64})$', output, re.M)
    if len(matches)!=1:
        raise SystemExit("A single verified signing identity is required")
    return matches[0], "CN=MorkSidePad Isolated Development" in output

def verify(apk,mode):
    if mode not in ('development','preview','release'):raise SystemExit("Unknown build mode")
    cert,dev=certificate(apk)
    if dev != (mode!='release'):raise SystemExit("Android signing mode does not match this Mac build")
    subprocess.run([tools/'zipalign','-c','-P','16','4',apk],check=True)
    info = subprocess.check_output([tools/'aapt2','dump','badging',apk],text=True)
    version = app['CFBundleShortVersionString']
    build = app['CFBundleVersion']
    manifest=subprocess.check_output([tools/'aapt2','dump','xmltree',apk,'--file','AndroidManifest.xml'],text=True)
    if (f"package: name='local.padside.touch' versionCode='{build}' versionName='{version}'" not in info
        or "application-label:'MorkSidePad'" not in info
        or not re.search(r'android:minSdkVersion\([^)]+\)=31\b',manifest)
        or 'android:debuggable(0x0101000f)=true' in manifest):
        raise SystemExit("Receiver package, label, version, debug status or minimum OS differs")
    with zipfile.ZipFile(apk) as z:
        if len(set(z.namelist()))!=len(z.namelist()):raise SystemExit("Duplicate archive entries")
        for abi in ['arm64-v8a','armeabi-v7a','x86_64']:
            for name in ['libpadside_air.so','libairplay_native.so','libcrypto.so','libc++_shared.so']:
                key=f'lib/{abi}/{name}'
                if z.read(key)!=(root/'src/tablet/airplay'/key).read_bytes():
                    raise SystemExit("AirPlay native module differs from expected input")
        for asset in ("COPYING","NOTICES.txt","THIRD_PARTY.txt"):
            if z.read('assets/airplay/'+asset)!=(root/'src/tablet/airplay'/asset).read_bytes():
                raise SystemExit("AirPlay notice mismatch")
    if mode=='release' and os.environ.get("MORK_PREVIOUS_APK"):
        other=Path(os.environ["MORK_PREVIOUS_APK"])
        if certificate(other)[0]!=cert:raise SystemExit("Release cannot update the previous APK in place")
    print("PASS Android signature class, version, 16 KB alignment and three native ABIs")

if __name__=='__main__':
    if len(sys.argv)!=3:raise SystemExit("Usage: check-apk.py FILE.apk MODE")
    verify(Path(sys.argv[1]),sys.argv[2])
