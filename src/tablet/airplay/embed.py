"""Build-only. Package verified Android libraries without an extra app or service."""
import hashlib,json,sys,zipfile,subprocess,os
from pathlib import Path
root=Path(__file__).resolve().parent
artifacts={
    "arm64-v8a": {
        "libairplay_native.so": "94e914841306dfb243482960f316ee41cbf8361e2eb66b73194d6ee0ddb2789f",
        "libc++_shared.so": "92ee8da641b969254cc8723f64aa115d36c8ffa87115e38bc9cb89e3eefee839",
        "libcrypto.so": "6b42a7df8a1044f5e2cd411a8c826517872454b46ab2bde3099e9eb87a8ee393",
        "libpadside_air.so": "d3d228b0fbea3c5185ed36374f39c2b2624c8236c8abb974aec80370707e5454"
    },
    "armeabi-v7a": {
        "libairplay_native.so": "8a3dceafddff4722642e1d8294220075343c433c834db3f5907c0977746bf266",
        "libc++_shared.so": "37d4ffc8c166bd8e670971985bc888e89279c771fcbf90ec70a592ad9645c9d7",
        "libcrypto.so": "bad8d76ca7946b1170372c3df32b8cf1d8786743745aceb3760f641936dc407b",
        "libpadside_air.so": "d91adb698c5e6e3b4107410b93c86ba5394ad689b30a7cdc8957df63adb91a04"
    },
    "x86_64": {
        "libairplay_native.so": "79f304efbf8d270e2ac4b6413145634ee2b81010332e7be50fde546088369d09",
        "libc++_shared.so": "128bb6e63a08bbd21fba7128223fb6e1016afd76dab9cbc09d9aaf4b0400f4e2",
        "libcrypto.so": "4ea4b617ad733964fc803c4c22f1dc2a5ad5c8eefd4c4a9d59fe7e54025c3726",
        "libpadside_air.so": "ec6516e6abe1ae1ace3880586cfc2ce2c04f815038eedd058cefdb8d21b31e86"
    }
}
distribution=os.environ.get('MORK_AIRPLAY_DISTRIBUTION')
if distribution:
    locked=json.loads((root/'distribution.json').read_text())
    if locked.keys()!=artifacts.keys() or any(locked[a].keys()!=libs.keys() for a,libs in artifacts.items()):
        raise SystemExit('Release manifest has unexpected native libraries')
    artifacts.update(locked)

def verify(b,h):
    if hashlib.sha256(b).hexdigest()!=h:raise SystemExit('AirPlay dependency digest mismatch')
    return b
def add(z,path,blob,stored=False):
    if path in z.namelist():raise SystemExit('Duplicate package entry')
    entry=zipfile.ZipInfo(path,(2026,1,1,0,0,0))
    entry.external_attr=0o100644<<16
    z.writestr(entry,blob,zipfile.ZIP_STORED if stored else zipfile.ZIP_DEFLATED)
# Optional offline input from the signed upstream open-source release:
# https://github.com/seancheung/airplayer/releases/download/v0.3.0/app-release.apk
if len(sys.argv)==2 and sys.argv[1]=='--prepare-distribution' and distribution:
    for abi,libs in artifacts.items():
        folder=root/'lib'/abi
        folder.mkdir(exist_ok=True,parents=True)
        for name,digest in libs.items():
            if name=='libpadside_air.so':continue
            data=verify((Path(distribution)/abi/name).read_bytes(),digest)
            dest=folder/name
            if dest.exists():verify(dest.read_bytes(),digest)
            else:dest.write_bytes(data)
elif len(sys.argv)==3 and sys.argv[1]=='--prepare' and not distribution:
    apk=Path(sys.argv[2])
    verify(apk.read_bytes(),'4f5c8d86d8bc460c15016e9c03ca92c423f8410a81221582287c3aa2bc9bba61')
    sdk=Path(os.environ.get("MORK_TOOLS",root.parents[2]/'tools'))/'touch-sdk'
    if (sdk/'bin/apksigner.jar').is_file():
        check=[sdk/'jdk/Contents/Home/bin/java','-jar',sdk/'bin/apksigner.jar']
    else:
        standard=Path(os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or Path.home()/'Library/Android/sdk')
        check=[standard/'build-tools'/os.environ.get("MORK_BUILD_TOOLS","35.0.1")/'apksigner']
    subprocess.run([*check,'verify',apk],check=True)
    with zipfile.ZipFile(apk) as data:
        for abi,libs in artifacts.items():
            prefix=f'lib/{abi}/'
            (root/prefix).mkdir(exist_ok=True,parents=True)
            for name,digest in libs.items():
                if name=='libpadside_air.so':continue
                blob=verify(data.read(prefix+name),digest)
                dest=root/prefix/name
                if dest.exists():verify(dest.read_bytes(),digest)
                else:dest.write_bytes(blob)
elif len(sys.argv)==4 and sys.argv[1]=='--bridge':
    abi,source=sys.argv[2],Path(sys.argv[3])
    target=root/'lib'/abi/'libpadside_air.so'
    digest=artifacts[abi]['libpadside_air.so']
    data=verify(source.read_bytes(),digest)
    if target.exists():verify(target.read_bytes(),digest)
    else:target.write_bytes(data)
elif len(sys.argv)==2:
    apk=Path(sys.argv[1])
    if apk.name!='unsigned.apk' or not apk.is_file():raise SystemExit('Bad output')
    with zipfile.ZipFile(apk,'a') as data:
        for abi,libs in artifacts.items():
            prefix=f"lib/{abi}/"
            for name,digest in libs.items():
                add(data,prefix+name,verify((root/prefix/name).read_bytes(),digest),True)
        for name in ['COPYING','NOTICES.txt','THIRD_PARTY.txt']:
            add(data,'assets/airplay/'+name,(root/name).read_bytes())
else:raise SystemExit('Expected unsigned.apk, or --prepare verified-airplayer-release.apk')
