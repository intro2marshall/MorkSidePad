"""Rebuild only the padside JNI bridge with the NDK, without modifying AirPlayer.
Pass an extracted NDK r29, airplayer v0.3.0 and its pinned UxPlay source archives.
https://codeload.github.com/seancheung/airplayer/tar.gz/refs/tags/v0.3.0
https://codeload.github.com/seancheung/UxPlay/tar.gz/5f5f9357e4bf5d1c972fc2546ee247a231c6bc31
"""
from pathlib import Path
import hashlib, subprocess, sys, tarfile, tempfile
if len(sys.argv) not in (5,6):
    raise SystemExit("Usage: rebuild.py <ndk-r29> <airplayer.tgz> <uxplay.tgz> <new-output.so> [arm64-v8a|armeabi-v7a|x86_64]")
root=Path(__file__).resolve().parent
ndk,app,receiver,out=map(lambda x:Path(x).resolve(),sys.argv[1:5])
abi=sys.argv[5] if len(sys.argv)==6 else 'arm64-v8a'
target={'arm64-v8a':'aarch64-linux-android','armeabi-v7a':'armv7a-linux-androideabi','x86_64':'x86_64-linux-android'}.get(abi)
if not target: raise SystemExit("Unsupported Android ABI")
if out.exists() or out.is_symlink(): raise SystemExit("Choose a new output file")
if '29.0.14206865' not in (ndk/'source.properties').read_text(): raise SystemExit("Requires NDK r29")
compiler,=ndk.glob(f'toolchains/llvm/prebuilt/*/bin/{target}31-clang++')
def headers(archive,digest,prefix,names,into):
    if hashlib.sha256(archive.read_bytes()).hexdigest()!=digest:
        raise SystemExit("Check upstream source archive digest")
    with tarfile.open(archive,"r:gz") as tf:
        for name in names.split():
            member=tf.getmember(prefix+name+'.h')
            if not member.isfile() or member.size>262144: raise SystemExit("Not a header")
            (into/(name+'.h')).write_bytes(tf.extractfile(member).read())
with tempfile.TemporaryDirectory() as tmp:
    folder=Path(tmp)
    headers(app,'cc9302c067542c38e14f82d22c0e276df90a88d5c73f7ac141be9de75ac37c50',
        'airplayer-0.3.0/app/src/main/cpp/','android_raop_callbacks android_dnssd_shim',folder)
    headers(receiver,'9c203c05479bb594d08bcec06f6f2b29dfc0c66540e78d3839b47fa4d539a8d4',
        'UxPlay-5f5f9357e4bf5d1c972fc2546ee247a231c6bc31/lib/',
        'raop dnssd stream raop_ntp airplay_video logger',folder)
    flags=('-std=c++17 -fno-exceptions -fno-rtti -nostdlib++ -Os -Wall -Wextra -Werror '
           '-fvisibility=hidden -fPIC -shared -s '
           '-Wl,-soname,libpadside_air.so,-z,relro,-z,now,-z,noexecstack,-z,defs,-z,max-page-size=16384')
    subprocess.run([compiler,*flags.split(),'-I',folder,'native/Receiver.cpp',f'-Llib/{abi}',
        '-lairplay_native','-lcrypto','-o',out],cwd=root.parent,check=True)
print(hashlib.sha256(out.read_bytes()).hexdigest(),out.name)
