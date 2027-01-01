#!/usr/bin/env python3
"""Two disposable Android emulators, one unmodified receiver APK and two in-memory peers.

The only test control transport on the Mac is a dedicated localhost ADB server.
The test client runs inside the second guest. It connects only to the first
guest's validated virtual Wi-Fi address. No discovery, port sweep or port forwarding.
"""
import argparse
import hashlib
import ipaddress
import os
from pathlib import Path
import re
import secrets
import select
import shlex
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
from contextlib import contextmanager

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path.insert(0, str(HERE))
import isolated_lab as lab
PACKAGE = "local.padside.touch"
ACTIVITY = PACKAGE + "/.HomeActivity"
COMMAND = PACKAGE + ".AvdLanPeer"


class Failure(Exception):
    pass


def require(condition, reason):
    if not condition:
        raise Failure(reason)


def run(argv, label, timeout=25, env=None):
    # No command, transcript, hierarchy or child output is ever logged.
    try:
        result = subprocess.run(list(map(str, argv)), timeout=timeout, env=env,
                                stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                stderr=subprocess.DEVNULL, check=False)
    except (OSError, subprocess.TimeoutExpired):
        raise Failure(label + " failed to run or timed out") from None
    require(result.returncode == 0, label + " returned an error")
    return result.stdout.decode("utf-8", errors="replace").strip()


def build_peer(args, staging):
    sdk = args.android_home.resolve()
    build = sdk / "build-tools" / args.build_tools
    jar = sdk / "platforms" / ("android-" + str(args.platform)) / "android.jar"
    tools = args.java_home.resolve() / "bin"
    require((build / "lib/d8.jar").is_file() and jar.is_file(), "missing Android SDK platform or D8")
    if args.run:
        require(args.apk.is_file() and not args.apk.is_symlink() and args.apk.name.endswith("-dev.apk"),
                "an original development receiver APK is required")
        metadata = run([build / "aapt2", "dump", "badging", args.apk], "APK metadata")
        require("package: name='" + PACKAGE + "'" in metadata and "versionCode='300'" in metadata,
                "expected the unmodified MorkSidePad 3.0.0 receiver package")
    classes = staging / "classes"
    classes.mkdir()
    package = ROOT / "src/tablet"
    run([tools / "javac", "--release", "8", "-encoding", "UTF-8", "-d", classes,
         HERE / "AvdLanPeer.java", HERE / "VideoCard.java",
         package / "LanProtocol.java", package / "LanPairProtocol.java",
         package / "LanPairHosts.java"], "compile emulator-only client", timeout=60)
    dex = staging / "peer.jar"
    run([tools / "java", "-cp", build / "lib/d8.jar", "com.android.tools.r8.D8",
         "--min-api", "31", "--lib", jar, "--output", dex, *sorted(classes.rglob("*.class"))],
        "prepare emulator-only DEX", timeout=90)
    require(dex.is_file() and dex.stat().st_size > 0, "empty peer DEX")
    # Keep the JVM-only boundary tests out of peer.jar.
    run([tools / "javac", "--release", "17", "-encoding", "UTF-8", "-cp", classes,
         "-d", classes, HERE / "PeerEnvelopeCheck.java"], "compile message framing checks", timeout=60)
    card = []
    if args.video_card:
        # Accept only the repository's existing synthetic compatibility fixture.
        path = ROOT / "build/compatibility" / ("api" + str(args.receiver_api) + "-avc") / "pattern.bin"
        require(path.is_file() and path.resolve() == path and 0 < path.stat().st_size <= 2_000_000,
                "generate the AVC compatibility test card for this receiver API")
        args.card = staging / "pattern.bin"
        args.card.write_bytes(path.read_bytes())
        card = [args.card]
    run([tools / "java", "-cp", classes, PACKAGE + ".PeerEnvelopeCheck", *card],
        "in-memory client and receiver message exchange", timeout=20)
    print("PASS Java peer and production pairing, confirmation, PING and host selection over memory pipes",
          flush=True)
    return dex


def valid_guest(ip):
    try:
        address = ipaddress.IPv4Address(ip)
        return (str(address) == ip and address in ipaddress.IPv4Network("10.0.2.0/24")
                and 16 <= address.packed[-1] <= 254)
    except ValueError:
        return False


def valid_serial(serial):
    return (re.fullmatch(r"emulator-[0-9]{4}", serial or "") is not None and
            int(serial[9:]) in range(5554, 5683, 2))


