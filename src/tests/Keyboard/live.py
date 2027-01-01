"""Run only with the verified MorkSidePad viewer in front and the Pad available.
All input targets are disposable. No clipboard, screenshots, system
setting changes, Return key or reads of user documents. Requires python -u.
"""
import argparse,os,re,select,subprocess as sp,time
from contextlib import contextmanager
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
os.chdir(ROOT)
OUT=Path("build/keyboard-check/live").resolve()
ADB="tools/platform-tools/adb"
FOCUS="dumpsys window|grep 'mCurrentFocus='|head -1|grep -qF 'local.padside.touch/local.padside.touch.DisplayActivity'"
def run(*args):
    return sp.check_output(args,timeout=12,stderr=sp.DEVNULL,text=True).strip()
def adb(*args):return run(ADB,"-d",*args)
def device():
    assert __debug__ and adb("shell","getprop ro.product.device")=="liuqin"
    assert adb("shell",FOCUS+" && echo ok")=="ok"
    app=Path("/Applications/MorkSidePad.app/Contents")
    version=run("plutil","-extract","CFBundleShortVersionString","raw",app/"Info.plist")
    assert version==run("plutil","-extract","CFBundleShortVersionString","raw","src/Info.plist")
    assert run("plutil","-extract","CFBundleIdentifier","raw",app/"Info.plist")=="local.padside.xiaomi6pro"
    run("codesign","--verify","--deep","--strict",app.parent)
    package=adb("shell","pm path local.padside.touch")
    assert re.fullmatch(r'package:/data/app/[A-Za-z0-9_=./~+-]+/base\.apk',package)
    assert adb("shell","sha256sum",package[8:]).split()[0]==(app/"Resources/PadTouch.sha256").read_text().strip()
    assert adb("shell",f"dumpsys package local.padside.touch | grep -Fc 'versionName={version}'")=="1"
    assert adb("shell","wm size").startswith("Physical size: 1800x2880")
def ime():
    state=adb("shell", "dumpsys input_method|grep -oE 'mInputShown=(true|false)|packageName=local.padside.touch'|sort -u")
    if "mInputShown=true" in state:
        assert "packageName=local.padside.touch" in state
        return True
    assert "mInputShown=false" in state
    return False
def wait_ime(want,limit=2.8):
    start=time.monotonic()
    while time.monotonic()-start<limit:
        if ime()==want:return round(1000*(time.monotonic()-start))
        time.sleep(.075)
    raise RuntimeError("Expected IME "+str(want))
