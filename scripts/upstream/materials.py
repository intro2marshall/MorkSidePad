#!/usr/bin/env python3
"""Public, pinned inputs for the AirPlayer source and distribution builds.

Only the explicit --fetch command uses the network. It never runs an input.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
import urllib.parse
import urllib.request

HERE = Path(__file__).resolve().parent
BASE = HERE.parents[1]
WORK = BASE / "build/upstream-native"
LOCK = json.loads((HERE / "inputs.json").read_bytes())
INPUTS = WORK / "inputs"
PUBLIC_HOSTS = {
    "dl.google.com", "codeload.github.com", "github.com",
    "release-assets.githubusercontent.com", "objects.githubusercontent.com",
}


def check(condition, message):
    if not condition:
        raise SystemExit(message)


def digest(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def source(name):
    check(name in LOCK["archives"] and Path(name).name == name, "Unknown archive")
    cached = BASE / "build/airplay-inputs" / name
    if name in ("airplayer.tgz", "uxplay.tgz") and cached.is_file():
        return cached  # Read only. Never replace inputs used by the main build.
    return INPUTS / name


def verified(name):
    data = LOCK["archives"][name]
    path = source(name)
    check(path.is_file() and path.resolve() == path, f"Missing regular file: {name}")
    check(path.stat().st_size == data["size"] and digest(path) == data["sha256"],
          f"Unexpected contents: {name}")
    return path


def check_url(url):
    parsed = urllib.parse.urlsplit(url)
    check(parsed.scheme == "https" and parsed.hostname in PUBLIC_HOSTS and
          parsed.username is None and parsed.password is None and parsed.port in (None, 443),
          "Unexpected public download location")


class PublicOnly(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        check_url(newurl)
        return super().redirect_request(req, fp, code, msg, headers, newurl)


def fetch(name):
    item = LOCK["archives"][name]
    check_url(item["url"])
    target = source(name)
    check(target.parent == INPUTS and not target.exists(), f"Refusing to overwrite {name}")
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), PublicOnly())
    try:
        with tempfile.NamedTemporaryFile(dir=INPUTS, delete=False) as dst:
            part = Path(dst.name)
            with opener.open(item["url"], timeout=60) as response:
                while block := response.read(1024 * 1024):
                    check(dst.tell() + len(block) <= item["size"], f"Oversized input: {name}")
                    dst.write(block)
        check(part.stat().st_size == item["size"] and digest(part) == item["sha256"],
              f"Download verification failed: {name}")
        os.link(part, target)
    except OSError:
        raise SystemExit(f"Public download failed: {name}") from None
    finally:
        if "part" in locals():
            part.unlink(missing_ok=True)


def verify_all(download=False):
    check(WORK.resolve() == WORK and INPUTS.resolve() == INPUTS,
          "Use a local build directory, without symlinks")
    if download:
        INPUTS.mkdir(parents=True, exist_ok=True)
    for name in LOCK["archives"]:
        if not source(name).exists() and download:
            fetch(name)
        verified(name)
    print(f"Verified {len(LOCK['archives'])} source and SDK archives.", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="fetch missing public archives only")
    check(sys.version_info >= (3, 12), "Use Python 3.12 or newer")
    verify_all(parser.parse_args().fetch)
