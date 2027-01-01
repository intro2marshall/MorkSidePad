#!/usr/bin/env python3
"""Isolated, offline verification of AirPlayer native library inputs on macOS."""
import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tarfile
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from materials import BASE, LOCK, WORK, check, digest, source, verify_all

TOOLS = WORK / "tools"
NDK = TOOLS / "android-ndk-r27"
LLVM = NDK / "toolchains/llvm/prebuilt/darwin-x86_64"
CMAKE = TOOLS / "cmake/bin/cmake"
TRIPLES = {"arm64-v8a": "aarch64-linux-android", "armeabi-v7a": "arm-linux-androideabi",
           "x86_64": "x86_64-linux-android"}
DEVELOPERS = [Path("/Library/Developer/CommandLineTools"),
              Path("/Applications/Xcode.app/Contents/Developer")]


def mkdir(path):
    check(path.resolve() == path and path.is_relative_to(WORK), "Use plain local build directories")
    path.mkdir(parents=True, exist_ok=True)
    return path


def local_output(path):
    check(path.is_relative_to(WORK) and path.resolve() == path and not path.is_symlink()
          and (not path.exists() or (path.is_file() and path.stat().st_nlink == 1)),
          "Expected a plain output file in the isolated build directory")
    return path


def tree_digest(directory):
    h = hashlib.sha256()
    for path in sorted(directory.rglob("*")):
        name = path.relative_to(directory).as_posix()
        if path.is_symlink():
            kind, value = "L", os.readlink(path)
        elif path.is_file():
            kind, value = ("X" if path.stat().st_mode & 0o111 else "F"), digest(path)
        elif path.is_dir():
            continue
        else:
            raise SystemExit("Unexpected file type in toolchain")
        h.update((name + "\0" + kind + value + "\n").encode())
    return h.hexdigest()


def prepare_sdk():
    if not TOOLS.exists():
        with tempfile.TemporaryDirectory(dir=WORK) as tmp:
            kit = Path(tmp) / "tools"
            for name, destination in (("cmake-3.22.1-darwin.zip", kit / "cmake"),
                                      ("android-ndk-r27-darwin.zip", kit)):
                mkdir(destination)
                subprocess.run(["/usr/bin/unzip", "-qn", source(name), "-d", destination],
                               env={"PATH": "/usr/bin:/bin", "HOME": tmp, "TMPDIR": tmp},
                               stdin=subprocess.DEVNULL, check=True)
            check(tree_digest(kit) == LOCK["sdk_files_sha256"], "Unexpected SDK contents")
            kit.rename(TOOLS)
    else:
        check(not TOOLS.is_symlink() and tree_digest(TOOLS) == LOCK["sdk_files_sha256"],
              "SDK files differ from the verified archive contents")


def prepare_sources():
    def unpack(name, folder):
        revision = LOCK["archives"][name]["revision"]
        with tarfile.open(source(name), "r:gz") as archive:
            parent = archive.getmembers()[0].name.split("/")[0]
            check(archive.pax_headers.get("comment") == revision and
                  all(m.name.split("/")[0] == parent and (m.isfile() or m.isdir())
                      for m in archive), f"Unexpected source archive: {name}")
            if name == "airplayer.tgz":
                check(archive.getmembers()[0].mtime == LOCK["source_date_epoch"],
                      "Unexpected AirPlayer release timestamp")
            archive.extractall(folder, filter="data")
        return folder / parent

    with tempfile.TemporaryDirectory(dir=WORK) as tmp:
        tree = Path(tmp) / "src"
        cpp = unpack("airplayer.tgz", tree) / "app/src/main/cpp"
        for module in ("alac", "libplist", "openssl-cmake", "UxPlay"):
            name = "uxplay.tgz" if module == "UxPlay" else module + ".tar.gz"
            target = cpp / "third_party" / module
            target.rmdir()  # empty submodule placeholder
            unpack(name, tree).rename(target)

        # Keep every upstream compilation and feature option. Only replace
        # the network download location and the automatic job count.
        rules = cpp / "third_party/openssl-cmake/cmake/BuildOpenSSL.cmake"
        text = rules.read_text()
        for old, new in [
            ("ProcessorCount(NUM_JOBS)", "set(NUM_JOBS 1)"),
            ("URL https://mirror.viaduck.org/openssl/openssl-${OPENSSL_BUILD_VERSION}.tar.gz",
             'URL "${MSP_LOCAL_ARCHIVE}"'),
        ]:
            check(text.count(old) == 1, "Review changed upstream build rules")
            text = text.replace(old, new)
        rules.write_text(text)
        saved = WORK / "src"
        if saved.exists():
            check(not saved.is_symlink() and tree_digest(saved) == tree_digest(tree),
                  "Existing source workspace differs from verified sources")
        else:
            tree.rename(saved)
        return saved / cpp.relative_to(tree)


