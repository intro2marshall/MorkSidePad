#!/bin/zsh -f
# Isolate legacy path assumptions from both the checkout and the developer's home.
set -euo pipefail
umask 077
root=${0:A:h:h}
cd "$root"
groups=(android compatibility gestures native tuning audio keyboard flick lock airplay pairing identity wireless)
usage() {
    print 'Usage: zsh -f scripts/verify.zsh [--ui] [group ...]'
    print "Groups (default all): ${groups[*]}"
    print 'With --ui, also run Robolectric using pre-fetched Maven dependencies.'
}
selected=()
ui=0
for arg in "$@"; do
    case "$arg" in
        --help|-h) usage; exit 0 ;;
        --ui) ui=1 ;;
        *) if (( ! ${groups[(Ie)$arg]} )); then usage >&2; exit 2; fi
           selected+=("$arg") ;;
    esac
done
if (( ! ${#selected} )); then selected=("${groups[@]}"); fi
for tool in python3 swiftc xcrun; do
    (( $+commands[$tool] )) || { print -u2 "verify: missing $tool"; exit 2; }
done
py=${commands[python3]}
swift=${commands[swiftc]}
cache=${MORK_ANDROID_TEST_CACHE:-"$root/build/tablet-ui-deps"}
cache=${cache:A}
if (( ui )); then
    (( $+commands[mvn] )) || { print -u2 'verify: --ui requires Maven 3.9+'; exit 2; }
    [[ -d "$cache/m2" ]] || { print -u2 'verify: prime MORK_ANDROID_TEST_CACHE first, see docs/TESTING.md'; exit 2; }
    mvn_dir=${commands[mvn]:h}
fi
[[ ! -L build ]] || { print -u2 'verify: build must not be a symlink'; exit 2; }
mkdir -p build
work=$(mktemp -d "$root/build/verify.XXXXXXXX")
trap 'cd "$root"; rm -rf -- "$work"' EXIT
unset JAVA_TOOL_OPTIONS JDK_JAVA_OPTIONS _JAVA_OPTIONS
"$py" -I scripts/test-fixture.py "$work"
cd "$work"
mkdir -p build/checks build/lock-tablet home tmp bin
ln -s "$py" bin/python3
ln -s "$swift" bin/swiftc
export HOME="$work/home" CFFIXED_USER_HOME="$work/home" TMPDIR="$work/tmp/"
export JAVA_HOME="$work/tools/touch-sdk/jdk/Contents/Home"
export PATH="$work/bin:$JAVA_HOME/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export ZDOTDIR="$HOME" MORK_OFFLINE=1 CLANG_MODULE_CACHE_PATH="$work/modules"
unset ANDROID_HOME ANDROID_SDK_ROOT ANDROID_JAR MORK_ANDROID_TOOLS PYTHONPATH PYTHONHOME PYTHONOPTIMIZE
unset MAVEN_OPTS MAVEN_ARGS MAVEN_CONFIG BASH_ENV ENV
export PYTHONNOUSERSITE=1 PYTHONDONTWRITEBYTECODE=1
major=$(javac -version | awk '/^javac /{split($2,v,".");print v[1]}')
if (( ${major:-0}<17 || (ui && major<21) )); then
    print -u2 'verify: JDK 17+ required (JDK 21+ for --ui)'; exit 2
fi
print "JDK $major  ·  isolated offline fixture"
run_fixture_suite() {
    local suite=$1; shift
    print "\n[$suite]"
    # An explicit exit preserves the status and runs the global EXIT trap
    # when a failed command originates inside a zsh function.
    /bin/zsh -f "src/tests/$suite.sh" "$@" || exit $?
}
for group in "${selected[@]}"; do
    case "$group" in
        android) print '\n[Android/check]'; /bin/sh src/tests/Android/check.sh ;;
        compatibility) run_fixture_suite Compatibility/check ;;
        gestures) run_fixture_suite Gestures/check; run_fixture_suite Gestures/FiveInputCheck ;;
        native) run_fixture_suite Native/check ;;
        tuning) run_fixture_suite Tuning/check ;;
        audio) run_fixture_suite Audio/check ;;
        keyboard) run_fixture_suite Keyboard/check; run_fixture_suite Keyboard/Mobile/check ;;
        flick) run_fixture_suite Flick/run ;;
        lock) run_fixture_suite Lock/Tablet; run_fixture_suite Lock/StandbyTest/check; run_fixture_suite Lock/Controller ;;
        airplay) run_fixture_suite AirPlay/check --one-tap ;;
        pairing) run_fixture_suite Pairing/run ;;
        identity) run_fixture_suite PairService/check ;;
        # ClientCheck's default path already runs desktop and lock fixtures.
        wireless) run_fixture_suite Wireless/check ;;
    esac
done
if (( ui )); then
    print '\n[Android/ui/check]'
    PATH="$mvn_dir:$PATH" MORK_ANDROID_TEST_CACHE="$cache" MORK_ANDROID_SCREENSHOTS="$work/build/tablet-ui" \
        /bin/sh src/tests/Android/ui/check.sh
fi
print "\nPASS offline groups (${#selected})  ${selected[*]}"
