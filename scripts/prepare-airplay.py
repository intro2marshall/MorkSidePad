#!/usr/bin/env python3
"""Verify pinned native inputs and rebuild all three source adapters with NDK 29."""
import argparse,hashlib,os,pathlib,subprocess,sys,tempfile,urllib.request

root=pathlib.Path(__file__).resolve().parents[1]
air=root/'src/tablet/airplay'
sources={
    'airplayer.apk':('https://github.com/seancheung/airplayer/releases/download/v0.3.0/app-release.apk',
        '4f5c8d86d8bc460c15016e9c03ca92c423f8410a81221582287c3aa2bc9bba61'),
    'airplayer.tgz':('https://codeload.github.com/seancheung/airplayer/tar.gz/refs/tags/v0.3.0',
        'cc9302c067542c38e14f82d22c0e276df90a88d5c73f7ac141be9de75ac37c50'),
    'uxplay.tgz':('https://codeload.github.com/seancheung/UxPlay/tar.gz/5f5f9357e4bf5d1c972fc2546ee247a231c6bc31',
        '9c203c05479bb594d08bcec06f6f2b29dfc0c66540e78d3839b47fa4d539a8d4')
}

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--cache',type=pathlib.Path,default=os.environ.get('MORK_AIRPLAY_INPUTS',root/'build/airplay-inputs'))
parser.add_argument('--ndk',type=pathlib.Path,default=os.environ.get('ANDROID_NDK_HOME'))
parser.add_argument('--offline',action='store_true',help='Use only previously cached inputs')
args=parser.parse_args()
if not args.ndk:parser.error('Set ANDROID_NDK_HOME to an extracted NDK r29')
cache=args.cache.resolve()
cache.mkdir(parents=True,exist_ok=True)
distribution=os.environ.get('MORK_AIRPLAY_DISTRIBUTION')
for name,(url,digest) in sources.items():
    if name=='airplayer.apk' and distribution:continue
    dest=cache/name
    if not dest.exists():
        if args.offline:raise SystemExit(f'Missing offline input {name}')
        with tempfile.TemporaryDirectory(dir=cache) as tmp:
            part=pathlib.Path(tmp)/name
            with urllib.request.urlopen(url,timeout=75) as data, part.open("xb") as f:
                if not data.url.startswith('https://'):raise SystemExit("Insecure redirect")
                count=0
                while True:
                    block=data.read(1024*1024)
                    if not block:break
                    count+=len(block)
                    if count>200*1024*1024:raise SystemExit("Upstream input exceeds size limit")
                    f.write(block)
            if hashlib.sha256(part.read_bytes()).hexdigest()!=digest:raise SystemExit(f'Unexpected download {name}')
            os.link(part,dest)
    if not dest.is_file() or hashlib.sha256(dest.read_bytes()).hexdigest()!=digest:
        raise SystemExit(f'Unexpected cached input {name}')
    print('Verified',name,flush=True)

def run(script,*args):
    subprocess.run([sys.executable,air/script,*args],check=True)

if distribution:run('embed.py','--prepare-distribution')
else:run('embed.py','--prepare',cache/'airplayer.apk')
for abi in ['arm64-v8a','armeabi-v7a','x86_64']:
    with tempfile.TemporaryDirectory() as tmp:
        out=pathlib.Path(tmp)/'libpadside_air.so'
        run('native/rebuild.py',args.ndk,cache/'airplayer.tgz',cache/'uxplay.tgz',out,abi)
        run('embed.py','--bridge',abi,out)
        print('Reproduced JNI bridge',abi)