def isolated(command, developer, log, run):
    home, temp = mkdir(run / "home"), mkdir(run / "tmp")
    env = {
        "HOME": str(home), "TMPDIR": str(temp) + "/", "TMP": str(temp), "TEMP": str(temp),
        "PATH": str(developer / "usr/bin") + ":/usr/bin:/bin:/usr/sbin:/sbin",
        "DEVELOPER_DIR": str(developer), "XCRUN_NO_CACHE": "1",
        "USER": "builder", "LOGNAME": "builder", "LANG": "C", "LC_ALL": "C", "TZ": "UTC",
        "MAKEFLAGS": "-j1", "CMAKE_BUILD_PARALLEL_LEVEL": "1", "GIT_CONFIG_NOSYSTEM": "1",
        "PYTHONNOUSERSITE": "1", "PYTHONDONTWRITEBYTECODE": "1", "PYTHONHASHSEED": "0",
        "ANDROID_NDK_HOME": str(NDK), "ANDROID_NDK_ROOT": str(NDK),
        "SOURCE_DATE_EPOCH": str(LOCK["source_date_epoch"]),
    }
    parents = [str(p) for p in WORK.parents] + ["/Library", "/Library/Developer",
               "/Applications", "/private", "/private/var", "/private/var/db"]
    ancestor_access = " ".join("(literal " + json.dumps(p, ensure_ascii=False) + ")" for p in parents)
    writable = " ".join("(subpath " + json.dumps(str(run / sub), ensure_ascii=False) + ")"
                        for sub in ("objects", "results", "home", "tmp"))
    profile = f"""(version 1)
(deny default)
(allow process-exec process-fork sysctl-read mach-lookup)
(allow file-read-metadata {ancestor_access})
(allow file-read* (subpath "/System") (subpath "/usr") (subpath "/bin") (subpath "/sbin")
      (subpath "/Library/Developer/CommandLineTools") (subpath "/Applications/Xcode.app")
      (subpath "/Library/Apple") (subpath "/dev") (subpath "/private/var/db/dyld")
      (literal "/") (literal "/etc") (literal "/var") (literal "/tmp")
      (literal "/private/etc/localtime") (subpath {json.dumps(str(WORK), ensure_ascii=False)}))
(allow file-write* (literal "/dev/null") (subpath "/dev/fd") {writable})
(deny network*)
"""
    with local_output(log).open("wb") as out:
        result = subprocess.run(["/usr/bin/nice", "-n", "15", "/usr/bin/sandbox-exec",
                                 "-p", profile, *command], env=env, cwd=run,
                                stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT)
    check(result.returncode == 0, f"Native step failed. Inspect {log.relative_to(BASE)}")


def compile_receiver(abi, developer, run, distribution=False):
    cpp = prepare_sources()
    build = run / "objects" / abi
    check(not build.exists(), "Build directory exists. Use compare or --run with a fresh name.")
    mkdir(build)
    logs = mkdir(run / "logs")
    config = [CMAKE, "-S", cpp, "-B", build, "-G", "Ninja",
              f"-DCMAKE_MAKE_PROGRAM={CMAKE.parent}/ninja",
              f"-DCMAKE_TOOLCHAIN_FILE={NDK}/build/cmake/android.toolchain.cmake",
              f"-DANDROID_NDK={NDK}", f"-DANDROID_ABI={abi}", "-DANDROID_PLATFORM=android-26",
              "-DANDROID_STL=c++_shared", "-DCMAKE_BUILD_TYPE=RelWithDebInfo",
              f"-DPython_EXECUTABLE={developer}/usr/bin/python3",
              f"-DMSP_LOCAL_ARCHIVE={source('openssl.tar.gz')}",
              f"-DOPENSSL_BUILD_HASH={LOCK['archives']['openssl.tar.gz']['sha256']}"]
    if distribution:
        # Upstream Configure otherwise uses the newest API present in the NDK.
        config.append("-DOPENSSL_PARAMS=-D__ANDROID_API__=31")
        # LLVM's automatic build ID includes debug paths before stripping.
        # Reproduce the published v3.0.0 ELF notes across checkout directories.
        # Every byte, including these notes, is still checked against SHA-256.
        build_ids = {
            "arm64-v8a": {
                "libairplay_native.so": "79f4befd885ce57db9e3dad35da7365591dc38b6",
                "libcrypto.so": "625adbda63b3c69fa7849d9c1d41d0061ac8ebce"
            },
            "armeabi-v7a": {
                "libairplay_native.so": "68987de9d54874b1066858a13311c8015d5fe439",
                "libcrypto.so": "3ee0da6925eeab17b0c4975c73383915c767130f"
            },
            "x86_64": {
                "libairplay_native.so": "594caa9178613d51db36de9327cab80ee75b1de1",
                "libcrypto.so": "9c6f419a44756feaaf3a88e009cebd28bd4690cc"
            }
        }[abi]
        flags = ""
        if abi in ("arm64-v8a", "x86_64"):
            config.append("-DANDROID_SUPPORT_FLEXIBLE_PAGE_SIZES=ON")
            flags = "-Wl,-z,max-page-size=16384 "
        # openssl-cmake forwards MODULE flags. The receiver uses SHARED flags.
        for kind, name in (("MODULE", "libcrypto.so"), ("SHARED", "libairplay_native.so")):
            config.append(f"-DCMAKE_{kind}_LINKER_FLAGS={flags}-Wl,--build-id=0x{build_ids[name]}")
    print(f"Configuring {abi} offline.", flush=True)
    isolated(config, developer, logs / f"{abi}-configure.txt", run)
    print("Building airplay_native with one job.", flush=True)
    isolated([CMAKE, "--build", build, "--target", "airplay_native", "--parallel", "1"],
             developer, logs / f"{abi}-compile.txt", run)


