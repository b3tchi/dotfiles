#!/usr/bin/env bash
# test-idle.sh - kwi3-kwin-idle: the chain nothing-pmos test-idle-suspend.sh checks, plus the RDP ports.
# ~/.config/spacewar/screenoff, lock autolock after that, suspend autosuspend
# after the lock; stages set to off are skipped, suspend always locks first,
# screen off and lock wait for RDP, suspend also for audio. systemctl, pactl,
# ss, kscreen-doctor, dbus-send and sleep are stubs: a stubbed sleep is quick
# and counts the hook's 10 s steps.
# Usage: kwi3-kwin/test-idle.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
S="$here/kwi3-kwin-idle"
pass=0 fail=0
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1)); echo "ok   - $1"
    else
        fail=$((fail + 1)); echo "FAIL - $1: got '$2', wanted '$3'"
    fi
}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/cfg/spacewar"
cat >"$T/bin/systemctl" <<STUB
#!/bin/sh
echo "\$*" >>"$T/events"
STUB
cat >"$T/bin/kscreen-doctor" <<STUB
#!/bin/sh
[ "\$*" = "--dpms off" ] && echo dark >>"$T/events"
STUB
# Lock takes effect unless $T/nolock exists; GetActive reports it.
# As the real one, it sends a signal, which locks nothing, unless told to call.
cat >"$T/bin/dbus-send" <<STUB
#!/bin/sh
case "\$*" in
*--type=method_call*.Lock | *--print-reply*.Lock) echo lock >>"$T/events"; [ -e "$T/nolock" ] || : >"$T/locked" ;;
*.GetActive) [ -e "$T/locked" ] && echo "   boolean true" || echo "   boolean false" ;;
esac
STUB
printf '#!/bin/sh\ncat "%s/sinks" 2>/dev/null\n' "$T" >"$T/bin/pactl"
printf '#!/bin/sh\necho "$*" >>"%s/ss.args"\ncat "%s/rdp" 2>/dev/null\n' "$T" "$T" >"$T/bin/ss"
cat >"$T/bin/sleep" <<STUB
#!/bin/sh
echo "\$1" >>"$T/waits"
exec /bin/sleep 0.02
STUB
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH" XDG_CONFIG_HOME="$T/cfg"
C="$T/cfg/spacewar"
# the three settings: screenoff autolock autosuspend ("-" = no file)
set3() {
    rm -f "$C/screenoff" "$C/autolock" "$C/autosuspend"
    [ "$1" = - ] || echo "$1" >"$C/screenoff"
    [ "$2" = - ] || echo "$2" >"$C/autolock"
    [ "$3" = - ] || echo "$3" >"$C/autosuspend"
}
# 10 s steps the hook took (not the lock wait's half seconds)
waits() { if [ -e "$T/waits" ]; then grep -cx 10 "$T/waits"; else echo 0; fi; }

# Runs the hook briefly; prints what it did, in order, space separated.
hook() {
    rm -f "$T/events" "$T/waits" "$T/locked"
    sh "$S" hook "$@" &
    _p=$!
    /bin/sleep 0.8
    kill "$_p" 2>/dev/null
    wait "$_p" 2>/dev/null
    if [ -e "$T/events" ]; then tr '\n' ' ' <"$T/events" | sed 's/ $//'; else echo none; fi
}

# swayidle starts the hook 30 s in, so each stage waits the rest of its time.
set3 - - -
check "defaults: screen off, lock, suspend" "$(hook)" "dark lock suspend"
check "defaults: off at 1min, suspend 1min later" "$(waits)" "9"

set3 30s 0s 30s
check "lock with the screen" "$(hook)" "dark lock suspend"
check "...suspend 30 s after them" "$(waits)" "3"

set3 30s 30s 30s
check "each stage after the one before" "$(hook)" "dark lock suspend"
check "...30 + 30 + 30 s" "$(waits)" "6"

