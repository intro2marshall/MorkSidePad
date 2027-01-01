#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/../../.."
out=$(mktemp -d "${TMPDIR:-/tmp}/morksidelease.XXXXXXXX")
trap 'rm -rf "$out"' EXIT
# Replace only preference and resource lookups. The transport points to
# this private executable, never to ADB or an installed application.
sed -e 's/var enabled=UserDefaults.standard.bool(forKey:preference)/var enabled=true/' \
    -e '/UserDefaults.standard.set(enabled,forKey:Self.preference)/d' \
    -e 's/Bundle.main.url(forResource:"gesture-lease",withExtension:"sh")/Optional(scriptURL)/' \
    src/Native/GestureLease.swift > "$out/Lease.swift"
! grep -q 'UserDefaults\|Bundle.main' "$out/Lease.swift" || exit 1
printf '%s\n' 'fixture, never interpreted' > "$out/fixture.txt"
cat > "$out/pipe" <<'PIPE'
#!/bin/sh
set -eu
[ "$1" = "-t" ] && [ "$2" = "7" ] && [ "$3" = shell ] && [ "$4" = "-T" ] || exit 7
port=${5##* }
echo idle
read -r beat
[ "$beat" = live ] || exit 1
if [ "$port" = 48005 ]; then echo adjusting; else echo active; fi
while read -r beat; do [ "$beat" = live ] || exit 1; done
case "$port" in
    48001) printf 'rest'; sleep 0.04; echo ored ;;
    48002) echo recovery ;;
    48003) echo restored; exit 5 ;;
    48004) printf restored ;;
    48005|48006) echo restored ;;
    *) exit 9 ;;
esac
PIPE
chmod 700 "$out/pipe"
swiftc -swift-version 5 -parse-as-library "$out/Lease.swift" src/Wireless/WirelessUSBSource.swift \
    src/tests/Pairing/LeaseChecks.swift -o "$out/check"
"$out/check" "$out/pipe" "$out/fixture.txt"
