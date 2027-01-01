"""MorkSidePad 3 guarded on-device trial. Requires the owner to make the Pad available.
Only tap our disposable fixture or the Mac panel visibly covering it."""
from pathlib import Path
import argparse,subprocess as sp,sys,time
sys.dont_write_bytecode=True
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import live as v
adb=v.adb

def board(call,want=True,limit=2):
    start=time.monotonic()
    while time.monotonic()-start<limit:
        state=call('board')
        if (state.startswith('BOARD '))==want:
            if want:
                _,top,h=state.split()
                assert abs(int(top)-345)<=2 and abs(int(h)-375)<=2,state
            return round((time.monotonic()-start)*1000)
        time.sleep(.012)
    print('FAIL panel expected',want,'state',call('status'),call('board'),'android-ime',v.ime())
    raise RuntimeError('panel timeout')
def open_a(call):
    t=time.monotonic()
    v.touch(call)
    returned=time.monotonic()
    dt=board(call)
    info=call('status')
    assert 'focus=A' in info and 'empty=true' in info and 'secondEmpty=true' in info,info
    assert not v.ime()
    print('PASS Mac panel',call('board'),'input command ms',round((returned-t)*1000),'first seen after return ms',dt,'IME hidden')
    time.sleep(.19)
def key(call,name):
    # Xiaomi 2880x1800, normal split keyboard. Coordinates are normalized
    # AppKit grid centers, checked by LiveProbe before each real tap.
    centers={'n':(874,590),'i':(914.5,450),'h':(793,520),'a':(116,520),'o':(995.5,450),
             'first':(75,389),'lang':(918,660),'cancel':(1080,380),'left':(923,380),'right':(990,380),'erase':(1056,590),'space':(772,660)}
    x,y=(round(c*2.5) for c in centers[name])
    state=call('status')
    present=call('board')
    if 'focus=A' not in state or not present.startswith("BOARD "):
        print("Rejected key after panel change",name,state,present)
        raise RuntimeError("no verified panel")
    result=call(f'at {x} {y}')
    if result!='KEY':print("Contact no longer safe",name,result)
    assert result=='KEY'
    print("key",name,"ready",present)
    v.inject(call,f'touchscreen tap {x} {y}')
    time.sleep(.115)

def trial(action,proof=None):
    with v.panel() as call:
        print('fixture ready',call('status'))
        if action=='guards':
            assert call('macClick')=='OK'
            time.sleep(.8)
            assert 'focus=A' in call('status') and call('board')=='NONE' and not v.ime()
            print('PASS mouse focused without keyboard')
            assert call('clear')=='OK'
            for field in ['neutral','secure']:
                v.touch(call,field)
                time.sleep(.8)
                assert call("board")=='NONE' and not v.ime()
                print('PASS no keyboard for',field)
                assert call('clear')=='OK'
            return
        open_a(call)
        if action=='open':
            key(call,'cancel')
        if action in ('direct','selection','cancel'):
            for c in 'nihao':key(call,c)
            time.sleep(.23)
            assert 'empty=true' in call('status') and not v.ime()
            if proof:proof(call)
            if action in ('direct','selection'):
                def verify(expected):
                    start=time.monotonic()
                    while call('expect '+expected)!='MATCH':
                        if time.monotonic()-start>1:raise AssertionError('unexpected text in disposable editor')
                        time.sleep(.025)
                    assert call('board').startswith('BOARD ') and not v.ime()
                key(call,'first')
                verify('你好')
                print('PASS selected candidate committed directly and keyboard remained visible')
                if action=='selection':
                    assert call('selectFirst')=='OK'
                    for c in ('lang','a'):key(call,c)
                    verify('a好')
                    key(call,'space')
                    verify('a 好')
                    key(call,'erase')
                    verify('a好')
                    key(call,'lang')
                    key(call,'n')
                    key(call,'cancel')
                    board(call,False)
                    time.sleep(.25)
                    assert call('expect a好')=='MATCH' and not v.ime()
                    print('PASS replace only selection, edit in middle, hide drops unfinished spelling only')
                    return
                for c in ('lang','a','h'):key(call,c)
                verify('你好ah')
                for c in ('left','erase'):key(call,c)
                verify('你好h')
                for c in ('right','erase'):key(call,c)
                verify('你好')
                print('PASS direct English, left, backspace, right, backspace')
                key(call,'lang')
                for c in 'nihao':key(call,c)
                key(call,'space')
                verify('你好你好')
                print('PASS space confirms another candidate without a separate submission')
            key(call,'cancel')
        if action=='mouse':
            key(call,'n')
            assert call('mouse')=='OK'
        if action=='change':
            key(call,'n')
            assert call('selectB')=='OK'
        close=board(call,False)
        time.sleep(.32)
        info=call('status')
        print('closed ms',close,info)
        assert 'secondEmpty=true' in info and not v.ime()
        if action!='change':assert 'focus=A' in info,info
        if action=='direct':assert call('expect 你好你好')=='MATCH'
        else:assert 'empty=true' in info
        print('PASS',action)
def repeat_trial():
    """Use the same two empty fields so process restarts cannot mask focus errors."""
    with v.panel() as call:
        for i,action in enumerate(('cancel','cancel','change','mouse')):
            if i:
                assert call('clear')=='OK'
                time.sleep(.17)
            print('round',i+1,action)
            open_a(call)
            if i==1:
                time.sleep(2.85)
                assert call('board').startswith('BOARD ')
                print('PASS sustained visible across lease renewals')
            key(call,'n')
            if action=='cancel':
                key(call,'cancel')
            elif action=='change':assert call('selectB')=='OK'
            else:assert call("mouse")=="OK"
            closed=board(call,False)
            time.sleep(.23)
            state=call('status')
            print('closed ms',closed,state)
            assert ('focus=B' if action=='change' else 'focus=A') in state
            assert 'empty=true' in state and 'secondEmpty=true' in state and not v.ime()
            print('PASS',action,'without duplicate desktop contact or stray input')

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--confirmed',action='store_true',required=True)
    parser.add_argument('actions',nargs='+',choices=['open','direct','selection','cancel','change','mouse','guards','repeat'])
    args=parser.parse_args()
    for action in args.actions:
        if action=='repeat':repeat_trial()
        else:trial(action)
