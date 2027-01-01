"""Parse our short HID items independently. Fail on extra outputs, reports or usages."""
from pathlib import Path
import re
import subprocess

root = Path(__file__).resolve().parents[3]
data = (root / 'src/tablet/res/raw/padside_touch.bin').read_bytes()
assert len(data)==247
# AOSP android15-release stack/hid/hidd_api.cc writes the child sequence
# length and octet-string length into one byte each.
sdp=bytes([0x35,len(data)+4,0x08,0x22,0x25,len(data)])+data
assert len(sdp)<=255 and len(sdp)==sdp[1]+2 and len(sdp[6:])==sdp[5]
sdk = Path(subprocess.check_output(['xcrun','--show-sdk-path'], text=True).strip())
table = (sdk/'System/Library/Frameworks/IOKit.framework/Headers/hid/IOHIDUsageTables.h').read_text(encoding="latin1")
def usage(name):
    return int(re.search(r'kHIDUsage_Dig_'+name+r'\s*=\s*(0x[\da-fA-F]+)',table).group(1),16)
values = {}
stack, local, collections, items = [], [], [], []
i = finger = 0
while i<len(data):
    key=data[i];i+=1
    assert key!=254
    length=(0,1,2,4)[key&3]
    assert i+length<=len(data)
    v=int.from_bytes(data[i:i+length],'little');i+=length
    kind,tag=(key>>2)&3,key>>4
    if kind==1:
        if tag==10:stack.append(values.copy())
        elif tag==11:values=stack.pop()
        else:values[tag]=v
    elif kind==2:
        assert tag==0
        local.append((values[0],v))
    else:
        assert kind==0
        if tag==10:
            if not collections:
                assert local==[(13,usage('TouchScreen'))] and v==1 and not items
            else:
                assert len(collections)==1 and local==[(13,usage('Finger'))] and v==2
                finger+=1
            collections.append(local[0])
        elif tag==12:collections.pop()
        else:
            assert collections and tag in (8,11)
            items.append((tag,values.copy(),local,v,len(collections)))
        local=[]
assert not collections and not stack and not local and finger==5 and len(items)==21
def check(idx,report,bits,count,maximum,usages,flags=2):
    tag,g,local,mode,depth=items[idx]
    assert (tag,g[8],g[7],g[9],g[1],g[2],mode)==(8,report,bits,count,0,maximum,flags)
    assert local==usages and depth==(1 if idx>=20 else 2)
for n in range(0,20,4):
    check(n,33,1,4,1,[(13,usage(s)) for s in ('TipSwitch','InRange','TouchValid','Untouch')])
    check(n+1,33,1,4,1,[],flags=3)
    check(n+2,33,8,1,5,[(13,usage('ContactIdentifier'))])
    check(n+3,33,16,2,32767,[(1,48),(1,49)])
check(20,33,8,1,5,[(13,usage('ContactCount'))])
assert sum(g[7]*g[9] for tag,g,*_ in items if tag==8)==31*8
print('PASS Android SDP 253 bytes, Apple SDK usages, 5 finger collections, 31-byte input, no other input/output or feature')
