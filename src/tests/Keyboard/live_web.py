"""Optional device test with an isolated local Electron editor. No full browser,
user profile, network requests or clipboard. The test runtime is never shipped.
For --verified-split-ime verify the specific Xiaomi keyboard layout first.
"""
import argparse
import json
from contextlib import contextmanager
from pathlib import Path
import select
import subprocess as sp
import tempfile
import time

from live import FOCUS, adb, button, device, ime, pinyin, wait_ime

NAMES = ['find', 'note', 'chat', 'reader', 'protected']
HERE = Path(__file__).resolve().parent


@contextmanager
def renderer(runtime):
    if not __debug__:
        raise RuntimeError('Assertions required')
    device()
    assert not ime()
    runtime = runtime.resolve(strict=True)
    assert runtime.name == "Electron" and runtime.parent.name == "MacOS"
    with tempfile.TemporaryDirectory(prefix='padside-test-') as d:
        panel = Path(d) / 'panel'
        sp.run(['swiftc', HERE / 'PanelID.swift', '-o', panel], check=True)
        screen = sp.check_output([panel], text=True, timeout=4).strip()
        assert screen.isdigit()
        proc = sp.Popen([runtime, HERE / 'Renderer.cjs', Path(d) / 'profile', screen],
                        stdin=sp.PIPE, stdout=sp.PIPE, text=True)

        def ask(operation):
            if operation is not None:
                print(operation, file=proc.stdin, flush=True)
            while True:
                assert select.select([proc.stdout], [], [], 5)[0]
                line = proc.stdout.readline()
                assert line
                if line.startswith('TEST '):
                    return json.loads(line[5:])
        try:
            assert ask(None) == ['ready', proc.pid]
            time.sleep(.6)
            yield ask
        finally:
            proc.stdin.close()
            try:
                proc.wait(3)
            except sp.TimeoutExpired:
                proc.terminate()
                proc.wait(3)


def check(ask, name, insert):
    index = NAMES.index(name)
    same, focused, positions = ask('positions')
    assert same and focused
    x, y = positions[index]
    assert 200 < x < 2680 and 100 < y < 1630
    assert not ime() and ask('status')[:2] == [True, True]
    assert adb('shell', 'if ' + FOCUS + f'; then input touchscreen tap {x} {y} && echo OK; fi') == 'OK'
    deadline = time.monotonic() + 3
    while True:
        state = ask('status')
        assert state[:2] == [True, True]
        if state[2] == name:
            break
        assert time.monotonic() < deadline
        time.sleep(.07)
    if index >= 3:
        time.sleep(1.1)
        assert not ime() and ask('status')[4] == 0
        print('PASS', name, 'focused, keyboard stays closed')
        return
    wait_ime(True)
    time.sleep(.29)

    def call(cmd):
        assert cmd == 'status'
        v = ask('status')
        assert v[:3] == [True, True, name] and v[3] == ['empty'] * 3 and v[4] == 0
        return 'STATUS focus=A empty=true'

    call('status')
    if insert:
        pinyin(call)
        button(call, '插入')
        wait_ime(False)
        time.sleep(.36)
        result = ask('status')
        expected = ['empty'] * 3
        expected[index] = 'match'
        assert result[:3] == [True, True, name] and result[3:] == [expected, 1]
        print('PASS', name, 'one Chinese commit, other two fields empty')
    else:
        button(call, '取消')
        wait_ime(False)
        print('PASS', name, 'IME and cancel')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime', required=True, type=Path)
    parser.add_argument('--verified-split-ime', action='store_true')
    args = parser.parse_args()
    with renderer(args.runtime) as ask:
        for name in NAMES:
            if name != NAMES[0]:
                ask('clear')
            check(ask, name, args.verified_split_ime)
