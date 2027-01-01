#!/usr/bin/env python3
"""End-to-end synthetic video and counted touch exercise, dedicated AVDs only."""
import argparse, collections, json, os, re, socket, struct, subprocess, threading, time
from pathlib import Path

root=Path(__file__).resolve().parents[3]
work=root/"build/compatibility"
pkg="local.padside.touch"
parser=argparse.ArgumentParser()
parser.add_argument("--emulator",required=True)
parser.add_argument("--server",type=int,default=5039)
parser.add_argument("--avc",action="store_true")
parser.add_argument("--apk",type=Path,default=root/"build/android/MorkSidePad-3.0.0-dev.apk")
parser.add_argument("--relay",action="store_true")
args=parser.parse_args()
if not re.fullmatch(r"emulator-[0-9]{4,5}",args.emulator): raise SystemExit("An isolated emulator is required")
if not args.apk.name.endswith("-dev.apk"): raise SystemExit("Use the isolated development receiver")
tool=Path(os.environ.get('MORK_TOOLS',root/'tools'))/'platform-tools/adb'
prefix=[str(tool),'-P',str(args.server),'-s',args.emulator]
def adb(*cmd,timeout=20):
    return subprocess.check_output(prefix+list(map(str,cmd)),timeout=timeout,text=True).strip()

def shell(*cmd):
    return adb("shell",*cmd)

def read(sock,n):
    data=b""
    while len(data)<n:
        b=sock.recv(n-len(data))
        if not b:raise EOFError()
        data+=b
    return data

def packet(sock):
    tag,n=struct.unpack(">BI",read(sock,5))
    if n>32768:raise ValueError("oversized control")
    return tag,read(sock,n)

def caps():
    return shell("am","broadcast","-a",pkg+".DISPLAY_CAPS","-n",pkg+"/.DisplayCaps")

