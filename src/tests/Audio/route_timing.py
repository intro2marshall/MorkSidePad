"""Show only padside timing counters for a short, local, manual trial."""
import argparse
import os
import re
import select
import subprocess
import time

PREDICATE = 'subsystem=="local.padside.audio" AND category=="timing" AND process=="PadSide"'
# Only allow the three known numeric/boolean records, even if the app adds
# other log messages to this category later.
BOOL = r"(?:true|false|0|1)"
MS = r"[0-9]{1,7}"
PHASE = r"(?:preflight|signal|receiver|silent-ack|tap-arm|tap-mute|tap-switch|tap-stall|tap-format|output-change|quiet|delivery|playing)"
TIMING = re.compile(
    rf"(?<!\w)(?:"
    rf"start wifi={BOOL} signal={MS} receiver={MS} silence={MS} total={MS}(?: gate={BOOL})?"
    rf"|restore wifi={BOOL} ack={BOOL} wait={MS} hal={MS} total={MS} stage={PHASE}"
    rf"|startup failed wifi={BOOL} stage={PHASE} ms={MS}"
    rf")\s*$"
)


def observe(seconds):
    cmd = ["/usr/bin/log", "stream", "--style", "compact", "--level", "debug",
           "--predicate", PREDICATE]
    count = 0
    start = time.monotonic()
    pending = b""
    with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL) as stream:
        try:
            while time.monotonic() - start < seconds and stream.poll() is None:
                if not select.select([stream.stdout], [], [], 0.3)[0]:
                    continue
                data = os.read(stream.stdout.fileno(), 32768)
                if not data:
                    break
                lines = (pending + data).split(b"\n")
                pending = lines.pop()[-2048:]
                for row in lines:
                    match = TIMING.search(row.decode(errors="replace"))
                    if match:
                        print(round(time.monotonic() - start, 3), match.group().strip(), flush=True)
                        count += 1
        finally:
            if stream.poll() is None:
                stream.terminate()
            try:
                stream.wait(timeout=4)
            except subprocess.TimeoutExpired:
                stream.kill()
                stream.wait()
            print("Timing samples", count)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("seconds", type=int, nargs="?", default=45)
    args = parser.parse_args()
    if not 1 <= args.seconds <= 240:
        parser.error("Duration must be between 1 and 240 seconds")
    observe(args.seconds)