def validate_route(text, source, target):
    require(valid_guest(source) and valid_guest(target) and source != target,
            "two distinct emulator Wi-Fi addresses required")
    route = text.splitlines()[0].split() if text else []
    require(route and route[0] == target and "via" not in route and
            route.count("dev") == route.count("src") == 1 and
            route[route.index("dev") + 1:route.index("dev") + 2] == ["wlan0"] and
            route[route.index("src") + 1:route.index("src") + 2] == [source],
            "no direct guest-to-guest route over virtual wlan0")


class Guest:
    def __init__(self, args, serial):
        self.env = args.env
        self.workers = args.workers
        allowed = {"emulator-" + str(port): (str(api), name)
                   for api, name, port in lab.guests(args.receiver_api)}
        require(valid_serial(serial) and serial in allowed and args.server == lab.SERVER,
                "refusing an unreserved serial or server")
        self.adb = [args.emulator_sdk.resolve() / "platform-tools/adb", "-H", "127.0.0.1",
                    "-P", str(args.server), "-s", serial]
        require(self.shell("getprop", "ro.kernel.qemu") == "1", "target is not an emulator")
        self.api = self.shell("getprop", "ro.build.version.sdk")
        self.avd = self.name()
        require(allowed[serial] == (self.api, self.avd), "not the expected dedicated MSP AVD")
        require(self.shell("getprop", "sys.boot_completed") == "1", "test emulator not fully booted")
        self.address = self.wifi(starting=True)

    def call(self, *args, timeout=20):
        require(len(self.workers) == lab.WORKER_COUNT and
                all(worker.poll() is None for worker in self.workers), "dedicated lab process lost")
        return run(self.adb + list(args), "dedicated emulator operation", timeout=timeout, env=self.env)

    def shell(self, *words):
        return self.call("shell", shlex.join(words))

    def name(self):
        return (self.shell("getprop", "ro.boot.qemu.avd_name") or
                self.shell("getprop", "ro.kernel.qemu.avd_name"))

    def wifi(self, starting=False):
        deadline = time.monotonic() + (12 if starting else 0)
        while True:
            text = self.shell("ip", "-4", "-o", "address", "show", "dev", "wlan0")
            addresses = re.findall(r"\binet ([0-9.]+)/(\d+)\b", text)
            if addresses or time.monotonic() >= deadline:
                break
            time.sleep(.5)
        hint = " on test guest API " + self.api
        require(addresses, "virtual wlan0 has no IPv4 address" + hint)
        require(len(addresses) == 1, "ambiguous wlan0" + hint)
        ip, mask = addresses[0]
        require(mask == "24", "unexpected virtual WLAN prefix length" + hint)
        require(valid_guest(ip), "address outside the reserved emulator Wi-Fi range" + hint)
        return ip

    def unchanged(self):
        require(self.shell("getprop", "ro.kernel.qemu") == "1" and self.name() == self.avd,
                "emulator identity changed")

    def route_to(self, other):
        self.unchanged()
        require(self.wifi() == self.address, "virtual Wi-Fi address changed")
        validate_route(self.shell("ip", "-4", "route", "get", other.address),
                       self.address, other.address)

    def matches(self, digest):
        self.unchanged()
        info = self.shell("pm", "path", PACKAGE)
        require(re.fullmatch(r"package:/data/app/[^\s]+/base\.apk", info),
                "receiver package has no unique base APK")
        receipt = self.shell("sha256sum", info[8:])
        return receipt.split(" ", 1)[0] == digest


@contextmanager
def installed(guest, apk):
    guest.unchanged()
    # Refuse an existing installation, even one with retained data, and never use -r.
    require(not guest.shell("pm", "list", "packages", "-u", PACKAGE),
            "receiver already installed or retained data present, use a fresh MSP AVD")
    digest = hashlib.sha256(apk.read_bytes()).hexdigest()
    require("Success" in guest.call("install", apk, timeout=100), "fresh APK installation failed")
    try:
        require(guest.matches(digest), "installed APK differs from the original")
        yield
    finally:
        require(guest.matches(digest), "receiver identity changed, leaving package untouched")
        require("Success" in guest.call("uninstall", PACKAGE, timeout=60),
                "could not remove this test's newly installed package")


