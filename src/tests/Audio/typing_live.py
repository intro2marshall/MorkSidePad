"""Guarded real-device trial with a background sound while a Pad field stays focused."""
import os,sys,time,argparse
from pathlib import Path
sys.dont_write_bytecode=True
import focus_live as tone
sys.path.insert(0,str(Path('src/tests/Keyboard/Mobile').resolve()))
import device as touch

def test(link):
    assert __debug__ and link in ('usb','wifi')
    touch.check()
    assert '声音跟随屏幕焦点' in tone.panel() and '已连接' in tone.panel()
    assert tone.run('defaults','read','local.padside.xiaomi6pro','sound.followPad')=='1'
    assert 'speakers ready: true single built-in stream: true existing output: false' in tone.run(tone.code/'speaker-check')
    assert tone.tracks()==0 and tone.tunnels()[0]==0
    if link=='usb':assert tone.tunnels()[1]==1
    else:assert tone.tunnels()[1:]==(0,0)
    expected='平板播放 · '+('USB' if link=='usb' else 'Wi-Fi')
    with tone.probe('--signal','PLAY') as signal:
        def active(call):
            assert 'focus=A' in call('status') and not touch.v.ime()
            assert call('board').startswith("BOARD ")
            start=time.monotonic()
            while time.monotonic()-start<4:
                if expected in tone.panel() and tone.tracks()==1 and tone.tunnels()[0]==int(link=='usb'):
                    assert 'engine=true builtin=true' in signal('status')
                    print("PASS",link,"background audio routed while a candidate is pending, one active track")
                    return
                time.sleep(.12)
            raise AssertionError('Pad audio did not follow the input window')
        touch.trial('selection',proof=active)
    start=time.monotonic()
    while time.monotonic()-start<6 and (tone.tracks()!=0 or tone.tunnels()[0]!=0):time.sleep(.2)
    assert tone.tracks()==0 and tone.tunnels()[0]==0
    print('PASS',link,'input fixture and background output closed together')

if __name__=='__main__':
    p=argparse.ArgumentParser()
    p.add_argument('link',choices=['usb','wifi'])
    p.add_argument('--confirmed',action='store_true',required=True)
    test(p.parse_args().link)
