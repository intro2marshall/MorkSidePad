#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/../.."
export GOOS=android GOENV=off GOTOOLCHAIN=local
export GOCACHE="${GOCACHE:-$PWD/build/go-cache}"
mkdir -p build
typeset -a flags
flags=(-trimpath -buildvcs=false -ldflags="-s -w")
GOARCH=arm64 CGO_ENABLED=0 go build "${flags[@]}" -o build/padstream-arm64 src/transport/padstream.go
if [[ -n "${ANDROID_NDK_HOME:-}" ]];then
  bins=("$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/bin(N/))
  (( ${#bins} == 1 )) || {print -u2 "Expected one NDK toolchain"; exit 1;}
  export CGO_ENABLED=1 CGO_LDFLAGS="-Wl,-z,max-page-size=16384"
  GOARCH=amd64 CC="$bins[1]/x86_64-linux-android31-clang" go build "${flags[@]}" -tags netgo -o build/padstream-amd64 src/transport/padstream.go
  GOARCH=arm GOARM=7 CC="$bins[1]/armv7a-linux-androideabi31-clang" go build "${flags[@]}" -tags netgo -o build/padstream-arm src/transport/padstream.go
  file build/padstream-{amd64,arm}
fi
file build/padstream-arm64