set3 30s off 30s
check "lock off: suspend still locks first" "$(hook)" "dark lock suspend"
check "...and counts from screen off" "$(waits)" "3"

set3 off off 1min
check "screen off off: no dpms, still locks" "$(hook)" "lock suspend"
check "...suspend counts from idle" "$(waits)" "3"

set3 off 30s 30s
check "screen off off: lock counts from idle" "$(hook)" "lock suspend"
check "...suspend 30 s after the lock" "$(waits)" "3"

set3 30s 30s off
check "suspend off: screen off and lock only" "$(hook)" "dark lock"
[ "$(waits)" -gt 6 ] && check "suspend off: keeps counting" yes yes || check "suspend off: keeps counting" no yes

set3 30s 30s 0s
check "suspend 0s: with the lock" "$(hook)" "dark lock suspend"
check "...30 s after screen off" "$(waits)" "3"

set3 30s off 0s
check "suspend 0s, lock off: with the screen, locks first" "$(hook)" "dark lock suspend"
check "...at once" "$(waits)" "0"

set3 off off 0s
check "suspend 0s with no stage before it: nothing" "$(hook)" "none"

set3 off off off
check "all off: does nothing" "$(hook)" "none"

set3 1min 1min 1hr
check "1hr suspend: not within the run" "$(hook)" "dark lock"

set3 1hr off 30s
check "screen 1hr: suspend 30 s after it, so nothing yet" "$(hook)" "none"

set3 garbage garbage garbage
check "garbage settings: defaults" "$(hook)" "dark lock suspend"
check "...at the default times" "$(waits)" "9"

set3 10min 1hr 5min
check "steps a stage lacks: its default" "$(hook)" "dark lock suspend"
check "...1min, off, 1min" "$(waits)" "9"

set3 30s off 30s
check "hook started later: counts from there" "$(hook 50)" "dark lock suspend"
check "hook started later: fewer steps" "$(waits)" "1"

# Never suspends unlocked.
set3 30s off 30s
: >"$T/nolock"
case $(hook) in *suspend*) r=suspended ;; "dark lock"*) r=retries ;; *) r=other ;; esac
check "lock doesn't take: retries, never suspends" "$r" "retries"
rm -f "$T/nolock"

# Waits: screen off and lock for RDP; suspend for RDP and audio.
set3 30s 30s 30s
echo "0 sink RUNNING" >"$T/sinks"
check "audio playing: screen off and lock, no suspend" "$(hook)" "dark lock"
rm -f "$T/sinks"
echo "conn" >"$T/rdp"
check "RDP connected: nothing" "$(hook)" "none"
rm -f "$T/rdp"
check "RDP: asks for every port here, 3389 to 3392" "$(tail -n 1 "$T/ss.args")" \
    "-Htn state established ( sport >= :3389 and sport <= :3392 )"

# The settings are read again as it waits.
set3 off off off
rm -f "$T/events" "$T/locked"
sh "$S" hook &
p=$!
/bin/sleep 0.2
echo 30s >"$C/autosuspend"
/bin/sleep 0.3
kill "$p" 2>/dev/null
wait "$p" 2>/dev/null
check "off changed to 30s mid-wait: suspends" "$(tr '\n' ' ' <"$T/events" 2>/dev/null | sed 's/ $//')" "lock suspend"

# swayidle is what runs the hook, at the shortest delay, with a resume that kills it.
cat >"$T/bin/swayidle" <<STUB
#!/bin/sh
printf '%s\n' "\$@" >"$T/swayidle.args"
STUB
chmod +x "$T/bin/swayidle"
sh "$S"
check "swayidle: fires at the shortest delay" "$(sed -n 2p "$T/swayidle.args")" "30"
check "swayidle: runs the hook with that time" "$(sed -n 3p "$T/swayidle.args")" "exec $S hook 30"
check "swayidle: resume kills the hook" "$(sed -n 5p "$T/swayidle.args")" "pkill -f '^/bin/sh $S hook'"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