class Peer:
    def __init__(self, process):
        self.process = process
        self.pending = b""
        hello = self.read(15)
        require(re.fullmatch(r"READY [0-9A-F]{6} [0-9A-F]{6}", hello), "peer did not initialize")
        self.ids = dict(zip("AB", hello.split()[1:]))
        require(self.ids["A"] != self.ids["B"], "collision between test labels")

    def read(self, timeout=12):
        deadline = time.monotonic() + timeout
        stream = self.process.stdout
        while b"\n" not in self.pending:
            remaining = deadline - time.monotonic()
            require(remaining > 0 and select.select([stream], [], [], remaining)[0],
                    "peer did not reply in time")
            block = os.read(stream.fileno(), 1024)
            require(block and len(self.pending) + len(block) <= 1024, "peer process ended or output invalid")
            self.pending += block
        first, self.pending = self.pending.split(b"\n", 1)
        value = first.decode("ascii").strip()
        if re.fullmatch(r"FAILED (init|route|tcp|tls|challenge|invite|compare|decision|ping|command|video|hello|render)"
                        r"(_timeout|_socket)?", value):
            raise Failure("emulator peer failed in " + value.split()[1])
        return value

    def ask(self, command, timeout=12):
        self.process.stdin.write((command + "\n").encode("ascii"))
        self.process.stdin.flush()
        return self.read(timeout)

    def selected(self, selected):
        other = "B" if selected == "A" else "A"
        # Bracket the unselected host's refusal with two authenticated PONGs.
        # A listener outage or timeout is never counted as a rejection.
        for client, expected in [(selected, "PONG"), (other, "DENIED"), (selected, "PONG")]:
            until = time.monotonic() + 8
            while True:
                value = self.ask("PING " + client)
                if value != "NOT_LISTENING" or time.monotonic() >= until:
                    break
                time.sleep(.25)
            require(value == expected, "selected/unselected host authentication mismatch")

    def video(self, selected):
        reply = self.ask("VIDEO " + selected, timeout=22)
        report = re.fullmatch(r"RENDERED (\d+) (\d+) (\d+)", reply)
        require(report, "missing rendered frame confirmation")
        rate, elapsed, rendered = map(int, report.groups())
        require(30 <= rate <= 60 and 1000 <= elapsed <= 5000 and rendered > 0,
                "invalid presentation telemetry")
        print("PASS paired TLS video, 1920x1200 AVC negotiated", rate,
              "Hz, first-frame ACK and", rendered, "render callbacks in", elapsed, "ms", flush=True)


@contextmanager
def test_peer(guest, receiver, dex, card=None):
    guest.route_to(receiver)
    directory = "/data/local/tmp/mork-peer-" + secrets.token_hex(9)
    remote = directory + "/peer.jar"
    fixture = directory + "/pattern.bin"
    guest.shell("mkdir", "-m", "700", directory)
    process = None
    try:
        guest.call("push", dex, remote)
        guest.shell("chmod", "400", remote)
        if card:
            guest.call("push", card, fixture)
            guest.shell("chmod", "400", fixture)
        # A pipe transports test commands only. All TLS bytes go over guest Wi-Fi.
        cmd = "CLASSPATH=" + remote + " " + shlex.join(
            ["app_process", "/", COMMAND, guest.address, receiver.address] + ([fixture] if card else []))
        process = subprocess.Popen(guest.adb + ["shell", "-T", cmd], env=guest.env,
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.DEVNULL, bufsize=0)
        yield Peer(process)
    finally:
        if process is not None:
            try:
                process.stdin.close()
                process.wait(timeout=4)
            except (OSError, subprocess.TimeoutExpired):
                process.terminate()
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait(timeout=2)
            process.stdout.close()
        guest.unchanged()
        if card:
            guest.shell("rm", "-f", fixture)
        guest.shell("rm", "-f", remote)
        guest.shell("rmdir", directory)


def elements(tree):
    return [node for node in tree.iter("node") if node.get("package") == PACKAGE]


def labels(tree):
    return [node.get(key, "") for node in elements(tree) for key in ("text", "content-desc")]


def button(tree, label):
    # Some Android versions expose both row text and the clickable parent's
    # content description. Never tap non-clickable labels or system overlays.
    candidates = []
    for node in elements(tree):
        if node.get("enabled") != "true" or node.get("clickable") != "true":
            continue
        value = node.get("content-desc") or node.get("text", "")
        if value == label or value.startswith(label + "。"):
            candidates.append(node)
    if not candidates:
        return None
    require(len(candidates) == 1, "ambiguous foreground action")
    bounds = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", candidates[0].get("bounds", ""))
    require(bounds, "action missing visible bounds")
    left, top, right, bottom = map(int, bounds.groups())
    require(left < right <= 8192 and top < bottom <= 8192, "empty or invalid control bounds")
    return (left + right) // 2, (top + bottom) // 2


