"""Measure the signed receiver's real Android Surface layer. USB remains
available for counters, even when the encrypted stream runs through Wi-Fi.
No screen readback, input outside the opt-in tap, or setting modifications.
"""
from pathlib import Path
import argparse,subprocess as sp,os,time,statistics as stats,re,select
os.chdir(Path(__file__).resolve().parents[3])
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('link',choices=['usb','wifi','airplay'])
parser.add_argument('--tap',action='store_true')
parser.add_argument('--sustained',action='store_true',help='One-minute AirPlay test without a running MorkSidePad Mac client')
args=parser.parse_args()
if args.tap and args.link!='wifi':parser.error('--tap requires the paired Wi-Fi link')
airplay=args.link=='airplay'
if args.sustained and not airplay:parser.error('--sustained requires AirPlay')
if not __debug__:raise RuntimeError('safety checks required')
def run(*cmd):
    return sp.check_output(cmd,text=True,timeout=10,stderr=sp.DEVNULL).strip()
adb_path=Path(os.environ.get('MORK_TOOLS','tools'))/'platform-tools/adb'
if not adb_path.is_file():
    sdk_root=os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or Path.home()/'Library/Android/sdk'
    adb_path=Path(sdk_root)/'platform-tools/adb'
def adb(*cmd):return run(str(adb_path),"-d",*cmd)
def verify():
    assert adb("shell","getprop ro.product.device")=='liuqin'
    if airplay:
        assert adb('shell','dumpsys window|grep mCurrentFocus= |head -1|grep -Fc local.padside.touch/local.padside.touch.AirActivity')=='1'
        assert 'padside_' not in adb('reverse','--list')
        assert sp.run(['pgrep','-x','padhost'],capture_output=True).returncode==1
        if args.sustained:
            assert sp.run(['pgrep','-x','MorkSidePad|PadSide|PadProof|padhost|padhost-144'],capture_output=True).returncode==1
            print('PASS Mac MorkSidePad client and helpers not running')
        print('PASS built-in AirPlay, Android receiver active, no padside USB tunnels or padhost')
        return time.monotonic(),None
    assert adb("shell","dumpsys window |grep mCurrentFocus= |head -1|grep -Fc local.padside.touch/local.padside.touch.DisplayActivity")=='1'
    pid=run('pgrep','-x','MorkSidePad')
    assert pid.isnumeric()
    assert run('ps','-p',pid,'-o','comm=')=='/Applications/MorkSidePad.app/Contents/MacOS/MorkSidePad'
    reverse=adb('reverse','--list')
    # Network.framework uses the userspace TCP stack. It may omit a
    # physical connection from lsof while nettop still counts it on Wi-Fi.
    ip=re.search(r'inet ([0-9.]+)/',adb('shell','ip -4 addr show wlan0'))[1]
    net=run('nettop','-L','1','-p',pid,'-n','-x','-J','interface,bytes_in,bytes_out')
    flows=[i.split(',') for i in net.splitlines() if ip+':' in i and re.search(r'en[0-9]+,',i)]
    physical=len(flows)
    stats=run('netstat','-anv','-p','tcp')
    connected=sum(ip+'.' in i and 'ESTABLISHED' in i and 'MorkSidePad' in i for i in stats.splitlines())
    lan=min(physical,connected)
    if args.link=='wifi':
        assert lan==1 and 'padside_usb_' not in reverse and 'padside_trial_' not in reverse and 'padside_audio_' not in reverse
    else:
        assert 'padside_usb_' in reverse and lan==0
    print('PASS',args.link,'LAN streams',lan,'video tunnels',reverse.count('padside_usb_'),'direct touch',reverse.count('padside_trial_'),flush=True)
    return time.monotonic(),(int(flows[0][3]) if lan==1 and physical==1 and flows[0][3].isdigit() else None)
def surface():
    rows=adb('shell','dumpsys SurfaceFlinger --list |grep "SurfaceView.*local.padside.touch.*BLAST"')
    activity='AirActivity' if airplay else 'DisplayActivity'
    choices=re.findall(r'SurfaceView\[local\.padside\.touch/local\.padside\.touch\.'+activity+r'\]\(BLAST\)#\d+',rows)
    assert len(choices)==1
    return choices[0]