def simulate():
    assert shell("getprop","ro.kernel.qemu")=="1"
    api=int(shell("getprop","ro.build.version.sdk"))
    assert api>=31
    assert "Success" in adb("install","-r",args.apk,timeout=90)
    assert "Status: ok" in shell("am","start","-W","-n",pkg+"/.HomeActivity")
    time.sleep(.9)
    idle=caps()
    assert "result=27," in idle, idle
    mode="avc" if args.avc else "hevc"
    result_path=work/(f"api{api}-{mode}"+("-relay" if args.relay else ""))
    result_path.mkdir(exist_ok=True,parents=True)
    relay=None
    with socket.socket() as listener:
        listener.bind(("127.0.0.1",0));listener.listen(1);listener.settimeout(12)
        port=listener.getsockname()[1];viewer=port
        remote="localabstract:padside_usb_"+str(port) if args.relay else "tcp:"+str(port)
        adb("reverse","--no-rebind",remote,"tcp:"+str(port))
        try:
            if args.relay:
                binary="/data/local/tmp/mork-integration-"+str(port)
                assert shell("if [ -e "+binary+" ]; then echo no; else echo yes; fi")=="yes"
                adb("push",root/"build/padstream-arm64",binary)
                shell("chmod","700",binary)
                relay=subprocess.Popen(prefix+["shell","-T",binary,str(port),"0","40"],stdout=subprocess.PIPE,text=True)
                try:
                    greeting=relay.stdout.readline()
                    assert greeting.startswith("READY "),greeting
                    viewer=int(greeting.split()[1])
                finally:shell("rm","--",binary)
            assert "Status: ok" in shell("am","start","--activity-single-top","-W","-n",pkg+"/.DisplayActivity","--ei","port",viewer,"--ei","max_fps",60)
            sock,_=listener.accept()
            with sock:
                sock.settimeout(6)
                tag,hello=packet(sock)
                version,w,h,dpi,rate,mask=struct.unpack(">HHHHBB",hello)
                assert tag==1 and version==2 and 30<=rate<=60 and mask in (1,2,3)
                assert w>=320 and h>=320 and 70<=dpi<=1000
                if not (mask & (1 if args.avc else 2)):raise AssertionError("codec unavailable "+str(mask))
                print("HELLO",api,w,h,dpi,rate,mask,flush=True)
                stream=result_path/"pattern.bin"
                subprocess.run([str(work/"pattern"),str(w),str(h),str(rate),"h264" if args.avc else "hevc",str(stream)],check=True)
                content=stream.read_bytes()
                frames=[]
                while content:
                    t,n=struct.unpack(">BI",content[:5])
                    if t==0x81:sock.sendall(content[:5+n])
                    else:
                        assert t==0x82
                        frames.append(content[:5+n])
                    content=content[n+5:]
                assert len(frames)==64 and frames[0][5]==1
                counts=collections.Counter(); samples=[];errors=[];responses=[]
                def receive():
                    try:
                        while True:
                            t,b=packet(sock);counts[t]+=1
                            if t==11:samples.append(struct.unpack(">HHHHH",b))
                            if t==5:responses.append(b)
                    except (ConnectionError,EOFError,OSError):pass
                    except Exception as exc:errors.append(str(exc))
                def contacts():
                    try:
                        time.sleep(.4)
                        assert 'result=28,' in caps()
                        deadline=time.monotonic()+4
                        while True:
                            reply=shell("am","broadcast","--receiver-registered-only","-a",pkg+".CHECK_USB","-p",pkg,"--ei","port",viewer)
                            if 'result=26' in reply:break
                            if time.monotonic()>deadline:raise AssertionError("USB first frame not confirmed")
                            time.sleep(.15)
                        (result_path/"first-frame.png").write_bytes(subprocess.check_output(prefix+["exec-out","screencap","-p"],timeout=5))
                        shell("input","swipe",int(w*.52),int(h*.75),int(w*.52),int(h*.25),1750)
                        shell("input","tap",int(w*.3),int(h*.4))
                        # A second computer's USB request cannot steal a live session.
                        shell("am","start","-W","-n",pkg+"/.DisplayActivity","--ei","port",20483)
                        assert 'result=28,' in caps()
                    except Exception as exc:errors.append("control check: "+repr(exc))
                read_thread=threading.Thread(target=receive,daemon=True);read_thread.start()
                control_thread=threading.Thread(target=contacts,daemon=True);control_thread.start()
                start=time.monotonic()
                for index in range(7*rate):
                    target=start+index/rate
                    time.sleep(max(0,target-time.monotonic()))
                    while responses:
                        msg=responses.pop(0)
                        sock.sendall(struct.pack(">BI",0x85,len(msg))+msg)
                    frame=frames[index%len(frames)]
                    sock.sendall(frame[:6]+struct.pack(">Q",round(target*1_000_000))+frame[14:])
                control_thread.join(4)
                sock.sendall(struct.pack(">BI",0x86,0))
                try:sock.shutdown(socket.SHUT_WR)
                except OSError:pass
                read_thread.join(2)
                results=dict(api=api,mode=mode,width=w,height=h,dpi=dpi,rate=rate,relay=args.relay,
                             reports=samples,touchPackets=counts[3],errors=errors)
                (result_path/"summary.json").write_text(json.dumps(results,indent=2))
                print(json.dumps(results),flush=True)
                assert not errors and not control_thread.is_alive()
                assert counts[3]>=3 and len(samples)>=2
                assert any(p[3]>=300 and p[4]>0 for p in samples)
                idle_deadline=time.monotonic()+3
                while 'result=27,' not in caps():
                    assert time.monotonic()<idle_deadline, "USB did not exit after clean goodbye"
                    time.sleep(.15)
                print("PASS real VideoToolbox → AVD MediaCodec, first frame, contacts, presentation and concurrent USB refusal")
        finally:
            adb("reverse","--remove",remote)
            if relay is not None:
                try:relay.wait(9)
                except subprocess.TimeoutExpired:relay.terminate()
                for line in relay.stdout:
                    if line.startswith(("CONNECTED ","VIDEO ","END ","stream ended","UNHANDLED ")):
                        print(line.strip())
if __name__=="__main__":simulate()
