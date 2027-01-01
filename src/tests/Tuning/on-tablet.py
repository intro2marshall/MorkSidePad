"""Exercise local queues on the tablet runtime. No Bluetooth calls, UI, or input."""
from pathlib import Path
import os,subprocess as sp,hashlib,uuid
os.chdir(Path(__file__).resolve().parents[3])
if not __debug__:raise RuntimeError("needs checks")
adb=['tools/platform-tools/adb','-d']
def device(command):
    return sp.check_output(adb+['shell',command],text=True,timeout=15).strip()
assert device('getprop ro.product.device')=='liuqin' and device('getprop ro.product.model')=='23046RP50C'
out=Path("build/tuning-check")
sdk=Path("tools/touch-sdk/bin")
jdk=Path("tools/touch-sdk/jdk/Contents/Home/bin")
jar=out/'tuning.jar'
names=['ContactFrame','MenuAim','ReportPump','TouchTuning','RenderClock']
files=[Path('src/tablet')/(n+'.java') for n in names]+[Path("src/tests/Tuning/TuningTests.java")]
classes=out/'local/padside/touch'
out.mkdir(parents=True,exist_ok=True)
sp.check_call([jdk/'javac','--release','11','-d',out,*files])
sources=[x for x in classes.glob("*.class") if x.stem.split('$')[0] in names+['TuningTests']]
sp.check_call([jdk/'java','-cp',sdk/'d8.jar','com.android.tools.r8.D8','--min-api','31','--lib',sdk/'android.jar','--output',jar,*sources])
path='/data/local/tmp/padside-tune-'+uuid.uuid4().hex+'.jar'
assert not device("if test -e "+path+";then echo occupied;fi")
sp.check_call(adb+['push',jar,path],stdout=sp.DEVNULL,stderr=sp.DEVNULL)
try:
    actual=device("chmod 400 "+path+";sha256sum "+path).split()[0]
    assert actual==hashlib.sha256(jar.read_bytes()).hexdigest()
    for i in range(3):
        log=device('CLASSPATH='+path+' app_process /system/bin local.padside.touch.TuningTests')
        assert log.count('PASS')==2
        print(log)
finally:
    device("rm -- "+path)