def samples():
    ll=adb('shell','dumpsys SurfaceFlinger --latency "'+layer+'"').splitlines()
    points=[]
    for line in ll[1:]:
        if len(line.split())!=3:continue
        a,b,c=map(int,line.split())
        if b>0 and b<2**60:points.append(b)
    return points
def tap():
    assert args.link=='wifi' and proc.poll() is None
    proc.stdin.write('check\n');proc.stdin.flush()
    assert select.select([proc.stdout],[],[],0.6)[0]
    assert proc.stdout.readline().strip()=='SAFE'
    assert proc.poll() is None and time.monotonic()-start<5
    code='if dumpsys window|grep "mCurrentFocus="|head -1|grep -q "local.padside.touch/local.padside.touch.DisplayActivity"; then input touchscreen tap 1440 900;fi'
    adb('shell',code)
layer=surface()
out=Path('build/lan');out.mkdir(parents=True,exist_ok=True)
bin=out/'display-sample'
src=Path('src/tests/Wireless/DisplaySample.swift')
air_target=Path('src/Native/AirDisplay.swift')
if not bin.exists() or max(src.stat().st_mtime,air_target.stat().st_mtime)>bin.stat().st_mtime:
    sp.run(['swiftc','-parse-as-library','-swift-version','5',src,air_target,'-o',bin],check=True)
previous=max(samples() or [0])
begin,tx0=verify()
proc=sp.Popen([bin]+(['--airplay'] if airplay else ['--tap'] if args.tap else [])+(['--sustained'] if args.sustained else []),stdin=sp.PIPE,stdout=sp.PIPE,text=True)
try:
    assert proc.stdout.readline().strip()=='READY'
    start=time.monotonic()
    points=set()
    tapped=False
    while proc.poll() is None:
        current=samples()
        points.update(x for x in current if x>previous)
        if args.tap and not tapped and time.monotonic()-start>3:
            tap();tapped=True
        time.sleep(0.28)
    result=proc.stdout.read()
    assert proc.returncode==0 and 'DONE' in result
    if airplay:
        n,_,elapsed=next(x.split()[1:] for x in result.splitlines() if x.startswith('DONE '))
        print('Mac display link callbacks per second',round(int(n)/float(elapsed),2),'requested',144)
    if args.tap:
        assert 'TEST TAP 1' in result and tapped
        print('PASS test-only Android center tap reached guarded AppKit test target')
    end,tx1=verify()
    if tx1 is not None and tx0 is not None and tx1>tx0:
        print('Mac LAN outbound Mbit/s incl. start and stop',round((tx1-tx0)*8/1e6/(end-begin),2))
    t=sorted(points)
    assert len(t)>90
    # Discard startup and teardown. SurfaceFlinger column 2 is actualPresentTime.
    t=[x for x in t if t[0]+800_000_000<x<t[-1]-450_000_000]
    assert len(t)>40 and (t[-1]-t[0])>4e9
    if args.sustained:
        assert t[-1]-t[0]>55e9
        windows=[sum(t[0]+j*5e9<=x<t[0]+(j+1)*5e9 for x in t)/5 for j in range(11)]
        print('AirPlay five-second windows, actual fps',windows)
    gaps=sorted((b-a)/1e6 for a,b in zip(t,t[1:]))
    print('Android actual presents',len(t),'elapsed s',round((t[-1]-t[0])/1e9,3),'fps',round((len(t)-1)*1e9/(t[-1]-t[0]),2))
    print('Presentation interval ms median',round(stats.median(gaps),2),'p95',round(gaps[int(len(gaps)*.95)],2),'max',round(gaps[-1],2))
    if airplay:
        print('AirPlay intervals',len(gaps),'within 16.67 +/- 1ms',sum(abs(t-1000/60)<1 for t in gaps),
            'over 22ms',sum(t>22 for t in gaps),'stddev ms',round(stats.pstdev(gaps),3))
finally:
    if proc.poll() is None:proc.terminate()
    proc.wait(timeout=3)
