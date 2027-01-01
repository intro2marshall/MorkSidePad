#!/bin/zsh
# Only the release app ships this executable. Reuse the signed bytes across
# unrelated app changes so the Keychain caller stays the same.
unsetopt XTRACE
set -euo pipefail
umask 077
export MACOSX_DEPLOYMENT_TARGET=14.0
cd "${0:A:h}/.."
function fail() { print -u2 -r -- "Wi-Fi helper: $1"; exit 1; }
[[ $# == 1 && "${1:t}" == 'MorkSidePad Wi-Fi' ]] || fail 'expected the release helper destination'
[[ "${MORK_MAC_IDENTITY:-}" =~ ^[0-9A-Fa-f]{40}$ ]] || fail 'missing or invalid signing identity'
dest="$1"
[[ -d "${dest:h}" && ! -d "$dest" && ! -L "$dest" ]] || fail 'invalid output path'
identity="${(U)MORK_MAC_IDENTITY}"
unset MORK_MAC_IDENTITY
identifier=local.padside.xiaomi6pro.wifi
requirement="identifier \"$identifier\" and certificate leaf = H\"$identity\""
arch=$(uname -m)
sdk=$(xcrun --sdk macosx --show-sdk-path)
sdk_build=$(xcrun --sdk macosx --show-sdk-build-version)
compiler=$(swiftc --version)
sources=(src/PairService/{Wire,Trust,Vault,main}.swift)
compile=(-target "$arch-apple-macosx$MACOSX_DEPLOYMENT_TARGET" -sdk "$sdk" -O
         -swift-version 5 -module-name MorkSidePadWiFi)
seal=(--force --timestamp=none --options runtime --identifier "$identifier"
      --requirements "=designated => $requirement" --sign "$identity")

# Serialize cache publication, including the first signature after an upgrade.
# The kernel releases this lock even if the packaging process is interrupted.
cache="$PWD/build/pair-identity"
[[ ! -L "$cache" ]] || fail 'invalid cache directory'
mkdir -p "$cache"
[[ -O "$cache" && ! -L "$cache/.lock" ]] || fail 'invalid cache owner or lock'
chmod 700 "$cache"
zmodload zsh/system
: >> "$cache/.lock"
zsystem flock -t 180 -f lockfd "$cache/.lock" || fail 'timed out waiting for another build'
source_hashes=$(shasum -a 256 "${sources[@]}")
key=$(print -rl -- "$source_hashes" "$compiler" "$sdk_build" "${compile[@]}" "${seal[@]}" |
      shasum -a 256 | cut -c1-64)
[[ "$key" =~ ^[a-f0-9]{64}$ ]] || fail 'cannot fingerprint build inputs'
entry="$cache/$key"
name="${dest:t}"
work=$(mktemp -d "$cache/stage.XXXXXXXX")
staged=''
trap '[[ -z "$staged" ]] || unlink "$staged"; rm -rf -- "$work"' EXIT

function fingerprint() { shasum -a 256 < "$1" | cut -c1-64; }
function verified() {
  local bin="$1" info
  [[ -f "$bin" && -x "$bin" && ! -L "$bin" ]] || return 1
  [[ "$(lipo -archs "$bin" 2>/dev/null)" == "$arch" ]] || return 1
  codesign --verify --strict -R="$requirement" "$bin" >/dev/null 2>&1 || return 1
  info=$(codesign --display --verbose=4 "$bin" 2>&1) || return 1
  [[ "$info" == *'flags=0x10000(runtime)'* ]]
}
function reusable() {
  [[ -d "$entry" && ! -L "$entry" && -f "$entry/sha256" && ! -L "$entry/sha256" ]] || return 1
  verified "$entry/$name" || return 1
  [[ "$(<"$entry/sha256")" == "$(fingerprint "$entry/$name")" ]]
}

if ! reusable; then
  mkdir "$work/new"
  bin="$work/new/$name"
  swiftc "${compile[@]}" "${sources[@]}" -o "$bin"
  codesign "${seal[@]}" "$bin" >/dev/null 2>&1 || fail 'signing failed'
  verified "$bin" || fail 'new signature, runtime or architecture did not verify'
  fingerprint "$bin" > "$work/new/sha256"
  [[ "$source_hashes" == "$(shasum -a 256 "${sources[@]}")" ]] || fail 'sources changed during compilation'
  if [[ -e "$entry" || -L "$entry" ]]; then mv "$entry" "$work/old"; fi
  mv "$work/new" "$entry"
fi

# Never hard-link a cache entry into a mutable application bundle.
staged=$(mktemp "${dest:h}/.wifi.XXXXXXXX")
cp "$entry/$name" "$staged"
chmod 755 "$staged"
cmp -s "$entry/$name" "$staged" && [[ "$(<"$entry/sha256")" == "$(fingerprint "$staged")" ]] ||
  fail 'copy differs from the signed artifact'
verified "$staged" || fail 'copied helper failed validation'
mv -f "$staged" "$dest"
staged=''
