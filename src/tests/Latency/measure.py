"""Compare monotonic CA commits with the Android *video* layer in a quiet scene.
This records presentation timestamps only. No app contents or other inputs.
Only isolated updates give an unambiguous lag. Range estimates are not an
optical finger-to-photon test. Pass --direct for our own guarded strip only.
"""
from pathlib import Path
import os,subprocess as sp,re,sys,statistics as st,time,uuid,struct,threading,select
import ctypes
clock_ns=ctypes.CDLL(None).clock_gettime_nsec_np
clock_ns.restype=ctypes.c_uint64
def uptime():return clock_ns(8)  # Darwin CLOCK_UPTIME_RAW, same origin as DispatchTime
os.chdir(Path(__file__).resolve().parents[3])
if not __debug__:raise RuntimeError("safety checks required")
adb_path=Path(os.environ.get('MORK_TOOLS','tools'))/'platform-tools/adb'
if not adb_path.is_file():
    sdk_root=os.environ.get('ANDROID_SDK_ROOT') or os.environ.get('ANDROID_HOME') or Path.home()/'Library/Android/sdk'
    adb_path=Path(sdk_root)/'platform-tools/adb'
adb=[str(adb_path),'-d']
airplay='--airplay' in sys.argv
if airplay and (not __debug__ or set(sys.argv[1:]) not in (
        {'--airplay','--scroll'}, {'--airplay','--scroll','--sustained'})):
    raise RuntimeError('AirPlay only supports the guarded native scroll fixture')
activity='AirActivity' if airplay else 'DisplayActivity'
def check_air():
    return (sp.run(['pgrep','-x','MorkSidePad|MorkSidePad Wi-Fi|PadAirWake|PadSide|PadProof|padhost|padhost-144'],capture_output=True).returncode==1 and
        'padside_' not in sp.check_output(adb+['reverse','--list'],text=True) and
        sp.run(['build/airplay-check/inspect','--direct'],capture_output=True).returncode==0 and
        air_viewer_clear())
def air_viewer_clear():
    # 3.0 hides all five buttons when the full-screen viewer is ready.
    # Fail closed on new controls, hidden video or an incomplete activity dump.
    lines=usb('dumpsys activity local.padside.touch/.AirActivity | grep -E "android.widget.Button|android.view.SurfaceView|mResumed="').splitlines()
    buttons=[line.partition(' ')[2] for line in (s.strip() for s in lines) if line.startswith('android.widget.Button{')]
    return (len(buttons)==5 and all(flags.startswith('G') for flags in buttons)
            and sum('mResumed=true mStopped=false mFinished=false' in line for line in lines)==1
            and sum('android.view.SurfaceView{' in line and ' V.' in line and ' 0,0-2880,1800' in line for line in lines)==1)
def usb(command,timeout=6):
    return sp.check_output(adb+['shell',command],timeout=timeout,text=True).strip()
def pad():
    return (usb('getprop ro.product.device')=='liuqin' and
        ('local.padside.touch/local.padside.touch.'+activity) in usb('dumpsys window|grep "mCurrentFocus=" |head -1') and
        (not airplay or check_air()) and
        '2880x1800' in usb('dumpsys display|grep -E "mBaseDisplayInfo=|mDisplayInfo=|real 2880 x 1800"|head -4|tr -d " "'))
