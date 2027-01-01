#!/system/bin/sh
# Invoked over a live authorized USB session. Only the two validated Xiaomi
# toggles may change. No app installation, root, service or boot entry.
set -u
port=${1:-}
case "$port" in ""|*[!0-9]*|??????*) exit 1;; esac
[ "$port" -gt 1024 ] && [ "$port" -le 65535 ] || exit 1
[ "$(getprop ro.product.device)" = liuqin ] &&
[ "$(getprop ro.product.model)" = 23046RP50C ] &&
[ "$(am get-current-user)" = 0 ] || { echo unsupported; exit 2; }
umask 077
dir=/data/local/tmp/padside.gesture.v1
if [ ! -d "$dir" ];then mkdir -m 700 "$dir" || exit 3;fi
[ ! -L "$dir" ] && [ "$(stat -c %u:%a "$dir")" = "2000:700" ] || exit 3
exec 9<"$dir"
flock -n 0 <&9 || { echo busy;exit 4; }
state=$dir/restore
read3(){ timeout 2 settings --user 0 get system enable_three_gesture </dev/null; }
nav(){ timeout 2 settings get global force_fsg_nav_bar </dev/null; }
mode(){ timeout 2 settings --user 0 get secure navigation_mode </dev/null; }
setnav(){ timeout 2 settings put global force_fsg_nav_bar "$1" </dev/null >/dev/null; }
set3(){ timeout 2 settings --user 0 put system enable_three_gesture "$1" </dev/null >/dev/null; }
# The launcher updates its navigation overlay asynchronously. A single
# successful read after a write can precede an older pending overlay.
normal(){
    stable=0
    for attempt in 1 2 3 4 5 6 7 8 9;do
        v=$(nav) || return 1
        if [ "$v" = 0 ];then setnav 1 || return 1;fi
        sleep 0.23
        if [ "$(nav)" = 1 ] && [ "$(mode)" = 2 ];then
            stable=$((stable+1))
            if [ "$stable" -ge 3 ];then return 0;fi
        else stable=0;fi
    done
    return 1
}
restore(){
    [ -f "$state" ] || return 0
    [ ! -L "$state" ] && read -r tag old3 oldnav <"$state" || return 1
    case "$tag:$old3:$oldnav" in
        buttons:[01]:[01]) ;;
        [01]:0:|[01]:1:|[01]:null:)
            # Restore a pending 2.13.0 build 48 transaction on upgrade only.
            old4=$old3;old3=$tag;oldnav=0
            if [ "$old4" != 1 ] && [ "$(timeout 2 settings get global multi_finger_slide </dev/null)" = 1 ];then
                if [ "$old4" = null ];then
                    timeout 2 settings delete global multi_finger_slide </dev/null >/dev/null || return 1
                else timeout 2 settings put global multi_finger_slide 0 </dev/null >/dev/null || return 1;fi
                [ "$(timeout 2 settings get global multi_finger_slide </dev/null)" = "$old4" ] || return 1
            fi
            ;;
        *) return 1;;
    esac
    # Restore both, even if the other service is temporarily unavailable.
    ok=1
    if [ "$old3" = 1 ];then
        t=$(read3) || ok=0
        if [ "$t" = 0 ];then set3 1 && [ "$(read3)" = 1 ] || ok=0
        elif [ "$t" != 1 ];then ok=0;fi
    fi
    if [ "$oldnav" = 1 ];then normal || ok=0;fi
    [ "$ok" = 1 ] && rm -f "$state"
}
front(){
    # Android unregisters this receiver on pause. Require a visible frame
    # on our exact USB viewer port, window focus, and an unlocked tablet.
    # 37 is the viewer's own focused Bluetooth chooser. Only preserve a
    # lease already held. Its dialog cannot start or reapply the changes.
    expected=36
    if [ "${1:-}" = renew ] && [ -f "$state" ];then expected='3[67]';fi
    timeout 1 am broadcast --user 0 --receiver-registered-only -a local.padside.touch.CHECK_GESTURES -p local.padside.touch --ei port "$port" </dev/null 2>/dev/null | grep -Eq "^Broadcast completed: result=$expected$"
}
recreating(){
    # Changing the system navigation overlay recreates DisplayActivity.
    # During that transition require this exact app to retain focus. Never
    # grant a new lease this way, and recheck the new USB frame afterwards.
    timeout 1 dumpsys window displays </dev/null 2>/dev/null |
        grep 'mFocusedApp=.* u0 local.padside.touch/.DisplayActivity ' >/dev/null
}
apply(){
    a=$(read3) && b=$(nav) && c=$(mode) || return 1
    case "$a:$b:$c" in [01]:1:2|[01]:0:0) ;; *) return 1;; esac
    front || return 2
    [ ! -L "$state" ] && tmp=$(mktemp "$dir/current.XXXXXX") || return 1
    echo "buttons $a $b" >"$tmp" && mv -f "$tmp" "$state" || return 1
    if [ "$a" = 1 ];then set3 0 || return 1;fi
    if [ "$b" = 1 ];then
        front || return 2
        setnav 0 || return 1
        match=0
        for attempt in 1 2 3 4 5 6 7 8 9 10 11 12;do
            sleep 0.13
            if front;then
                if [ "$(nav)" = 0 ] && [ "$(mode)" = 0 ];then
                    match=$((match+1))
                    if [ "$match" -ge 3 ];then break;fi
                else match=0;fi
            else
                match=0
                recreating || return 2
            fi
        done
        [ "$match" -ge 3 ] || return 1
    fi
    [ "$(read3)" = 0 ] && [ "$(nav)" = 0 ] && [ "$(mode)" = 0 ] || return 1
    timeout 1 dumpsys window policy </dev/null | grep -A27 MiuiMultiFingerGestureManager |grep -q 'mEnable = false' || return 1
    front || return 2
}
trap '' PIPE
trap 'exit 0' HUP INT TERM
trap 'restore || echo recovery' EXIT
restore || { echo recovery; exit 5; }
[ "$(getprop ro.build.version.incremental)" = OS3.0.7.0.VMYCNXM ] || { echo unsupported; exit 2; }
echo idle
checks=0
while read -r -t 2 beat && [ "$beat" = live ];do
    if front renew;then
        if [ ! -f "$state" ];then
            echo adjusting
            apply;result=$?
            if [ "$result" = 0 ];then checks=0;echo active
            elif [ "$result" = 2 ];then restore || exit 5;echo idle
            else restore || exit 5;echo blocked;exit 6;fi
        else
            checks=$((checks+1))
            if [ "$checks" -ge 10 ];then
                checks=0
                if [ "$(read3)" != 0 ] || [ "$(nav)" != 0 ] || [ "$(mode)" != 0 ];then
                    restore || exit 5;echo changed;exit 7
                fi
            fi
        fi
    elif [ -f "$state" ];then
        echo releasing
        restore || { echo recovery;exit 5; }
        echo idle
    fi
done
restore || { echo recovery;exit 5; }
echo restored
