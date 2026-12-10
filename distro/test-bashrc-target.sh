#!/usr/bin/env bash
# test-bashrc-target.sh - bashrc's wait for $TMUX_TARGET_FILE (2026-12-10).
#
# wm-launch-terminal starts the terminal before its tmux target is known and
# writes the target to $TMUX_TARGET_FILE once it is. bashrc waits for that
# file and attaches to what it names; an empty file means the launcher
# failed and bashrc makes its own pick at once. This runs the block itself,
# read out of distro/bashrc (not restated), in a bash of its own.
#
#   distro/test-bashrc-target.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
pass=0 fail=0
check() { if [ "$2" = "$3" ]; then pass=$((pass + 1)); echo "ok   - $1"; else fail=$((fail + 1)); echo "FAIL - $1: got '$2', wanted '$3'"; fi; }

# the block: from its first comment line to the `fi` that closes it
awk '/# wm-launch-terminal starts the terminal BEFORE/{f=1} f{print} f&&/^\tfi$/{exit}' "$here/bashrc" >"$T/block.sh"
grep -q 'TMUX_TARGET_FILE' "$T/block.sh" && check "the block is in bashrc" yes yes || { check "the block is in bashrc" no yes; exit 1; }

# run [VAR=VALUE...]: the block in a fresh bash; prints TMUX_TARGET, whether
# TMUX_TARGET_FILE is still set, and how long it took (ms)
run() {
    env "$@" bash -c '
        s=$(date +%s%3N)
        . "'"$T"'/block.sh"
        e=$(date +%s%3N)
        echo "target=${TMUX_TARGET:-}|file_var=${TMUX_TARGET_FILE:-unset}|ms=$((e - s))"
    '
}
field() { printf '%s' "$1" | tr '|' '\n' | sed -n "s/^$2=//p"; }

# a target written 300 ms after the shell started
F="$T/t1"
( sleep 0.3; printf 'sess-kwi3' >"$F.new"; mv "$F.new" "$F" ) &
out=$(run TMUX_TARGET_FILE="$F")
wait
check "a late target is waited for and used" "$(field "$out" target)" "sess-kwi3"
ms=$(field "$out" ms)
[ "$ms" -ge 250 ] && [ "$ms" -lt 2000 ] && check "... after about the 300 ms it took ($ms ms)" ok ok || check "... waited ${ms} ms" bad ok
check "... the file is removed" "$([ -e "$F" ] && echo left || echo gone)" "gone"
check "... and TMUX_TARGET_FILE unset" "$(field "$out" file_var)" "unset"

# an empty file: the launcher failed - no target, no wait
F="$T/t2"; : >"$F"
out=$(run TMUX_TARGET_FILE="$F")
check "an empty file: no target" "$(field "$out" target)" ""
[ "$(field "$out" ms)" -lt 500 ] && check "... at once ($(field "$out" ms) ms)" ok ok || check "... took $(field "$out" ms) ms" bad ok

# a thin_ target passes through as written (bashrc attaches it with -L thin)
F="$T/t3"; printf 'thin_remote_1' >"$F"
out=$(run TMUX_TARGET_FILE="$F")
check "a thin_ target as written" "$(field "$out" target)" "thin_remote_1"

# TMUX_TARGET already given (--session, tmux-ssh, sway-restore): the file is
# not even looked at
F="$T/t4"; printf 'from-file' >"$F"
out=$(run TMUX_TARGET=given TMUX_TARGET_FILE="$F")
check "TMUX_TARGET given wins over the file" "$(field "$out" target)" "given"
check "... and the file is left alone" "$([ -e "$F" ] && echo left || echo gone)" "left"

# no TMUX_TARGET_FILE at all: nothing changes
out=$(run)
check "no file named: no target, no wait" "$(field "$out" target)|$([ "$(field "$out" ms)" -lt 500 ] && echo fast)" "|fast"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
