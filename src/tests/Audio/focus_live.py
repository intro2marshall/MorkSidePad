"""Explicit, brief test on a verified Mac + Xiaomi pair. No automatic retries,
no interacting with other windows and no volume or system setting changes."""
from pathlib import Path
from contextlib import contextmanager,ExitStack
import argparse,os,select,subprocess as sp,time,plistlib
os.chdir(Path(__file__).resolve().parents[3])
code=Path("build/lan/290")
adb="tools/platform-tools/adb"
def run(*args):
    return sp.check_output(args,text=True,stderr=sp.DEVNULL,timeout=4).strip()
def tablet(cmd):return run(adb,'-d','shell',cmd)
def panel():return run("build/lan/panel/status")
def tracks():
    pid=tablet('pidof local.padside.touch')
    assert pid.isnumeric()
    return int(tablet('dumpsys audio |grep -E "u/pid:[[:space:]]*[0-9]+/'+pid+'([[:space:]]|$)" |grep -i "state:started" | wc -l'))
def tunnels():
    # Only expose counts, never forward names.
    data=run("zsh","-c",adb+""" -d reverse --list | awk '{if($0~/padside_audio_/)a++;if($0~/padside_trial_/)t++;if($0~/padside_editor_/)e++}END{print a+0,t+0,e+0}'""")
    return tuple(map(int,data.split()))
def available():
    return tablet("dumpsys window|grep 'mCurrentFocus=' |head -1|grep -cF 'local.padside.touch/local.padside.touch.DisplayActivity'")=='1'
@contextmanager
def probe(arg,expected):
    p=sp.Popen([code/"focus-probe",arg],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    def command(action=None):
        if action: print(action,file=p.stdin,flush=True)
        assert select.select([p.stdout],[],[],2.8)[0]
        s=p.stdout.readline().strip()
        assert s and s!='LOST','test stopped after focus change'
        return s
    try:
        current=command()
        if arg in ('--windows','--motion') and current=='pad':current=command("mac")
        assert current==expected,(arg,current,expected)
        yield command
    finally:
        p.stdin.close()
        try:p.wait(timeout=2)
        except sp.TimeoutExpired:p.terminate();p.wait(timeout=2)

def trial(link,loops,extended=False,motion=False):
    assert __debug__
    version=plistlib.loads(Path('src/Info.plist').read_bytes())['CFBundleShortVersionString']
    assert version.startswith("3.") and run('plutil','-extract','CFBundleShortVersionString','raw','/Applications/MorkSidePad.app/Contents/Info.plist')==version
    assert tablet('getprop ro.product.device')=='liuqin' and available()
    assert tablet("dumpsys package local.padside.touch|grep -Fc versionName="+version)=='1'
    assert '声音跟随屏幕焦点' in panel() and '已连接' in panel()
    assert run("defaults","read","local.padside.xiaomi6pro","sound.followPad")=="1"
    assert "speakers ready: true single built-in stream: true existing output: false" in run(code/"speaker-check")
    assert tracks()==0 and tunnels()[0]==0
    usb=link=='usb'
    assert (tunnels()[1]==1) if usb else (tunnels()[1:]==(0,0))
    print('PASS',version,link,'speakers idle, receiver ready, signal in a separate background process')
    if motion:print('Continuous animated video test on Pad')
    with probe('--motion' if motion else '--windows','mac') as windows,ExitStack() as sources:
        signal=sources.enter_context(probe("--signal","PLAY"))
        def check(screen,hold=0):
            start=time.monotonic()
            assert windows(screen)==screen
            expected=('平板播放 · '+('USB' if usb else 'Wi-Fi')) if screen=='pad' else '当前焦点在 Mac · Mac 播放'
            seen=None
            observed=None
            last=''
            while time.monotonic()-start<7+hold:
                assert windows('status')==screen
                ui=panel()
                status=ui.partition('声音跟随屏幕焦点\n')[2].partition('\n声音从哪里播放')[0]
                if last!=status:
                    print(screen,round(1000*(time.monotonic()-start)),'ms',status[:100].replace('\n',' '))
                    last=status
                if expected in status:
                    if observed is None:observed=time.monotonic()
                    n=tracks()
                    paths=tunnels()
                    flags=signal("status")
                    assert 'engine=true builtin=true' in flags
                    correct=n==int(screen=='pad') and paths[0]==int(usb and screen=='pad')
                    if seen is not None and not correct:
                        print("TRACE mismatch",round(1000*(time.monotonic()-start)),"tracks",n,"USB",paths,"before",status[:28],flags)
                        print('TRACE speaker check',run(code/'speaker-check').splitlines()[0])
                        for sample in range(4):
                            print("TRACE subsequent",windows('status'),panel().partition('声音跟随屏幕焦点\n')[2].partition('\n声音从哪里播放')[0][:80].replace('\n',' '),tracks(),tunnels())
                            time.sleep(.15)
                        raise AssertionError("audio path changed during steady focus")
                    if correct:
                        if seen is None:
                            seen=time.monotonic()
                            print('PASS focus',screen,'status ms',round(1000*(observed-start)),'first verification ms',round(1000*(seen-start)),'active tracks',n,'USB audio routes',paths[0],flags)
                        if time.monotonic()-seen>=hold:
                            assert windows('status')==screen and available()
                            if hold:print('PASS stable for',round(time.monotonic()-seen,2),'s',flags)
                            return
                if seen is not None and expected not in status:
                    print("TRACE lost status",windows('status'),tracks(),tunnels(),signal('status'),run(code/'speaker-check').splitlines()[0])
                    raise AssertionError("lost stable route")
                time.sleep(.16 if seen else .055)
            print("FAIL",screen,"tracks",tracks(),"paths",tunnels(),signal("status"))
            raise RuntimeError('route not verified')
        check('mac',.3)
        for i in range(loops):
            check("pad",4 if i==0 else 1.3)
            check("mac",.6)
        if extended:
            assert windows("pad")=="pad"
            time.sleep(.24)
            check("mac",.85)
            print("PASS rapid reversal left no playing Pad track")
            check("pad",.55)
            other=sources.enter_context(probe("--signal","PLAY"))
            assert "engine=true builtin=true" in other("status")
            check("pad",1.5)
            assert "engine=true builtin=true" in other("status")
            print("PASS second source joined an already active route, one tablet track")
            check("mac",.6)
            assert "engine=true builtin=true" in other("status")
            check("pad",.6)
            sources.close()
            start=time.monotonic()
            while time.monotonic()-start<6:
                assert windows('status')=='pad' and available()
                if tracks()==0 and tunnels()[0]==0 and '当前焦点在平板 · 等待播放' in panel():break
                time.sleep(.15)
            else:raise RuntimeError("stopped sources but route still active")
            print("PASS both sources ended while Pad retained focus, idle after ms",round((time.monotonic()-start)*1000))
            assert windows("mac")=="mac"
    time.sleep(.4)
    assert tracks()==0 and tunnels()[0]==0
    print("PASS",loops,"complete",link,"round trips, synthetic source stopped, no active tablet output")
if __name__=='__main__':
    args=argparse.ArgumentParser()
    args.add_argument('--confirmed',action='store_true',required=True)
    args.add_argument('link',choices=['usb','wifi'])
    args.add_argument('--loops',type=int,default=2,choices=[1,2,3])
    args.add_argument('--extended',action='store_true')
    args.add_argument('--motion',action='store_true')
    a=args.parse_args()
    trial(a.link,a.loops,a.extended,a.motion)
