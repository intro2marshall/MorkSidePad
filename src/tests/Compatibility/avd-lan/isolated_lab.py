"""Ephemeral, loopback-only two-guest fixture. Running this file checks confinement only."""
from contextlib import contextmanager
import errno
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import time

SERVER = 55777
# No externally supplied server, device serial or AVD name.
GUESTS = ((32, "MSP32LanA", 5678), (35, "MSP35LanB", 5680))
WORKER_COUNT = 2 + len(GUESTS)


class Unavailable(Exception):
    pass


def require(valid, reason):
    if not valid:
        raise Unavailable(reason)


def guests(receiver_api):
    require(receiver_api in (31, 32), "use a supported receiver image")
    return ((receiver_api, "MSP" + str(receiver_api) + "LanA", GUESTS[0][2]), GUESTS[1])


def isolation_check():
    """Probe only self-owned loopback listeners and local bind permission.

    Documentation-only addresses are never connected, listened on or sent to.
    Without the per-process sandbox, bind returns EADDRNOTAVAIL instead of EPERM.
    """
    for family, loopback, reserved in [
            (socket.AF_INET, "127.0.0.1", "192.0.2.90"),
            (socket.AF_INET6, "::1", "2001:db8::90")]:
        with socket.socket(family, socket.SOCK_STREAM) as denied:
            try:
                denied.bind((reserved, 0))
            except OSError as exc:
                require(exc.errno in (errno.EPERM, errno.EACCES),
                        "network sandbox missing, use the loopback.sb launcher")
            else:
                raise Unavailable("non-loopback binding was permitted")
        with socket.socket(family, socket.SOCK_STREAM) as listener:
            listener.bind((loopback, 0))
            listener.listen(1)
            listener.settimeout(2)
            with socket.socket(family, socket.SOCK_STREAM) as client:
                client.settimeout(2)
                client.connect(listener.getsockname())
                with listener.accept()[0] as accepted:
                    require(accepted.getpeername()[0] == loopback, "loopback fixture error")


def available_ports():
    # Reserve only the exact test ports. No enumeration or connection to
    # existing ports. Any collision aborts the run before the server starts.
    ports = [SERVER] + [port + offset for _, _, port in GUESTS for offset in (0, 1)]
    sockets = []
    try:
        for port in ports:
            test = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sockets.append(test)
            # A completed run may leave TIME_WAIT sockets for a minute. Never
            # opt into SO_REUSEPORT or share a live listening endpoint.
            test.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            test.bind(("127.0.0.1", port))
            test.listen(1)
    except OSError:
        raise Unavailable("dedicated lab port " + str(port) + " is already busy") from None
    finally:
        for test in sockets:
            test.close()


def isolated_env(folder, sdk):
    home = folder / "home"
    user = home / ".android"
    avds = user / "avd"
    tmp = folder / "tmp"
    for path in (home, user, avds, tmp):
        path.mkdir(mode=0o700)
    # Use an allowlist. No developer ADB keys, proxies, Java options, existing
    # emulator home, shared AVD snapshot or discovery settings are inherited.
    return {
        "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        "LANG": "en_US.UTF-8",
        "HOME": str(home), "CFFIXED_USER_HOME": str(home),
        "TMPDIR": str(tmp) + "/", "XDG_RUNTIME_DIR": str(tmp),
        "ANDROID_HOME": str(sdk), "ANDROID_SDK_ROOT": str(sdk),
        "ANDROID_USER_HOME": str(user), "ANDROID_EMULATOR_HOME": str(user),
        "ANDROID_AVD_HOME": str(avds),
        "ANDROID_ADB_SERVER_PORT": str(SERVER), "ANDROID_ADB_SERVER_ADDRESS": "127.0.0.1",
        "ADB_USB": "0", "ADB_EMU": "0", "ADB_LOCAL_TRANSPORT_MAX_PORT": "0",
        "ADB_MDNS": "0", "ADB_MDNS_AUTO_CONNECT": "0",
        "NETSIM_INSTANCE": "78",
    }


def prepare_avd(env, api, name):
    relative = "system-images/android-" + str(api) + "/default/arm64-v8a/"
    require((Path(env["ANDROID_HOME"]) / relative / "system.img").is_file(),
            "missing local ARM64 default emulator image")
    root = Path(env["ANDROID_AVD_HOME"])
    target = root / (name + ".avd")
    target.mkdir(mode=0o700)
    (root / (name + ".ini")).write_text(
        f"avd.ini.encoding=UTF-8\npath={target}\ntarget=android-{api}\n", encoding="utf-8")
    (target / "config.ini").write_text(f"""AvdId={name}
PlayStore.enabled=false
abi.type=arm64-v8a
avd.ini.encoding=UTF-8
disk.dataPartition.size=2G
hw.accelerometer=no
hw.audioInput=no
hw.audioOutput=no
hw.battery=yes
hw.camera.back=none
hw.camera.front=none
hw.cpu.arch=arm64
hw.cpu.ncore=2
hw.dPad=no
hw.device.name=tablet
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader
hw.gsmModem=no
hw.keyboard=yes
hw.lcd.width=1920
hw.lcd.height=1200
hw.lcd.density=240
hw.initialOrientation=landscape
hw.ramSize=2048
hw.sdCard=no
hw.sensors.proximity=no
image.sysdir.1={relative}
tag.id=default
tag.display=Default
vm.heapSize=256
""", encoding="utf-8")


