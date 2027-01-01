"""Generate a touch-only Bluetooth HID descriptor for the two PadSide peers."""
from pathlib import Path
ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT/'src/tablet/res/raw/padside_touch.bin'

def digitizer():
    data=bytearray()
    def put(*b): data.extend(b)
    # Android 15 uses 8-bit lengths inside the HID descriptor SDP list.
    # The child sequence length = descriptor length + 4. Keep the entire
    # attribute payload at or below 255 as well (descriptor + 6).
    put(0x05,0x0d,0x09,0x04,0xa1,0x01,0x85,0x21)
    put(0x15,0,0x25,1,0x75,1,0x95,4)
    for _ in range(5):
        # One absolute finger per collection. Globals are restored between
        # slots. The panel extent comes from the display bound on the Mac.
        put(0x09,0x22,0xa1,0x02,0xa4)
        put(0x09,0x42,0x09,0x32,0x09,0x47,0x09,0x34,0x81,2,0x81,3)
        put(0x09,0x51,0x25,5,0x75,8,0x95,1,0x81,2)
        put(0x05,1,0x26,0xff,0x7f,0x75,16,0x95,2,0x09,0x30,0x09,0x31,0x81,2)
        put(0xb4,0xc0)
    put(0x09,0x54,0x25,5,0x75,8,0x95,1,0x81,2,0xc0)
    if len(data)+6>255: raise ValueError("Android HID SDP length")
    return bytes(data)

if __name__=='__main__':
    import sys
    if '--verify' in sys.argv:assert OUT.read_bytes()==digitizer()
    else:OUT.write_bytes(digitizer())
    print('HID Digitizer / Touch Screen, 5 fingers,',len(digitizer()),'descriptor bytes')