def compare(abi, developer, run, distribution=False):
    build = run / "objects" / abi
    output = mkdir(run / "results" / abi)
    logs = mkdir(run / "logs")
    sources = [
        build / "libairplay_native.so",
        build / "third_party/openssl-cmake/openssl-build/usr/local/lib/libcrypto.so",
        LLVM / "sysroot/usr/lib" / TRIPLES[abi] / "libc++_shared.so",
    ]
    if distribution:
        manifest = json.loads((BASE / "src/tablet/airplay/distribution.json").read_text())
        expected = {name: value for name, value in manifest[abi].items() if name != "libpadside_air.so"}
    else:
        with (BASE / "docs/dependencies/airplay.csv").open(newline="") as f:
            expected = {r["name"]: r["expected_sha256"] for r in csv.DictReader(f)
                        if r["abi"] == abi and r["origin"] == "airplayer.apk"}
    check(set(expected) == {p.name for p in sources}, "Review reference manifest")
    report = []
    for origin in sources:
        check(origin.is_file() and origin.resolve().is_relative_to(WORK),
              f"Missing isolated build output {origin.name}")
        dest = local_output(output / origin.name)
        isolated([LLVM / "bin/llvm-strip", "--strip-unneeded", "-o", dest, origin],
                 developer, logs / f"{abi}-{dest.name}-strip.txt", run)
        actual = digest(dest)
        same = actual == expected[dest.name]
        print(abi, dest.name, "MATCH" if same else "DIFFERENT", actual, flush=True)
        report.append({"abi": abi, "name": dest.name, "expected_sha256": expected[dest.name],
                       "actual_sha256": actual, "size": dest.stat().st_size, "match": same})
    local_output(output / "comparison.json").write_text(
        json.dumps(report, indent=2, sort_keys=True) + "\n")
    if not all(item["match"] for item in report):
        raise SystemExit(2)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=["prepare", "build", "compare"])
    parser.add_argument("abi", choices=TRIPLES, nargs="?")
    parser.add_argument("--run", help="separate local build results under a new name")
    parser.add_argument("--distribution", action="store_true",
                        help="use the Android 12 release profile and the distribution digest manifest")
    args = parser.parse_args()
    check(not args.distribution or (args.command in ("build", "compare") and args.run),
          "Use --distribution with build or compare and a separate --run name")
    check(sys.version_info >= (3, 12), "Use Python 3.12 or newer")
    check(sys.platform == "darwin" and Path("/usr/bin/sandbox-exec").is_file(),
          "Requires macOS with sandbox-exec")
    check(re.fullmatch(r"[/\w.\-]+", str(WORK)), "Use a path without spaces or shell punctuation")
    developer = next((p for p in DEVELOPERS if (p / "usr/bin/make").is_file()
                      and (p / "usr/bin/python3").is_file()), None)
    check(developer is not None, "Missing Apple developer command-line tools")
    check((args.command == "prepare") == (args.abi is None),
          "Use an ABI with build and compare only")
    if args.run is not None:
        check(args.command != "prepare" and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,47}", args.run),
              "Use an alphanumeric run name for build or compare")
    verify_all()
    prepare_sdk()
    if args.command == "prepare":
        prepare_sources()
        print("Source and toolchain verification complete.")
        return
    run = WORK if args.run is None else WORK / "runs" / args.run
    if args.command == "build":
        compile_receiver(args.abi, developer, mkdir(run), args.distribution)
    else:
        check(run.is_dir() and run.resolve() == run, "Missing build run")
    compare(args.abi, developer, run, args.distribution)


if __name__ == "__main__":
    main()