def clock(s):
    samples=[]
    for n in range(64):
        a=uptime();s.stdin.write(b'P');s.stdin.flush()
        p=struct.unpack('>Q',s.stdout.read(8))[0]
        b=uptime()
        if n>1:samples.append((b-a,p-(a+b)//2))
    best=sorted(samples)[:8]
    return round(st.median([d for t,d in best])),max(t for t,d in best)/2e6
def getlayer():
    layer=re.search(rf'(SurfaceView\[local\.padside\.touch/local\.padside\.touch\.{activity}\]\(BLAST\)#\d+)',usb('dumpsys SurfaceFlinger --list|grep "SurfaceView.*local.padside.touch.*BLAST"')).group(1)
    return 'dumpsys SurfaceFlinger --latency "'+layer+'"'
def display():
    proc=sp.Popen(['build/touch-latency/marker']+(['--quiet','--bursts'] if '--bursts' in sys.argv else ['--quiet'] if '--quiet' in sys.argv else []),stdout=sp.PIPE,text=True)
    try:
        first=proc.stdout.readline().strip()
        assert first.startswith('READY'),first
        shots={}
        while proc.poll() is None:
            for line in usb(surface).splitlines()[1:]:
                if len(line.split())!=3:continue
                a,b,c=map(int,line.split())
                if b>0 and b<2**60:shots[b]=a
            time.sleep(.333)
        assert proc.returncode==0
        bursts='--bursts' in sys.argv
        marks=[int(t.split()[2]) for t in proc.stdout.read().splitlines() if t.startswith('BURST ' if bursts else 'PULSE ')]
        assert len(marks)==(6 if bursts else 30) and pad()
        return marks,shots
    finally:
        if proc.poll() is None:proc.terminate()
def bounds(proc):
    if not pad():raise RuntimeError("unexpected app or tablet")
    proc.stdin.write("check\n");proc.stdin.flush()
    limit=time.monotonic()+1
    while time.monotonic()<limit:
        line=proc.stdout.readline().strip()
        if line=='SAFE':return
        if not line or line=='STOP':break
        direct.append(line)
    raise RuntimeError("panel not on top")
direct=[]
def contacts():
    grid='--grid' in sys.argv
    menu='--menu' in sys.argv
    hold='--hold' in sys.argv
    lens='--lens' in sys.argv
    if '--compensate' in sys.argv or (menu and grid) or (lens and not menu):
        raise ValueError("use one guarded fixture with unmodified tablet coordinates")
    proc=sp.Popen(['build/touch-latency/marker','--direct']+(['--grid'] if grid else ['--menu'] if menu else []),stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    try:
        first=proc.stdout.readline().strip()
        assert first.startswith('READY'),first
        assert pad() and 'padside_trial_' in sp.check_output(adb+['reverse','--list'],text=True)
        # Every injection is confined to our own panel. The synthetic menu
        # must cover the real bar, with all test points inside its bounds.
        if menu:
            _,_,_,bar_pt,height_pt=first.split()
            bar_px=int(float(bar_pt)*1800/float(height_pt)+.5)
            if not 46 < bar_px <= 160:raise RuntimeError("unsafe or unavailable menu geometry")
            print("Menu bar height px",bar_px,"target center px",bar_px/2)
        tests=[(x,288) for x in (712,1032,1440,1848,2168)]
        if grid:tests=[(x,y) for y in (153,900,1512) for x in (170,1440,2630)]
        if menu:tests=[(x,y) for x,y in [(2068,25),(2329,44),(2534,46),(2649,37),(2734,44),(2793,25)]]
        for x,y in tests:
            bounds(proc)
            ix,iy=x,y
            line='if dumpsys window|grep "mCurrentFocus=" |head -1 |grep -q "local.padside.touch/local.padside.touch.DisplayActivity";then input touchscreen tap %d %d;fi'%(ix,iy)
            if hold:line=line.replace('touchscreen tap %d %d'%(ix,iy),'touchscreen swipe %d %d %d %d %d'%(ix,iy,ix,iy,60+tests.index((x,y))*8))
            usb(line)
            time.sleep(.185)
            bounds(proc)
            starts=[v for v in direct if v.startswith("DIRECT begin")]
            if len(starts)<tests.index((x,y))+1:
                print("No direct contact at target",len(starts)+1,"of",len(tests),"; stopping. Markers received",[l.split()[0] for l in direct if l][:24])
                raise RuntimeError("no new direct contact")
        bounds(proc)
        if menu:
            if lens:
                line='if dumpsys window|grep "mCurrentFocus=" |head -1|grep -q "local.padside.touch/local.padside.touch.DisplayActivity";then input touchscreen swipe 2470 36 2600 36 1780;fi'
                swipe=sp.Popen(adb+['shell',line],stdout=sp.DEVNULL)
                time.sleep(.58)
                bounds(proc)
                assert proc.poll() is None and swipe.poll() is None
                data=sp.check_output(adb+['exec-out','screencap','-p'],timeout=4)
                bounds(proc)
                assert proc.poll() is None
                import tempfile
                with tempfile.TemporaryDirectory() as folder:
                    path=Path(folder)/'sample.png'
                    path.write_bytes(data)
                    sp.run(['sips','-c','400','1100','--cropOffset','0','1780',path,'--out','build/touch-latency/lens.png'],check=True,stdout=sp.DEVNULL)
                swipe.wait(timeout=4)
            else:
                usb('if dumpsys window|grep "mCurrentFocus=" |head -1|grep -q "local.padside.touch/local.padside.touch.DisplayActivity";then input touchscreen swipe 2470 36 2600 36 640;fi')
        else:
            usb('if dumpsys window|grep "mCurrentFocus=" |head -1 |grep -q "local.padside.touch/local.padside.touch.DisplayActivity";then input touchscreen swipe 720 288 2160 288 560;fi')
        time.sleep(.32)
        bounds(proc)
        if sum(line.startswith('DIRECT begin') for line in direct)!=len(tests)+1:
            raise RuntimeError("expected one contact per target and one slide")
        count=len(tests)
        moves=[]
        errors=[]
        for line in direct:
            if (line.startswith('MOUSE ') or line.startswith('EVENT ')) and grid:
                print(line.split()[0],"observed",round(float(line.split()[1])*2880,2),round(float(line.split()[2])*1800,2))
            if line.startswith("DIRECT begin") and tests:
                x,y=tests.pop(0)
                dx=float(line.split()[3])*2880-x;dy=float(line.split()[4])*1800-(bar_px/2 if menu else y)
                if not (abs(dx)<=1 and abs(dy)<=1):
                    raise RuntimeError("touch error exceeds one pixel on an axis: %.3f, %.3f"%(dx,dy))
                errors.append((abs(dx),abs(dy)))
                print("Direct touch error on test strip, x/y px",round(dx,2),round(dy,2))
            elif menu and line.startswith('DIRECT begin'):
                print('Slide and release delivered at x/y',round(float(line.split()[3])*2880,2),round(float(line.split()[4])*1800,2))
            if line.startswith("DIRECT move"):moves.append(int(line.split()[2]))
        assert not tests and len(errors)==count
        print("PASS",count,"targets, max absolute x/y px",*(round(max(axis),3) for axis in zip(*errors)))
        if len(moves)>3:
            gaps=sorted((b-a)/1e6 for a,b in zip(moves,moves[1:]))
            print("Direct touch move events",len(moves),"median interval ms",round(st.median(gaps),2),"p95 ms",round(gaps[int(len(gaps)*.95)],2),"max ms",round(max(gaps),2))
    finally:
        if proc.poll() is None:proc.stdin.write("quit\n");proc.stdin.flush()
        proc.wait(timeout=3)
def motionloop():
    if not __debug__:raise RuntimeError("requires checks")
    assert 'PASS exactly one new Bluetooth' in sp.check_output(['build/touch-latency/InspectTablet','--direct'],text=True)
    proc=sp.Popen(['build/touch-latency/marker','--direct','--quiet'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    points=[];shots={};inputs=[];observed=[]
    try:
        assert proc.stdout.readline().startswith('READY')
        # A prestarted, single-use adb shell can touch only the verified test
        # strip's center. Timing includes shell dispatch; no system-wide trace.
        for i in range(11):
            cmd='if dumpsys window |grep "mCurrentFocus="|head -1|grep -q "local.padside.touch/local.padside.touch.DisplayActivity";then echo READY; read once; if [ "$once" = TOUCH ]; then input touchscreen swipe 1440 288 1440 288 72;fi;fi'
            if '--tap' in sys.argv:cmd=cmd.replace('swipe 1440 288 1440 288 72','tap 1440 288')
            if '--repeat' not in sys.argv:cmd=cmd.replace('1440 288',str(1010+(i%3)*430)+' 288')
            with sp.Popen(adb+['shell','-T',cmd],stdin=sp.PIPE,stdout=sp.PIPE,text=True) as fire:
                assert fire.stdout.readline().strip()=='READY'
                bounds(proc)
                count=len(direct)
                t=uptime()
                fire.stdin.write("TOUCH\n");fire.stdin.flush()
                assert fire.wait(timeout=3)==0
            time.sleep(.145)
            bounds(proc)
            events=[int(v.split()[2]) for v in direct[count:] if v.startswith('DIRECT begin ')]
            commits=[int(v.split()[2]) for v in direct[count:] if v.startswith('PULSE ')]
            if '--details' in sys.argv:
                print("AppKit diagnostics",[(a.split()[1],round((int(a.split()[2])-t)/1e6,2),round(float(a.split()[3])*2880,2)) for a in direct[count:] if a.startswith("DIRECT ")][:14])
            print("Test event types",i+1," ".join(a.split()[1] if a.startswith("DIRECT ") else a.split()[0] for a in direct[count:]),flush=True)
            if len(events)!=1 or len(commits)!=1:
                print("Skipped launch",i+1,"events",len(events),"pulses",len(commits),"records",len(direct)-count,flush=True)
                if i<2 and not inputs and i==1:raise RuntimeError("no direct triggers")
                continue
            inputs.append(t);points.extend(commits);observed.extend(events)
            for line in usb(surface).splitlines()[1:]:
                if len(line.split())!=3:continue
                a,b,c=map(int,line.split())
                if b>0 and b<2**60:shots[b]=a
        if len(inputs)<7:raise RuntimeError("test panel interrupted")
        return points,shots,inputs,observed
    finally:
        if proc.poll() is None:proc.stdin.write('quit\n');proc.stdin.flush()
        proc.wait(timeout=3)
def scrollview():
    if not __debug__:raise RuntimeError("checks disabled")
    wheel="--wheel" in sys.argv
    duration=1200 if "--sustained" in sys.argv else 580
    if wheel:
        pid=sp.check_output(['pgrep','-x','MorkSidePad'],text=True).strip()
        assert pid.isnumeric()
        assert sp.check_output(['ps','-p',pid,'-o','comm='],text=True).strip()=='/Applications/MorkSidePad.app/Contents/MacOS/MorkSidePad'
        links=sp.check_output(adb+['reverse','--list'],text=True)
        assert "padside_trial_" not in links
        assert pad()
        print("Route", "wired" if 'padside_usb_' in links else "wireless", "pixel scroll")
    elif airplay:
        assert check_air()
    else:
        assert "PASS exactly one new Bluetooth" in sp.check_output(['build/touch-latency/InspectTablet','--direct'],text=True)
    fixture='build/airplay-check/marker' if airplay else 'build/touch-latency/marker'
    watch="--watch-pointer" in sys.argv
    flags=(['--wheel'] if wheel else [])+(['--watch-pointer'] if watch else [])
    p=sp.Popen([fixture,'--direct','--quiet','--scroll']+flags,stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    windows=[];shots=set()
    def take():
        for row in usb(surface).splitlines()[1:]:
            fields=row.split()
            if len(fields)==3 and 0<int(fields[1])<2**61:shots.add(int(fields[1]))
    try:
        assert p.stdout.readline().startswith("READY")
        time.sleep(.9)
        for i in range(6):
            # Mouse-free, stop if there is no quiet period after the last
            # deceleration. A tail of the prior stroke could bias onset.
            t0=uptime()
            repeated="--repeated" in sys.argv
            if repeated:bounds(p)
            while not repeated:
                bounds(p)
                previous=[int(x.split()[1]) for x in direct if x.startswith('ROW ')]
                if not previous or uptime()-max(previous)>300e6:break
                assert uptime()-t0<4e9,"no stationary gap between strokes"
                time.sleep(.2)
            index=len(direct)
            a,b=(1260,540) if i%2==0 else (540,1260)
            command='if dumpsys window | grep "mCurrentFocus=" | head -1 | grep -qF "local.padside.touch/local.padside.touch.%s";then input touchscreen swipe 1440 %d 1440 %d %d && echo done;fi'%(activity,a,b,duration)
            launch=uptime()
            finger=sp.Popen(adb+['shell',command],text=True,stdout=sp.PIPE)
            # Timestamp completion on a waiting thread. Surface dumps take a
            # variable time and must not extend the active portion of each swipe.
            cut=[]
            def capture_end():
                finger.wait()
                cut.append(uptime())
            waiter=threading.Thread(target=capture_end,daemon=True)
            waiter.start()
            try:
                while waiter.is_alive():
                    assert uptime()-launch<6e9,"tablet input timeout"
                    take()
                    waiter.join(.135)
            finally:
                if finger.poll() is None:finger.terminate()
                waiter.join(3)
            assert cut and 'done' in finger.communicate(timeout=3)[0] and finger.returncode==0
            end=cut[0]
            for _ in range(5):
                take()
                time.sleep(.15)
            bounds(p)
            if watch:
                samples=[t.split() for t in direct[index:] if t.startswith('POINTER ')]
                assert samples and sum(int(t[1]) for t in samples)>10,"no pointer samples"
                count=sum(int(t[2]) for t in samples)
                if all(len(t)>3 for t in samples): print("Pointer position changes",sum(int(t[3]) for t in samples))
                print("Pointer over Pad",count,"of",sum(int(t[1]) for t in samples))
                assert count==0,"shared mouse entered Pad during scroll or inertia"
            clicks=[t.split()[1] for t in direct[index:] if t.startswith("MOUSE ")]
            assert not clicks,("unexpected click in test panel",clicks)
            rows=[(int(t.split()[1]),float(t.split()[2])) for t in direct[index:] if t.startswith('ROW ')]
            # On a reversal ignore the old direction's inertial tail.
            # The first displacement in the fresh direction starts this sample.
            if repeated:
                direction=1 if i%2==0 else -1
                rows=rows[next(j for j in range(1,len(rows)) if rows[j][0]>launch and direction*(rows[j][1]-rows[j-1][1])>0):]
            inside=[q for q in rows if q[0]<end]
            after=[q for q in rows if q[0]>end+80e6]
            if len(inside)<8:
                print("Missing stroke",i+1,"list updates",len(inside),"wheel events",sum(x.startswith("WHEEL ") for x in direct[index:]))
            assert len(inside)>=8,"native list did not scroll"
            start=inside[0][0]
            assert start>launch
            if wheel:
                eventTimes=[int(x.split()[1]) for x in direct[index:] if x.startswith('WHEEL ') and start+90e6<=int(x.split()[1])<=start+500e6]
                if len(eventTimes)>2:print("Delivered pixel scroll events per second",round((len(eventTimes)-1)*1e9/(eventTimes[-1]-eventTimes[0]),1))
            if "--sustained" in sys.argv:
                stream=[t for t,y in inside if start+150e6<=t<=start+1100e6]
                if len(stream)>1:
                    print('Sustained AppKit', round((len(stream)-1)*1e9/(stream[-1]-stream[0]),2),
                          'longest ms', round(max(b-a for a,b in zip(stream,stream[1:]))/1e6,2))
            changes=[(b[0]-a[0])/1e6 for a,b in zip(inside,inside[1:]) if start+90e6<a[0] and b[0]<start+500e6]
            print("AppKit initial after cmd",round((start-launch)/1e6,1),"ms, mid sample FPS",round(1000/st.mean(changes),1),"max gap",round(max(changes),1),"active span ms",round((end-start)/1e6,1),flush=True)
            distance=inside[-1][1]-inside[0][1]
            assert distance*(1 if i%2==0 else -1)>100,("wrong direction or incomplete scroll",i+1,round(distance,1))
            print("Scroll",i+1,"direct-phase change pt",round(distance,1),"updates",len(inside),"after-lift updates",len(after),flush=True)
            inertia=[(s-y)/1e6 for (y,_),(s,_) in zip(rows,rows[1:]) if end+95e6<=y and s<end+380e6]
            if inertia:print("AppKit coast updates per second",round(1000/st.mean(inertia),1))
            windows.append((start,end,after[-1][0] if after else None))
        return windows,shots
    finally:
        if p.poll() is None:p.stdin.write("quit\n");p.stdin.flush()
        p.wait(timeout=3)
def motion():
    # Own full-screen panel. All strokes begin/end within the verified test
    # strip, well below the menu bar. Observe only the PadSide SurfaceView.
    if not __debug__:raise RuntimeError("requires checks")
    assert 'PASS exactly one new Bluetooth' in sp.check_output(['build/touch-latency/InspectTablet','--direct'],text=True)
    drag='--drag' in sys.argv
    strokes=[]
    panel=sp.Popen(['build/touch-latency/marker','--direct','--quiet','--drag' if drag else '--motion'],stdin=sp.PIPE,stdout=sp.PIPE,text=True)
    samples=set()
    def take():
        for line in usb(layer).splitlines()[1:]:
            items=line.split()
            if len(items)==3 and 0<int(items[1])<2**61:samples.add(int(items[1]))
    try:
        layer=getlayer()
        assert panel.stdout.readline().startswith('READY')
        time.sleep(1.8)
        bounds(panel)
        take()
        start=max(samples)
        moves=[]
        for i in range(10):
            bounds(panel)
            mark=len(direct)
            left,right=(720,2160) if i%2==0 else (2160,720)
            script='if dumpsys window|grep "mCurrentFocus="|head -1|grep -qF "local.padside.touch/local.padside.touch.DisplayActivity";then input touchscreen swipe %d 288 %d 288 735;fi'%(left,right)
            finger=sp.Popen(adb+['shell',script],stdout=sp.DEVNULL)
            while finger.poll() is None:
                take()
                time.sleep(.15)
            assert finger.wait(timeout=3)==0
            time.sleep(.075)
            bounds(panel)
            take()
            reports=[l.split() for l in direct[mark:] if l.startswith("DIRECT ")]
            # The Android injection may finish before the last Bluetooth report
            # reaches AppKit. Never start the next stroke with a pending lift.
            finish_by=time.monotonic()+.35
            while (not reports or reports[-1][1]=='move' or reports[-1][1]=='begin') and time.monotonic()<finish_by:
                time.sleep(.03)
                bounds(panel)
                take()
                reports=[l.split() for l in direct[mark:] if l.startswith("DIRECT ")]
            if not reports or [r[1] for r in reports if r[1]!='move']!=['begin','end'] or reports[0][1]!='begin' or reports[-1][1]!='end':
                raise RuntimeError("Incomplete gesture %d, phases %s"%(i+1,[r[1] for r in reports]))
            if drag:strokes.append((int(reports[0][2]),int(reports[-1][2]),len(reports)))
            positions=[float(r[3]) for r in reports]
            assert abs(positions[0]-left/2880)<.01 and abs(positions[-1]-right/2880)<.04
            times=[int(r[2]) for r in reports if r[1]=='move']
            moves.extend([(b-a)/1e6 for a,b in zip(times,times[1:])])
            print("Stroke",i+1,"move events",len(times),flush=True)
        if drag:
            time.sleep(.18)
            take()
            assert pad()
            return strokes,samples
        warm=sorted(t for t in samples if t>=start+2e9)
        gaps=[(b-a)/1e6 for a,b in zip(warm,warm[1:])]
        assert len(gaps)>250 and max(gaps)<400
        print('PASS 10 full strokes. Mac direct move delivery median ms',round(st.median(moves),2),'p95 ms',round(st.quantiles(moves,n=20)[18],2),'max ms',round(max(moves),2))
        print('Concurrent animation, warm samples',len(warm),'fps',round(1000/st.mean(gaps),2),'median ms',round(st.median(gaps),2),'p95 ms',round(st.quantiles(gaps,n=20)[18],2),'over 22ms',sum(g>22 for g in gaps))
    finally:
        if panel.poll() is None:panel.stdin.write('quit\n');panel.stdin.flush()
        panel.wait(timeout=3)
if not pad():raise RuntimeError("requires MorkSidePad foreground on wired landscape Pad 6 Pro")
if '--motion' in sys.argv:
    motion()
    sys.exit()
if '--direct' in sys.argv:
    if not __debug__:raise RuntimeError("checks disabled")
    contacts()
    sys.exit()
surface=getlayer()
tmp='/data/local/tmp/padside-clock-'+uuid.uuid4().hex+'.jar'
assert not usb('if test -e '+tmp+'; then echo occupied;fi')
sp.check_call(adb+['push','build/touch-latency/clock.jar',tmp],stdout=sp.DEVNULL)
try:
    assert usb("chmod 400 "+tmp+";sha256sum "+tmp).split()[0]==__import__('hashlib').sha256(Path('build/touch-latency/clock.jar').read_bytes()).hexdigest()
    with sp.Popen(adb+['shell','-T','CLASSPATH='+tmp+' app_process /system/bin local.padside.touch.PadClock'],stdin=sp.PIPE,stdout=sp.PIPE) as service:
        offset1,err1=clock(service)
        if "--scroll" in sys.argv:windows,shots=scrollview()
        elif "--drag" in sys.argv:strokes,shots=motion()
        elif "--loop" in sys.argv:marks,shots,inputs,observed=motionloop()
        else:marks,shots=display()
        offset2,err2=clock(service)
        service.stdin.close()
        service.wait(timeout=2)
        print("USB half RTT ms",round(max(err1,err2),2),"offset drift ms",round(abs(offset2-offset1)/1e6,3))
    offset=(offset1+offset2)//2
    timed=sorted(t-offset for t in shots)
    if "--scroll" in sys.argv:
        assert len(windows)==6 and max(err1,err2)<8 and abs(offset1-offset2)<6e6
        def summary(phase,intervals):
            assert intervals
            print(phase,"intervals",len(intervals),"mean fps",round(1000/st.mean(intervals),2),"p95 ms",round(st.quantiles(intervals,n=20,method='inclusive')[18],2),"max ms",round(max(intervals),2),"over 28 ms",sum(d>28 for d in intervals))
        active=[];coast=[];sustained=[];initial=[]
        # Count every present over the whole measurement window. A freeze
        # crossing either edge must not drop out of the interval histogram.
        observed=elapsed=0
        for start,end,last in windows:
            if "--sustained" in sys.argv:
                lo=start+150e6
                hi=min(start+1100e6,end)
                assert hi>lo, "contact did not last through the sampling window"
                count=sum(lo<=t<hi for t in timed)
                elapsed+=hi-lo
                observed+=count
                print("Contact presentation",count,"over ms",round((hi-lo)/1e6,2),"fps",round(count*1e9/(hi-lo),2))
                sustained.extend((b-a)/1e6 for a,b in zip(timed,timed[1:]) if lo<=a and b<=hi)
            if not "--repeated" in sys.argv and not any(start-155e6<v<start for v in timed):
                initial.append((next(v for v in timed if v>=start)-start)/1e6)
            delays=[(b-a)/1e6 for a,b in zip(timed,timed[1:]) if start+90e6<=a and b<=min(start+500e6,end)]
            print("Segment fps",round(1000/st.mean(delays),2),"max ms",round(max(delays),2))
            for a,b in zip(timed,timed[1:]):
                if start+90e6<=a and b<=min(start+500e6,end):active.append((b-a)/1e6)
                if last and end+95e6<=a and b<=min(end+380e6,last):coast.append((b-a)/1e6)
        print("PASS 6 native NSScrollView strokes. Only the list changes on the panel.")
        summary("Scrolling",active)
        if coast:summary("Coasting",coast)
        if sustained:summary("Sustained",sustained)
        if elapsed:print("Full-window contact presents",observed,"elapsed ms",round(elapsed/1e6,2),"fps",round(observed*1e9/elapsed,2))
        if initial:print("List movement to next present estimates (ms)",[round(t,1) for t in initial])
        sys.exit()
    if "--bursts" in sys.argv:
        early=[]; later=[]; first=[]
        for i,t in enumerate(marks):
            window=[v for v in timed if t<=v<t+1680e6]
            assert len(window)>55
            quiet=not any(t-200e6<v<t for v in timed)
            delay=(window[0]-t)/1e6
            if quiet:first.append(delay)
            gaps=[(b-a)/1e6 for a,b in zip(window,window[1:])]
            head=[d for a,d in zip(window,gaps) if a<window[0]+500e6]
            early.extend(head)
            later.extend(gaps[len(head):])
            print("Burst",i+1,"distinct video presents",len(window),"first ms",round(delay,2) if quiet else "background update before start","first 500ms fps",round(1000/st.mean(head),2),"worst interval ms",round(max(gaps),2))
        assert len(first)>=3
        print("PASS 6 bursts. First half second",round(1000/st.mean(early),2),"fps, remaining",round(1000/st.mean(later),2),"fps, isolated starts",len(first),"first update median ms",round(st.median(first),2),"gaps over 22 ms",sum(d>22 for d in early+later))
        sys.exit()
    if "--drag" in sys.argv:
        # Each gesture has a quiet gap before and after. Use its first
        # response, motion intervals and final presentation. Never pair
        # one-to-one in the middle of a gesture where updates can coalesce.
        firsts=[];tails=[];gaps=[];count=0;reports=0
        assert len(strokes)==10
        for began,ended,n in strokes:
            frames=[t for t in timed if began<=t<ended+145000000]
            assert not any(began-105000000<q<began for q in timed)
            assert len(frames)>15 and ended-began>500000000
            count+=len(frames);reports+=n
            firsts.append((frames[0]-began)/1e6)
            tails.append((frames[-1]-ended)/1e6)
            # Exclude the first and last intervals as the finger has
            # not yet moved or may not move again at lift.
            gaps.extend((b-a)/1e6 for a,b in zip(frames[1:-2],frames[2:-1]))
        def summary(label,v):
            print(label,"n",len(v),"median ms",round(st.median(v),2),"p95 ms",round(st.quantiles(v,n=20,method="inclusive")[18],2),"max ms",round(max(v),2))
        print("PASS 10 direct drags, independent animation disabled. Events",reports,"distinct video presents",count)
        summary("Began to first video",firsts)
        summary("Last video relative to lift",tails)
        summary("Moving intervals",gaps)
        print("Motion rate",round(1000/st.mean(gaps),2),"fps with >28 ms gaps",sum(d>28 for d in gaps),"of",len(gaps))
        sys.exit()
    print("ranges delta start, end, process ms", (timed[0]-marks[0])/1e6,(timed[-1]-marks[-1])/1e6,(uptime()-marks[-1])/1e6)
    assert timed[-1]>marks[0] and timed[0]<marks[-1]
    if "--loop" in sys.argv:
        def stats(label,ns):
            ms=[round(n/1e6,2) for n in ns]
            print(label,'n',len(ms),'median ms',st.median(ms),'range',min(ms),max(ms))
        stats('Prestarted USB test command to Mac direct handler, includes command overhead',[v-t for t,v in zip(inputs,observed)])
        matched=[]
        for t,v,pressed in zip(marks,observed,inputs):
            hits=[stamp for stamp in timed if t-130e6<stamp<t+180e6]
            if len(hits)==1 and hits[0]>t:matched.append((hits[0]-v,hits[0]-pressed))
        if len(matched)>=7:
            stats('Mac direct handler to isolated Pad video present',[m[0] for m in matched])
            stats('USB test command to corresponding video present, includes command overhead',[m[1] for m in matched])
        else:print('Insufficient isolated presents for end-to-end estimate')
    anchors=[]
    for a,b in zip(timed,timed[1:]):
        if b-a>110e6:anchors.append(b)
    quiet=[]
    for t in marks:
        times=[round((a-t)/1e6,2) for a in anchors if t<=a<t+170e6]
        if len(times)==1:quiet.extend(times)
    print("Panel commits",len(marks),"video presents before last commit",sum(marks[0]<=x<=marks[-1] for x in timed),"isolated updates",len(quiet))
    print("Lag from quiet intervals ms",quiet)
    if len(quiet)>=(7 if "--loop" in sys.argv else 22):print("Isolated median ms",st.median(quiet),"p90 ms",sorted(quiet)[int(.90*len(quiet))])
    else:print("Not enough isolated commits to use this metric")
    # Distribution of all relative present times, for diagnosing non-static desktops.
    import collections
    print("Cross-correlation, ms in 5ms bins:",sorted(collections.Counter(5*round((a-t)/5e6) for a in timed for t in marks if -25e6<=(a-t)<160e6).items()))
finally:
    usb('rm -- '+tmp)
