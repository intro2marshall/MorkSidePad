"""Read-only size comparison. No image of the tablet or other apps is saved.
Run src/build-tests.sh then python3 src/tests/verify-size.py [--installed].
With --installed first press 两屏对比 in the running app.
"""
from pathlib import Path
import json, os, struct, subprocess as sp, sys, tempfile
from PIL import Image

root=Path(__file__).resolve().parents[2]
os.chdir(root)
if not __debug__:raise RuntimeError("safety checks required")
adb_path=Path(os.environ.get('MORK_TOOLS','tools'))/'platform-tools/adb'
if not adb_path.is_file():
    sdk_root=os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or Path.home()/'Library/Android/sdk'
    adb_path=Path(sdk_root)/'platform-tools/adb'
adb=[str(adb_path),'-d']
def check_target():
    tag=sp.check_output(adb+['shell','getprop ro.product.device; dumpsys window | grep mCurrentFocus= | head -1'],text=True,timeout=5)
    assert tag.startswith("liuqin") and 'local.padside.touch/local.padside.touch.DisplayActivity' in tag
check_target()
proc=sp.Popen(['build/checks/SizeProbe']+(['--installed'] if '--installed' in sys.argv else []),stdin=sp.PIPE,stdout=sp.PIPE,text=True)
try:
    line=proc.stdout.readline()
    assert line and proc.poll() is None,"Sample windows not found."
    mac,pad=json.loads(line)
    print("Main",mac,"\nPad",pad,flush=True)
    assert mac['backing']==mac['width']*2 and pad['backing']==pad['width']*2
    with tempfile.TemporaryDirectory() as d:
        f=Path(d)/"only-our-sample.png"
        sp.run(['/usr/sbin/screencapture','-x','-o','-l',str(mac['id']),str(f)],check=True,timeout=3)
        panel=Image.open(f)
        panel.load()
        assert panel.size==(512,224)
        def primary(x,y):return panel.getpixel((x,y))[:3]
    check_target()
    raw=sp.check_output(adb+['exec-out','screencap'],timeout=4)
    w,h,fmt=struct.unpack_from('<III',raw)
    offset=len(raw)-w*h*4
    assert (w,h)==(2880,1800) and fmt in (1,2,5) and offset in (12,16,20,24)
    def secondary(x,y):
        i=offset+4*(y*w+x)
        r,g,b=raw[i:i+3]
        return (b,g,r) if fmt==5 else (r,g,b)
    def mint(r,g,b):return g>135 and b>115 and g>r+40
    def white(r,g,b):return min(r,g,b)>137
    def outline(r,g,b):return min(r,g,b)>148 or (b>90 and b>r+34)
    def measure(data,reader,multX,multY,x0,y0):
        def bounds(search,test):
            x,y,ex,ey=search
            xs=set()
            ys=set()
            for yy in range(round((y0+y)*multY),round((y0+ey)*multY)):
                for xx in range(round((x0+x)*multX),round((x0+ex)*multX)):
                    if test(*reader(xx,yy)):xs.add(xx);ys.add(yy)
            assert xs and ys,("sample not found",search)
            dx,dy=max(xs)-min(xs)+1,max(ys)-min(ys)+1
            return dx,dy,dx*data['mmX']/data['width']/multX,dy*data['mmY']/data['height']/multY
        return [bounds((82,81,193,91),mint),bounds((8,17,81,95),outline),
            bounds((84,54,245,74),white),bounds((84,13,245,50),white)]
    main=measure(mac,primary,2,2,0,0)
    tablet=measure(pad,secondary,w/pad['width'],h/pad['height'],pad['x'],pad['y'])
    del raw
    print("Sample   Mac backing px · mm    Pad panel px · mm    width, height difference")
    for name,a,b in zip(["100pt rule","64pt icon ink","12pt text ink","23pt title ink"],main,tablet):
        print(f"{name:16} {a[0]}×{a[1]} · {a[2]:.3f}×{a[3]:.3f}   {b[0]}×{b[1]} · {b[2]:.3f}×{b[3]:.3f}   Δ {b[2]-a[2]:+.3f}, {b[3]-a[3]:+.3f} mm")
    assert abs(main[0][0]-200)<=1 and abs(tablet[0][0]-100*w/pad['width'])<=2
    if "--baseline" in sys.argv:
        print("PASS reference measured")
    elif "--reference" in sys.argv:
        assert abs(tablet[0][2]-20)<.15
        print("PASS touch reference")
    else:
        for a,b in zip(main,tablet):
            assert abs(a[2]-b[2])<=.17 and abs(a[3]-b[3])<=.17
        for pt in [12,57,64,100]:
            a,b=pt*mac['mmX']/mac['width'],pt*pad['mmX']/pad['width']
            print(f"{pt} pt nominal size {a:.4f} mm, {b:.4f} mm")
            assert abs(a-b)<.025
        print("PASS physical size match, native frame and two-screen samples.")
finally:
    proc.communicate('done\n',timeout=8)
