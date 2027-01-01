#!/bin/sh
# Run only the foreground predicate with fake broadcast responses in a temp
# directory. No Android command, navigation setting or physical device is used.
set -eu
cd "$(dirname "$0")/../../.."
fixture=$(mktemp -d "${TMPDIR:-/tmp}/mork-picker.XXXXXXXX")
trap 'rm -rf "$fixture"' EXIT
state="$fixture/active"
port=44567
sed -n '/^front(){/,/^}/p' src/Native/gesture-lease.sh > "$fixture/predicate.sh"
. "$fixture/predicate.sh"
timeout() {
    [ "$1" = 1 ] && [ "$2" = am ] && [ "$3" = broadcast ] || return 1
    printf '%s\n' "$answer"
}
reject() {
    if front "$@";then echo "Unexpected foreground grant"; exit 1;fi
}
for existing in 0 1; do
    if [ "$existing" = 1 ];then : > "$state";fi
    answer='Broadcast completed: result=36'
    front
    front renew
    answer='Broadcast completed: result=37'
    reject
    if [ "$existing" = 1 ];then front renew;else reject renew;fi
    for answer in '' 'permission denied' 'Broadcast completed: result=0' 'Broadcast completed: result=38' 'Broadcast completed: result=370';do
        reject
        reject renew
    done
done
echo "PASS only the active viewer can start a lease, its focused Bluetooth chooser can only renew an existing lease"