@contextmanager
def panel():
    if not __debug__:raise RuntimeError("Run tests with assertions")
    device()
    assert not ime()
    p=sp.Popen([OUT/'probe'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    def line():
        assert select.select([p.stdout],[],[],2)[0]
        return p.stdout.readline().strip()
    def call(cmd):
        assert p.poll() is None
        print(cmd,file=p.stdin,flush=True)
        s=line()
        if s in ["INACTIVE","UNSAFE","NO_SCREEN","NO_MOUSE",""]:raise RuntimeError("Test panel unavailable: "+s)
        return s
    try:
        assert line().startswith('READY ')
        assert call('field').startswith('SAFE ')
        device()
        time.sleep(.33)
        yield call
    finally:
        p.stdin.close()
        try:p.wait(timeout=3)
        except sp.TimeoutExpired:p.terminate();p.wait(timeout=3)
def pos(call,field):
    status,x,y=call(field).split()
    assert status=="SAFE" and 250<int(x)<2600 and 150<int(y)<1570
    return int(x),int(y)
def inject(call,op):
    assert call("status").startswith("STATUS")
    assert re.fullmatch(r'(?:(?:touchscreen|mouse) (?:tap|swipe)(?: [0-9]+){2,5}|keyevent 4)',op)
    result=adb("shell","if "+FOCUS+"; then input "+op+" && echo OK; fi")
    if result!="OK":raise RuntimeError("Tablet input unavailable")
def touch(call,field='field',source='touchscreen'):
    x,y=pos(call,field)
    inject(call,f"{source} tap {x} {y}")
def opened(call,field="field"):
    touch(call,field)
    try:duration=wait_ime(True)
    except Exception:
        print("No keyboard after finger event.",call("status"))
        raise
    time.sleep(.28)
    state=call("status")
    assert "focus="+("A" if field=="field" else "B") in state and ime(),state
    print("PASS finger focused",field,"and Android IME appeared, confirmation within",duration,"ms of input return")
def closed(call,note):
    time.sleep(.67)
    state=call("status")
    assert not ime(),note
    print("PASS keyboard hidden",note)
    return state
def controls(call):
    assert ime() and call("status").startswith("STATUS")
    # Read only geometry of the four widgets owned by DisplayActivity.
    cmd=(r"dumpsys activity local.padside.touch/.DisplayActivity | "
         r"grep -E 'android.widget.(LinearLayout|EditText|Button)\{' | "
         r"grep -oE 'android.widget.(LinearLayout|EditText|Button)| [0-9]+,[0-9]+-[0-9]+,[0-9]+'|tail -8")
    rows=adb("shell",cmd).splitlines()
    assert rows[::2]==["android.widget."+c for c in ("LinearLayout","EditText","Button","Button")],rows[::2]
    boxes=[list(map(int,re.findall(r'\d+',row))) for row in rows[1::2]]
    parent,edit,cancel,insert=boxes
    left,top,right,bottom=parent
    assert 0<=left<right<=2880 and 0<top<bottom<=1800
    assert edit[2]==cancel[0] and cancel[2]==insert[0] and insert[2]<=right-left
    return parent,edit,cancel,insert
def button(call,name):
    assert name in ("插入","取消")
    (left,top,right,bottom),edit,cancel,insert=controls(call)
    x,y,w,h=cancel if name=="取消" else insert
    assert 0<=x<w<=right-left and 0<=y<h<=bottom-top and ime()
    inject(call,f"touchscreen tap {left+(x+w)//2} {top+(y+h)//2}")
def pinyin(call):
    # Opt in only after verifying this Xiaomi split-layout keyboard by sight.
    # Abort on any other geometry or loss of our foreground app and field.
    parent=controls(call)[0]
    assert parent[0]==465 and 650<=parent[1]<=680 and parent[2:]==[2415,830], "Expected the verified 2880x1800 split keyboard"
    for x,y in [(2188,1466),(2287,1143),(1986,1314),(285,1314),(2489,1143)]:
        assert ime() and "focus=A" in call("status")
        inject(call,f"touchscreen tap {x} {y}")
    time.sleep(.26)
    assert controls(call)[0]==parent and "focus=A" in call("status")
    inject(call,"touchscreen tap 184 965")
    time.sleep(.25)
    assert "empty=true" in call("status") and ime()
    print("PASS Android IME received five split-keyboard taps and candidate selection, Mac field still empty")
def test(kind):
    with panel() as call:
        if kind=="controls":
            assert call("macClick")=="OK"
            assert "focus=A" in closed(call,"Mac pointer click on editable field")
            touch(call,source='mouse')
            closed(call,"Android mouse tap")
            x,y=pos(call,"field")
            inject(call,f"touchscreen swipe {x} {y} {x+174} {y} 180")
            closed(call,"finger drag on editable field")
            touch(call,"secure")
            assert "focus=secure" in closed(call,"secure input")
            touch(call,"neutral")
            closed(call,"ordinary button")
            opened(call)
            call("mouse")
            wait_ime(False)
            closed(call,"Mac pointer movement after finger")
            opened(call)
            call("selectB")
            wait_ime(False)
            status=closed(call,"other field focused")
            assert "empty=true" in status and "secondEmpty=true" in status
            opened(call,"second")
            inject(call,"keyevent 4")
            wait_ime(False)
            assert "secondEmpty=true" in closed(call,"Android Back")
        elif kind in ("open","insert","cancel","discard","refocus"):
            opened(call)
            if kind=="open":
                call("mouse")
                wait_ime(False)
                print("PASS Mac pointer dismissed the Android keyboard")
                return
            pinyin(call)
            if kind=="discard":call("mouse")
            elif kind=="refocus":call("selectB")
            else:button(call,"取消" if kind=="cancel" else "插入")
            wait_ime(False)
            time.sleep(.27)
            status=call("status")
            assert ("chinese=true" if kind=="insert" else "empty=true") in status and "secondEmpty=true" in status,status
            print("PASS",kind,"exact Chinese match" if kind=="insert" else "no draft delivered","second field stayed empty, IME hidden")
        else:raise ValueError("test")
if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('test',choices=["controls","open","insert","cancel","discard","refocus"])
    parser.add_argument("--verified-split-ime",action="store_true")
    args=parser.parse_args()
    if args.test not in ("controls","open") and not args.verified_split_ime:
        parser.error("Confirm the Chinese split keyboard layout before running this test.")
    test(args.test)
