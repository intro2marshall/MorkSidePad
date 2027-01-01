#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=build/pair-service-tests
mkdir -p "$out"
swiftc -swift-version 5 -parse-as-library src/PairService/{Wire,Vault,Trust,Client}.swift src/tests/PairService/Checks.swift -o "$out/check"
"$out/check"
swiftc -swift-version 5 src/PairService/{Wire,Vault,Trust,main}.swift -o "$out/untrusted"
python3 - "$out/untrusted" <<'PY'
import subprocess as sp
import sys
# Invalid invocation and unrelated launcher, only a health request.
for args in [[], ["untrusted"]]:
    response=sp.run([sys.argv[1],*args],input=b"\0",capture_output=True,timeout=5)
    assert response.returncode==1 and not response.stdout
print("PASS helper rejects an unrelated launcher before any lookup")
PY