def one_match(tree, regex):
    found = [s for s in labels(tree) if re.fullmatch(regex, s)]
    require(len(found) <= 1, "ambiguous pairing prompt")
    return found[0] if found else None


class ReceiverUI:
    def __init__(self, guest):
        self.guest = guest

    def launch(self):
        self.guest.unchanged()
        result = self.guest.shell("am", "start", "-W", "-n", ACTIVITY)
        require("Status: ok" in result, "receiver failed to launch")

    def restart(self):
        self.guest.unchanged()
        self.guest.shell("am", "force-stop", PACKAGE)
        self.launch()

    def focused(self):
        # Filter inside this disposable guest. No information about other apps
        # is returned to the runner.
        check = "dumpsys window | grep -m 1 'mCurrentFocus=' | grep -F '" + PACKAGE + "/' | wc -l"
        return self.guest.call("shell", check) == "1"

    def wait(self, condition, reason, seconds=19):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            if self.focused():
                # Read only accessibility nodes into memory. No screenshot,
                # clipboard, UI XML file or fallback tap at fixed coordinates.
                xml = self.guest.call("shell", "-tt", "uiautomator dump /dev/tty", timeout=12)
                start, end = xml.find("<hierarchy"), xml.rfind("</hierarchy>")
                if 0 <= start < end:
                    try:
                        hierarchy = ET.fromstring(xml[start:end + len("</hierarchy>")])
                    except ET.ParseError:
                        hierarchy = None
                    if hierarchy is not None and condition(hierarchy):
                        return hierarchy
            time.sleep(.22)
        raise Failure(reason)

    def tap(self, tree, label):
        coord = button(tree, label)
        require(coord is not None and self.focused(), "action lost receiver focus")
        self.guest.shell("input", "tap", str(coord[0]), str(coord[1]))

    def choose(self, label):
        screen = self.wait(lambda t: button(t, label) is not None, "receiver action unavailable")
        self.tap(screen, label)

    def hosts(self, peer, selected, both):
        names = {"A": "MacBook Air · " + peer.ids["A"], "B": "Mac mini · " + peer.ids["B"]}
        listed = {names["A"], names["B"]} if both else {names["A"]}

        def displayed(tree):
            values = labels(tree)
            found = [v[3:] for v in values if v.startswith("连接 ") and " · " in v]
            # The selected computer is sorted first and labelled in the list.
            return (len(found) == len(listed) and set(found) == listed and found[0] == names[selected] and
                    sum(v.startswith("已选择") for v in values) == 1 and "选择电脑" in values and
                    button(tree, "连接 " + names[selected]) is not None and
                    not any("两台设备上的四组字符" in value for value in values))
        self.wait(displayed, "remembered computer list is incorrect or inaccessible")

    def pair(self, helper, peer, client, allow):
        helper.route_to(self.guest)
        self.choose("添加电脑")
        self.choose("无线配对")
        address = re.escape(self.guest.address) + r":[0-9]{4,5}"
        screen = self.wait(lambda t: one_match(t, address),
                           "invitation unavailable on virtual Wi-Fi or protected UI inaccessible")
        port = int(one_match(screen, address).split(":")[1])
        require(1024 < port <= 65535, "invalid invitation endpoint")
        require(peer.ask("PAIR " + client + " " + str(port)) == "COMPARE", "comparison not ready")
        title = "与 Mac · " + peer.ids[client] + " 配对"
        groups = r"[A-F0-9]{4}( [A-F0-9]{4}){3}"
        choice = "一致，确认配对" if allow else "取消"
        def exact_prompt(tree):
            return labels(tree).count(title) == 1 and one_match(tree, groups) and button(tree, choice)
        approval = self.wait(exact_prompt, "comparison unavailable, no approval attempted")
        value = one_match(approval, groups)
        require(peer.ask(("ALLOW " if allow else "DECLINE ") + value.replace(" ", "")) == "PROVED",
                "comparison did not match")
        # The previous action can become stale while the peer checks the transcript.
        current = self.wait(lambda t: exact_prompt(t) and one_match(t, groups) == value,
                            "comparison changed or no longer visible")
        self.tap(current, choice)
        expected = "PAIRED" if allow else "DECLINED"
        require(peer.read(15) == expected, "pairing outcome did not match the decision")

    def select(self, peer, which):
        name = "MacBook Air" if which == "A" else "Mac mini"
        self.choose("连接 " + name + " · " + peer.ids[which])
        self.wait(lambda t: button(t, "返回设备首页") is not None, "selection did not enter waiting mode")
        peer.selected(which)


