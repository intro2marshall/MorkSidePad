"""Materialize a disposable offline test workspace without using a checkout's local tools."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys


def fail(message):
    raise SystemExit("verify: " + message)


def jdk_home():
    configured = os.getenv("JAVA_HOME")
    if configured:
        home = Path(configured).expanduser().resolve()
    else:
        compiler = shutil.which("javac")
        if compiler and Path(compiler).resolve() != Path("/usr/bin/javac"):
            home = Path(compiler).resolve().parents[1]
        else:
            try:
                home = Path(subprocess.check_output(
                    ["/usr/libexec/java_home", "-F", "-v", "17+"],
                    text=True, stderr=subprocess.DEVNULL).strip()).resolve()
            except (OSError, subprocess.CalledProcessError):
                fail("set JAVA_HOME to JDK 17 or newer")
    if not all(os.access(home / "bin" / tool, os.X_OK) for tool in ("java", "javac")):
        fail("JAVA_HOME must point to a JDK with java and javac")
    return home


def newest(base, pattern, member, minimum):
    if base:
        found = []
        for item in base.glob("*"):
            version = re.fullmatch(pattern, item.name)
            if not version or not (item / member).is_file():
                continue
            components = tuple(map(int, version.group(1).split(".")))
            if components[0] >= minimum:
                found.append((components, item / member))
        if found:
            return max(found)[1]
    return None


def sdk_tool(variable, subdirectory, pattern, member):
    sdk = os.getenv("ANDROID_HOME") or os.getenv("ANDROID_SDK_ROOT")
    configured = os.getenv(variable)
    target = (Path(configured).expanduser() if configured else
              newest(Path(sdk).expanduser() / subdirectory if sdk else None, pattern, member, 35))
    if not target or not target.is_file() or (member == "aapt2" and not os.access(target, os.X_OK)):
        fail("set ANDROID_HOME to an Android SDK with platform and build-tools 35+, or set " + variable)
    return target.resolve()


def copy_sources(root, destination):
    # This is an allowlist. Never traverse local SDKs, app bundles, native
    # products, signing material, a previous build, or a symlink to a checkout.
    source = root / "src"
    for directory, names, files in os.walk(source):
        parent = Path(directory)
        relative = parent.relative_to(source)
        names[:] = [name for name in names
                    if not name.startswith((".", "_")) and not (parent / name).is_symlink()
                    and name not in {"build", "node_modules", "target", "dist", "Latency", "assets"}
                    and not name.endswith(".app") and relative / name != Path("tablet/airplay")]
        for name in files:
            item = parent / name
            if name.startswith(".") or item.is_symlink() or not item.is_file():
                continue
            rel = item.relative_to(source)
            if not (item.suffix in {".java", ".swift", ".xml"} or
                    (relative.parts[:1] == ("tests",) and item.suffix == ".sh" and
                     rel.as_posix() != "tests/Audio/usb.sh") or
                    relative == Path("Keyboard/Lexicon") and item.suffix in {".txt", ".tsv"} or
                    rel.as_posix() in {
                        "Native/descriptor.py", "Native/gesture-lease.sh", "tests/Native/verify_descriptor.py",
                        "Keyboard/Tools/build_lexicon.py", "airplay/AirPlayTouch.command",
                        "AirWake/local.padside.xiaomi6pro.airwake.plist",
                        "tablet/res/raw/padside_touch.bin"}):
                continue
            target = destination / "src" / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(item, target)


def main():
    root = Path(__file__).resolve().parents[1]
    work = Path(sys.argv[1]).resolve()
    if work.parent != (root / "build").resolve() or not work.name.startswith("verify.") or any(work.iterdir()):
        fail("test workspace must be a fresh, empty directory in build")
    sdk = work / "tools/touch-sdk"
    jar = sdk_tool("ANDROID_JAR", "platforms", r"android-([0-9]+)", "android.jar")
    compiler = sdk_tool("AAPT2", "build-tools", r"([0-9]+(?:\.[0-9]+){1,2})", "aapt2")
    jdk = jdk_home()
    (sdk / "bin").mkdir(parents=True)
    (sdk / "jdk/Contents").mkdir(parents=True)
    (sdk / "jdk/Contents/Home").symlink_to(jdk, target_is_directory=True)
    (sdk / "bin/android.jar").symlink_to(jar)
    (sdk / "bin/aapt2").symlink_to(compiler)
    copy_sources(root, work)
    print(f"Android {jar.parent.name} / build-tools {compiler.parent.name}")


if __name__ == "__main__":
    main()