def child(argv, env, cwd):
    return subprocess.Popen(list(map(str, argv)), cwd=cwd, env=env, stdin=subprocess.DEVNULL,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            start_new_session=True)


def stop(process):
    # Only our own Popen handles. Never kill an existing server or a global
    # netsimd instance, and never enumerate the developer's device list.
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(timeout=12)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait(timeout=5)


def wait_for_server(server):
    for _ in range(60):
        require(server.poll() is None, "isolated server could not start")
        try:
            with socket.create_connection(("127.0.0.1", SERVER), timeout=.2):
                return
        except OSError:
            time.sleep(.15)
    raise Unavailable("isolated server not ready")


def start_virtual_radio(sdk, work, env, workers):
    # A common endpoint prevents separate simulator instances from silently
    # falling back to unrelated NATs that hand out the same wlan0 address.
    endpoint = work / "virtual-net.sock"
    process = child([sdk / "emulator/netsimd", "--instance", env["NETSIM_INSTANCE"],
                     "--logtostderr", "--no-cli-ui", "--no-web-ui", "--no-test-beacons",
                     "--grpc-uds-path", endpoint], env, work)
    workers.append(process)
    for _ in range(70):
        require(process.poll() is None, "private netsimd failed to start")
        if endpoint.is_socket() and endpoint.stat().st_uid == os.getuid():
            return "unix:" + str(endpoint)
        time.sleep(.1)
    raise Unavailable("dedicated virtual Wi-Fi socket not ready")


def wait_for_guest(api, name, port, workers, adb, env):
    deadline = time.monotonic() + 180
    while time.monotonic() < deadline:
        require(all(child.poll() is None for child in workers), "dedicated lab process exited")
        # AVDs register with the private server. Do not scan or connect to
        # arbitrary addresses when the emulator does not register itself.
        command = [adb, "-H", "127.0.0.1", "-P", str(SERVER), "-s", "emulator-" + str(port),
                   "shell", "getprop ro.kernel.qemu; getprop ro.build.version.sdk; "
                            "getprop ro.boot.qemu.avd_name; getprop sys.boot_completed"]
        try:
            result = subprocess.run(command, timeout=5, env=env, stdin=subprocess.DEVNULL,
                                    stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
            if result.returncode == 0:
                fields = result.stdout.decode("ascii", "replace").splitlines()
                if fields == ["1", str(api), name, "1"]:
                    return
                require(not fields or fields[0] == "1", "unexpected device on reserved serial")
        except subprocess.TimeoutExpired:
            pass
        time.sleep(1)
    raise Unavailable("dedicated guest failed to register or boot, no fallback")


@contextmanager
def laboratory(args):
    isolation_check()
    available_ports()
    sdk = args.emulator_sdk.resolve()
    adb, emulator = sdk / "platform-tools/adb", sdk / "emulator/emulator"
    for path, version in ((adb, (37, 0)), (emulator, (36, 5))):
        require(os.access(path, os.X_OK), "missing local emulator or platform tools")
        metadata = (path.parent / "source.properties").read_text(encoding="utf-8")
        installed = re.search(r"(?m)^Pkg.Revision\s*=\s*(\d+)\.(\d+)", metadata)
        require(installed and tuple(map(int, installed.groups())) >= version,
                "require local Emulator 36.5+ and Platform Tools 37+")
    current = guests(args.receiver_api)
    with tempfile.TemporaryDirectory(prefix="msp-lan-", dir="/tmp") as temp:
        work = Path(temp)
        env = isolated_env(work, sdk)
        for api, name, _ in current:
            prepare_avd(env, api, name)
        # Prevent USB discovery twice: disabled transport and a nonexistent,
        # random test-only USB allow-list entry. No adb start-server or kill-server.
        # Platform Tools accepts tcp:<port> for the loopback-only listener.
        # No -a flag. The sandbox denies any external interface bind.
        server = child([adb, "-L", "tcp:" + str(SERVER),
                        "--one-device", "msp-no-usb-" + work.name, "server", "nodaemon"], env, work)
        workers = [server]
        try:
            wait_for_server(server)
            print("PASS isolated loopback server started", flush=True)
            stream = start_virtual_radio(sdk, work, env, workers)
            print("PASS private Wi-Fi simulator socket created", flush=True)
            for api, name, port in current:
                workers.append(child(
                    [emulator, "-avd", name, "-port", port, "-no-window", "-no-boot-anim",
                     "-no-audio", "-no-metrics", "-no-snapshot", "-cores", 2,
                     "-feature", "WiFiPacketStream", "-packet-streamer-endpoint", stream,
                     "-gpu", "swiftshader"], env, work))
                wait_for_guest(api, name, port, workers, adb, env)
                print("PASS disposable API", api, "guest booted", flush=True)
            args.server = SERVER
            args.receiver, args.peer = ("emulator-" + str(port) for _, _, port in current)
            args.env = env
            args.workers = workers
            yield
        finally:
            for worker in reversed(workers):
                stop(worker)
            print("STOP dedicated lab workers", flush=True)


if __name__ == "__main__":
    try:
        isolation_check()
        print("PASS loopback-only profile. No ADB service or guest started.")
    except (OSError, Unavailable):
        raise SystemExit("FAIL run under the supplied loopback.sb process sandbox")