def exercise(args, dex):
    require(valid_serial(args.receiver) and valid_serial(args.peer) and args.receiver != args.peer,
            "specify two different emulator serials")
    receiving, helper = Guest(args, args.receiver), Guest(args, args.peer)
    require(receiving.avd != helper.avd, "use separate disposable AVD images")
    receiving.route_to(helper)
    helper.route_to(receiving)
    print("PASS two prepared emulator guests with distinct, directly routed Wi-Fi addresses", flush=True)
    with installed(receiving, args.apk), test_peer(helper, receiving, dex, getattr(args, "card", None)) as peer:
        receiver = ReceiverUI(receiving)
        receiver.launch()
        receiver.wait(lambda t: "连接第一台电脑" in labels(t), "receiver not fresh or initial system overlay present")
        receiver.pair(helper, peer, "A", True)
        receiver.hosts(peer, "A", False)
        peer.selected("A")
        print("PASS first pairing A, pinned TLS 1.3 and Mac B rejected", flush=True)
        receiver.pair(helper, peer, "B", False)
        receiver.hosts(peer, "A", False)
        peer.selected("A")
        print("PASS cancelled pairing B leaves Mac A usable and B unauthorized", flush=True)
        receiver.pair(helper, peer, "B", True)
        receiver.hosts(peer, "B", True)
        peer.selected("B")
        print("PASS pairing B retains A and changes the active host", flush=True)
        for selected, switch_to in [("B", "A"), ("A", "B")]:
            receiver.restart()
            receiver.hosts(peer, selected, True)
            helper.route_to(receiving)
            receiving.route_to(helper)
            print("PASS both remembered, selection", selected, "and virtual routes survived restart", flush=True)
            peer.selected(selected)
            receiver.select(peer, switch_to)
            print("PASS authenticated host switched manually to", switch_to, flush=True)
        receiver.restart()
        receiver.hosts(peer, "B", True)
        peer.selected("B")
        print("PASS final host B persisted across receiver process death", flush=True)
        if args.video_card:
            receiving.route_to(helper)
            helper.route_to(receiving)
            peer.video("B")
        if args.airplay_start:
            receiver.restart()
            receiver.hosts(peer, "B", True)
            receiver.choose("接收 AirPlay")
            receiver.wait(lambda t: any("控制中心 → 屏幕镜像" in label for label in labels(t)),
                          "AirPlay receiver did not reach its discovery-ready state")
            print("PASS native AirPlay receiver started in the isolated guest", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--compile-only", action="store_true", help="compile the peer without any ADB access")
    action.add_argument("--run", action="store_true", help="start a disposable isolated MSP test lab")
    parser.add_argument("--java-home", type=Path, required=True)
    parser.add_argument("--android-home", type=Path, required=True)
    parser.add_argument("--build-tools", default="35.0.1")
    parser.add_argument("--platform", type=int, default=35)
    parser.add_argument("--emulator-sdk", type=Path)
    parser.add_argument("--apk", type=Path)
    parser.add_argument("--receiver-api", type=int, choices=(31, 32), default=32)
    parser.add_argument("--video-card", action="store_true", help="verify AVC presentation over paired TLS")
    parser.add_argument("--airplay-start", action="store_true", help="check native receiver startup in the guest")
    args = parser.parse_args()
    if args.run and not (args.emulator_sdk and args.apk):
        parser.error("--run requires --emulator-sdk and --apk")
    if args.run:
        lab.isolation_check()
    require(re.fullmatch(r"\d+\.\d+\.\d+", args.build_tools), "invalid build tools version")
    build = ROOT / "build"
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="avd-lan-", dir=build) as staging:
        dex = build_peer(args, Path(staging))
        if args.run:
            with lab.laboratory(args):
                exercise(args, dex)
            print("PASS clean removal of this run's test package and helper")
        else:
            print("PASS compiled the temporary AVD peer against production LAN protocol classes; no ADB used")


if __name__ == "__main__":
    try:
        main()
    except (Failure, lab.Unavailable) as failed:
        print("FAIL", failed, file=sys.stderr)
        sys.exit(1)
    except (OSError, ValueError, subprocess.SubprocessError):
        print("FAIL unavailable tool, local test server or emulator transport", file=sys.stderr)
        sys.exit(1)
