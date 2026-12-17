#!/bin/sh
# test-askpass.sh — suite for cmdline/qs-askpass.nu (sp049 task 7, ft022).
#
# SAFETY: private XDG_RUNTIME_DIR under a temp dir (never the real
# qs-cmdline); a FAKE `quickshell` on PATH; no real sudo, no real quickshell.
# Only processes started here are signalled, by recorded pid.
set -u
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ASK="$HERE/cmdline/qs-askpass.nu"
T="$(mktemp -d)"
PASS=0; FAIL=0; PIDS=""
ORIG_PATH="$PATH"
REAL_QS="$(command -v quickshell 2>/dev/null)"
XVFB="${XVFB:-Xvfb}"; XDOTOOL="${XDOTOOL:-xdotool}"
SELFTEST="${SELFTEST:-0}"
XVFB_PID=; QS_PID=; E2E_SOCK="qs-askpass-e2e-$$"
cleanup() {
  for p in $PIDS; do kill "$p" 2>/dev/null; done
  [ -n "${QS_PID:-}" ] && kill "$QS_PID" >/dev/null 2>&1
  [ -n "${XVFB_PID:-}" ] && kill "$XVFB_PID" >/dev/null 2>&1
  tmux -L "$E2E_SOCK" kill-server >/dev/null 2>&1
  rm -rf "$T" "${DT:-}"
}
trap cleanup EXIT
ok()   { PASS=$((PASS+1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf 'FAIL %s%s\n' "$1" "${2:+ — $2}"; }

mkdir -p "$T/bin" "$T/xdg/qs-cmdline"
export XDG_RUNTIME_DIR="$T/xdg"
D="$XDG_RUNTIME_DIR/qs-cmdline"
echo 4242 > "$D/owner"
export QS_FAKE_LOG="$T/argv.log"

# Fake quickshell: logs argv; per QS_FAKE_MODE feeds the FIFO (last arg) from
# a detached writer (stdout/stderr closed so it never holds our pipe).
#   answer: QS_FAKE_SECRET (env, not argv) after QS_FAKE_DELAY s
#   perfifo: secret "pw-<fifo basename>"   empty: opens+closes
#   none: never writes   fail: exit 1   hang: never returns
cat > "$T/bin/quickshell" <<'FQ'
#!/bin/sh
echo "$*" >> "$QS_FAKE_LOG"
for a; do fifo=$a; done
case "${QS_FAKE_MODE:-answer}" in
  fail) exit 1 ;;
  hang) exec sleep 1000 ;;
  none) exit 0 ;;
  empty) ( : > "$fifo" ) >/dev/null 2>&1 & ;;
  perfifo) ( sleep "${QS_FAKE_DELAY:-0}"; printf 'pw-%s' "$(basename "$fifo")" > "$fifo" ) >/dev/null 2>&1 & ;;
  *) ( sleep "${QS_FAKE_DELAY:-0}"; printf '%s' "$QS_FAKE_SECRET" > "$fifo" ) >/dev/null 2>&1 & ;;
esac
exit 0
FQ
chmod +x "$T/bin/quickshell"
export PATH="$T/bin:$PATH"

run() { "$ASK" "$@" 2>"$T/err"; }
nofifo() { [ -z "$(ls "$D" | grep '^ask-')" ]; }

# answer-printed: byte exact incl. spaces + unicode + trailing spaces
SEC='  p ä ö é ✓ pw  '
: > "$T/argv.log"
out=$(QS_FAKE_SECRET="$SEC" run "[sudo] password for jan:"; echo "rc=$?")
want=$(printf '%s\nrc=0' "$SEC")
[ "$out" = "$want" ] && ok answer-printed || fail answer-printed "got: $out"
grep -q -- "--pid 4242 call cmdline askpass \[sudo\] password for jan: $D/ask-" "$T/argv.log" \
  && ok ipc-contract || fail ipc-contract "$(cat "$T/argv.log")"
nofifo && ok fifo-removed || fail fifo-removed

# stdout is exactly secret + one newline
n=$(QS_FAKE_SECRET="$SEC" "$ASK" x 2>/dev/null | od -An -c | tr -d ' \n')
exp=$(printf '%s\n' "$SEC" | od -An -c | tr -d ' \n')
[ "$n" = "$exp" ] && ok stdout-bytes || fail stdout-bytes

# empty-is-failure
QS_FAKE_MODE=empty run p >"$T/o"; rc=$?; cp "$T/err" "$T/e"
[ "$rc" = 1 ] && [ ! -s "$T/o" ] && nofifo && ok empty-is-failure || fail empty-is-failure "rc=$rc"
# empty-is-silent (user 2026-12-12): a cancelled prompt prints no warning
[ ! -s "$T/e" ] && ok empty-is-silent || fail empty-is-silent "stderr=[$(cat "$T/e")]"

# timeout: nothing written -> exit 1, fifo gone, bounded
s=$(date +%s)
QS_FAKE_MODE=none QS_ASKPASS_TIMEOUT=1 run p >"$T/o"; rc=$?
e=$(( $(date +%s) - s ))
[ "$rc" = 1 ] && [ "$e" -le 4 ] && nofifo && ok timeout || fail timeout "rc=$rc t=${e}s"

# no-owner-fast-fail
mv "$D/owner" "$D/owner.bak"
s=$(date +%s); run p >"$T/o"; rc=$?; e=$(( $(date +%s) - s ))
[ "$rc" = 1 ] && [ "$e" -le 5 ] && [ "$(wc -l < "$T/err")" = 1 ] && ok no-owner-fast-fail || fail no-owner-fast-fail "rc=$rc t=$e"
mv "$D/owner.bak" "$D/owner"

# ipc failure (stale owner) -> exit 1, fifo gone, one stderr line
QS_FAKE_MODE=fail run p >"$T/o"; rc=$?
[ "$rc" = 1 ] && nofifo && [ "$(wc -l < "$T/err")" = 1 ] && ok ipc-failure || fail ipc-failure "rc=$rc"

# XDG_RUNTIME_DIR unset
( unset XDG_RUNTIME_DIR; "$ASK" p >/dev/null 2>"$T/err" ); rc=$?
[ "$rc" = 1 ] && [ -s "$T/err" ] && ok xdg-unset || fail xdg-unset "rc=$rc"

# perms + no-secret-in-argv: sample while blocked (writer delayed 2s)
chmod 0755 "$D"
SECRET2='zq-unique-secret-8c1f'
QS_FAKE_SECRET="$SECRET2" QS_FAKE_DELAY=2 "$ASK" p >"$T/o" 2>/dev/null &
AP=$!; PIDS="$PIDS $AP"
sleep 1
f=$(ls "$D" | grep '^ask-' | head -1)
dm=$(stat -c %a "$D"); fm=$(stat -c %a "$D/$f" 2>/dev/null)
[ "$dm" = 700 ] && ok dir-0700 || fail dir-0700 "$dm"
[ "$fm" = 600 ] && [ -p "$D/$f" ] && ok fifo-0600 || fail fifo-0600 "$fm"
ps -eo args > "$T/ps1"
wait "$AP"
ps -eo args > "$T/ps2"
grep -qF "$SECRET2" "$T/ps1" "$T/ps2" "$T/argv.log" && fail no-secret-in-argv || ok no-secret-in-argv
[ "$(cat "$T/o")" = "$SECRET2" ] && ok blocked-then-answer || fail blocked-then-answer
# secret in no regular file under the runtime dir / temp tree (fake env aside)
grep -rlF "$SECRET2" "$XDG_RUNTIME_DIR" "$T/err" 2>/dev/null | grep -q . && fail no-secret-in-files || ok no-secret-in-files

# concurrent-two: distinct fifos, each gets its own answer
QS_FAKE_MODE=perfifo QS_FAKE_DELAY=1 "$ASK" a >"$T/o1" 2>/dev/null & P1=$!
QS_FAKE_MODE=perfifo QS_FAKE_DELAY=1 "$ASK" b >"$T/o2" 2>/dev/null & P2=$!
PIDS="$PIDS $P1 $P2"
wait "$P1"; r1=$?; wait "$P2"; r2=$?
[ "$r1" = 0 ] && [ "$r2" = 0 ] && [ "$(cat "$T/o1")" = "pw-ask-$P1" ] && [ "$(cat "$T/o2")" = "pw-ask-$P2" ] \
  && nofifo && ok concurrent-two || fail concurrent-two "$(cat "$T/o1") / $(cat "$T/o2")"

# signal-cleans-fifo: TERM / HUP the askpass (nu) pid while it blocks on the
# FIFO -> within ~1.5 s the FIFO is gone and no process (reader, helper) still
# names it in its argv. Only $AP (started here) is signalled.
sig_cleans() {
  name=$1; sig=$2
  QS_FAKE_MODE=none QS_ASKPASS_TIMEOUT=20 "$ASK" p >/dev/null 2>&1 &
  AP=$!; PIDS="$PIDS $AP"
  f="$D/ask-$AP"; i=0
  while [ ! -p "$f" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i+1)); done
  sleep 0.5   # let the reader open the FIFO
  if [ ! -p "$f" ]; then fail "$name" "fifo never appeared"; return; fi
  kill "-$sig" "$AP"
  i=0
  while [ "$i" -lt 15 ]; do
    if [ ! -e "$f" ] && ! ps -eo args | grep -F -- "$f" | grep -vq grep; then break; fi
    sleep 0.1; i=$((i+1))
  done
  left=$(ps -eo pid,args | grep -F -- "$f" | grep -v grep)
  [ ! -e "$f" ] && [ -z "$left" ] && ok "$name" || fail "$name" "fifo=$([ -e "$f" ] && echo left || echo gone) procs=[$left]"
}
sig_cleans term-cleans-fifo TERM
sig_cleans hup-cleans-fifo HUP

# sweep: stale ask-<deadpid> FIFOs removed; live-pid FIFO, regular files and
# symlinks (even to a FIFO) left alone.
true & DEAD=$!; wait "$DEAD"
mkfifo "$D/ask-$DEAD"
mkfifo "$D/ask-$$"
echo keep > "$D/ask-$((DEAD+0))0"     # regular file, dead-looking pid
[ -e "/proc/$((DEAD+0))0" ] && fail sweep-setup "pid ${DEAD}0 alive"
mkfifo "$T/target.fifo"
ln -s "$T/target.fifo" "$D/ask-${DEAD}1"
QS_FAKE_SECRET=x run p >/dev/null
[ ! -e "$D/ask-$DEAD" ] && ok sweep-removes-dead-fifo || fail sweep-removes-dead-fifo
[ -p "$D/ask-$$" ] && ok sweep-keeps-live-pid || fail sweep-keeps-live-pid
[ -f "$D/ask-${DEAD}0" ] && ok sweep-keeps-regular-file || fail sweep-keeps-regular-file
[ -L "$D/ask-${DEAD}1" ] && [ -p "$T/target.fifo" ] && ok sweep-skips-symlink || fail sweep-skips-symlink
rm -f "$D/ask-$$" "$D/ask-${DEAD}0" "$D/ask-${DEAD}1"

# ipc-hang-bounded: quickshell ipc never returns -> exit 1 within 5 s, no fifo
s=$(date +%s%N)
QS_FAKE_MODE=hang run p >"$T/o"; rc=$?
ms=$(( ($(date +%s%N) - s) / 1000000 ))
[ "$rc" = 1 ] && [ "$ms" -lt 5000 ] && nofifo && ok ipc-hang-bounded || fail ipc-hang-bounded "rc=$rc t=${ms}ms"


# ===================================== Cmdline.qml secret WRITER (task 9) ===
# The dialog hands the secret to `sh -c <W> sh <fifo>` on stdin. <W> is read
# out of Cmdline.qml (the line after `"timeout", "3", "sh", "-c",`), so these
# cases test the shipped writer, not a copy. It must never put the secret into
# a regular file.
QML_FILE="${CMDLINE_QML:-$HERE/config/Cmdline.qml}"
W=$(sed -n "/\"timeout\", \"3\", \"sh\", \"-c\",\$/{n;s/^ *'\\(.*\\)',.*/\\1/p;}" "$QML_FILE")
[ "$(printf '%s\n' "$W" | wc -l)" = 1 ] || W=""   # exactly one writer
WD="$T/writer"; mkdir -p "$WD"
if [ -z "$W" ]; then fail writer-extract "no writer script found in $QML_FILE"; else
WSEC="writer-secret-$$-${RANDOM:-0}"
# delivers to a FIFO
mkfifo "$WD/f"; ( cat "$WD/f" > "$WD/got" ) & RP=$!; PIDS="$PIDS $RP"
printf '%s' "$WSEC" | timeout 3 sh -c "$W" sh "$WD/f"; rc=$?; wait "$RP"
[ "$rc" = 0 ] && [ "$(cat "$WD/got")" = "$WSEC" ] && ok writer-delivers-to-fifo || fail writer-delivers-to-fifo "rc=$rc"
rm -f "$WD/f" "$WD/got"
# a regular file at the fifo path is refused untouched
echo keep > "$WD/reg"
printf '%s' "$WSEC" | timeout 3 sh -c "$W" sh "$WD/reg" 2>/dev/null; rc=$?
[ "$rc" != 0 ] && [ "$(cat "$WD/reg")" = keep ] && ok writer-refuses-regular-file || fail writer-refuses-regular-file "rc=$rc content=[$(cat "$WD/reg")]"
# a vanished fifo path: non-zero exit, secret in no file
printf '%s' "$WSEC" | timeout 3 sh -c "$W" sh "$WD/gone" 2>/dev/null; rc=$?
[ "$rc" != 0 ] && ! grep -qF "$WSEC" "$WD/gone" 2>/dev/null && ok writer-vanished-path-no-secret || fail writer-vanished-path-no-secret "rc=$rc"
rm -f "$WD/reg" "$WD/gone"

# writer-race-no-leak: a toggler makes the FIFO appear and vanish (askpass's
# timeout `rm -f`) while the writer runs, LANES x RACE_N times. A check-then-
# open writer (`[ -p ] && cat >`) loses this race and leaves a regular file
# holding the secret (~1 in 150 here). Each lane: own dir, own toggler.
RACE_N="${RACE_N:-600}"; LANES=4
race_lane() {   # $1 = lane dir; prints the number of leaked secrets
  _f="$1/ask-race"
  ( while [ ! -e "$1/stop" ]; do
      if mkfifo "$_f" 2>/dev/null; then exec 3<>"$_f"; rm -f "$_f"; exec 3<&-; fi
    done ) & _tg=$!
  _leak=0; _i=0
  while [ "$_i" -lt "$RACE_N" ]; do
    printf '%s' "$WSEC" | timeout 0.5 sh -c "$W" sh "$_f" 2>/dev/null
    if [ -f "$_f" ]; then
      grep -qF "$WSEC" "$_f" 2>/dev/null && _leak=$((_leak+1))
      rm -f "$_f"
    fi
    _i=$((_i+1))
  done
  : > "$1/stop"; wait "$_tg"
  grep -rlF "$WSEC" "$1" 2>/dev/null | grep -q . && _leak=$((_leak+1))
  echo "$_leak"
}
l=1; RPIDS=
while [ "$l" -le "$LANES" ]; do
  mkdir -p "$WD/lane$l"; race_lane "$WD/lane$l" > "$WD/lane$l.n" & RPIDS="$RPIDS $!"; l=$((l+1))
done
PIDS="$PIDS $RPIDS"
for p in $RPIDS; do wait "$p"; done
leaks=$(cat "$WD"/lane*.n | awk '{s+=$1} END {print s+0}')
[ "$leaks" = 0 ] && ok writer-race-no-leak || fail writer-race-no-leak "$leaks/$((RACE_N*LANES)) runs left the secret in a regular file"
fi


# ============================================ END-TO-END (task 9, ft022) ===
# Real quickshell (Cmdline.qml) under Xvfb + private tmux socket (sh pane) +
# a FAKE sudo that runs $SUDO_ASKPASS and prints GOT:<len>. Real sudo is never
# invoked. Leak scenarios sample ps / pane / history files for the secret.
# env: SELFTEST=1 (expected values deliberately wrong -> must FAIL)
#      XVFB= XDOTOOL= TEST_DISPLAY= CMDLINE_QML=
# A known command + arg (a leaked line would make carapace spawn), unique per
# run so no foreign process (an editor, an agent's shell) can carry it.
SECRET="nmcli c Zx9-leak-$$-${RANDOM:-0}$(date +%N)"
if ! command -v "$XVFB" >/dev/null 2>&1 || ! command -v "$XDOTOOL" >/dev/null 2>&1 \
   || [ -z "$REAL_QS" ] || ! command -v tmux >/dev/null 2>&1 || ! command -v nu >/dev/null 2>&1; then
  printf 'skip end-to-end section (need Xvfb, xdotool, quickshell, tmux, nu)\n'
else
DT="$(mktemp -d /tmp/qs-askpass-e2e.XXXXXX)"
PSD="$(mktemp -d /tmp/qs-askpass-ps.XXXXXX)"   # ps samples live OUTSIDE $DT
DCFG="$DT/cfg"; DRUN="$DT/run"; DSTATE="$DT/state"; EBIN="$DT/bin"; STUB="$DT/stub"
mkdir -p "$DCFG" "$DRUN" "$DSTATE/quickshell" "$EBIN" "$STUB" "$DT/cache" "$DT/home"
chmod 700 "$DRUN"
ln -s "$HERE/config/Common" "$DCFG/Common"
ln -s "${CMDLINE_QML:-$HERE/config/Cmdline.qml}" "$DCFG/Cmdline.qml"
ln -s "$REAL_QS" "$EBIN/quickshell"
cat > "$EBIN/carapace" <<SH
#!/bin/sh
echo "\$*" >> "$STUB/carapace.log"
if [ "\$1" = "--list" ]; then printf '{"nmcli":[{"name":"nmcli"}]}\\n'; exit 0; fi
printf '{"values":[{"value":"connection","description":"Manage connections"}],"nospace":""}\\n'
SH
# fake sudo: once = one ask; retry = first answer rejected, ask again
cat > "$EBIN/sudo" <<'SH'
#!/bin/sh
tries=1; [ "${FAKE_SUDO_MODE:-once}" = retry ] && tries=2
i=1
while [ "$i" -le "$tries" ]; do
  pw=$("$SUDO_ASKPASS" "[sudo] password for t:") || { echo "SUDO-FAILED"; exit 1; }
  [ "$i" -lt "$tries" ] && echo "Sorry, try again."
  i=$((i+1))
done
echo "GOT:${#pw}"
SH
chmod +x "$EBIN/carapace" "$EBIN/sudo"
: > "$STUB/carapace.log"

cat > "$DCFG/shell.qml" <<'QML'
import Quickshell
import Quickshell.Io
import QtQuick

ShellRoot {
  Cmdline { id: dlg }
  IpcHandler {
    target: "cmdlinetest"
    function out(): string { return dlg.outputHtml }
    function inp(): string { return dlg.inputText }
    function shown(): string { return dlg.shown ? "1" : "0" }
    function masked(): string { return dlg.masked ? "1" : "0" }
    function placeholder(): string { return dlg.placeholderText }
    function status(): string { return dlg.statusText }
    function outvis(): string { return dlg.outputVisible ? "1" : "0" }
  }
}
QML

XVFB_PID=; DPY="${TEST_DISPLAY:-}"
if [ -z "$DPY" ]; then
  "$XVFB" -displayfd 3 -screen 0 1600x900x24 3>"$DT/xvfb.dpy" >"$DT/xvfb.log" 2>&1 &
  XVFB_PID=$!
  _n=; _i=0
  while [ $_i -lt 40 ]; do
    _n="$(tr -dc '0-9' < "$DT/xvfb.dpy" 2>/dev/null)"; [ -n "$_n" ] && break
    kill -0 "$XVFB_PID" 2>/dev/null || break
    sleep 0.25; _i=$((_i+1))
  done
  [ -n "$_n" ] && DPY=":$_n"
  # WSLg: /tmp/.X11-unix is read-only, so retry on the abstract socket only
  # (as in test-cmdline.sh)
  _n=90
  while [ -z "$DPY" ] && [ $_n -lt 100 ]; do
    "${XVFB:-Xvfb}" ":$_n" -nolisten unix -screen 0 1080x2400x24 >"$DT/xvfb.log" 2>&1 &
    XVFB_PID=$!; sleep 1
    if kill -0 "$XVFB_PID" 2>/dev/null; then DPY=":$_n"; else _n=$((_n+1)); fi
  done
fi
if [ -z "$DPY" ]; then fail e2e-xvfb "no display"; else
# ONE environment for quickshell, the tmux server (=> the pane) and ipc calls
E2E_ENV() { env -u SWAYSOCK -u KWI3SOCK -u WAYLAND_DISPLAY \
  DISPLAY="$DPY" QT_QPA_PLATFORM=xcb PATH="$EBIN:$ORIG_PATH" HOME="$DT/home" \
  XDG_CONFIG_HOME="$DCFG" XDG_RUNTIME_DIR="$DRUN" XDG_CACHE_HOME="$DT/cache" \
  XDG_STATE_HOME="$DSTATE" QS_CMDLINE_TMUX="-L$E2E_SOCK -f /dev/null" \
  QS_CMDLINE_SHELL="env ENV= PATH=$EBIN:$ORIG_PATH SUDO_ASKPASS=$ASK sh" \
  QS_CMDLINE_SH="$HERE/qs-cmdline.sh" SUDO_ASKPASS="$ASK" "$@"; }
E2E_ENV sh "$HERE/qs-cmdline.sh" session   # tmux server starts with E2E env
E2E_ENV sh -c 'echo $$ > "$1"; exec "$2" -p "$3"' sh "$DT/qs.pid" "$REAL_QS" "$DCFG" >"$DT/qs.out" 2>&1 &
_i=0; while [ ! -s "$DT/qs.pid" ] && [ $_i -lt 50 ]; do sleep 0.1; _i=$((_i+1)); done
QS_PID="$(cat "$DT/qs.pid" 2>/dev/null)"

qipc() { E2E_ENV "$REAL_QS" ipc --pid "$QS_PID" "$@" 2>/dev/null; }
dx()  { env DISPLAY="$DPY" "$XDOTOOL" "$@" 2>/dev/null; }
key() { dx key "$@"; sleep 0.25; }
typ() { dx type --delay 25 "$1"; sleep 0.3; }
cap() { E2E_ENV sh "$HERE/qs-cmdline.sh" capture; }
wait_cap() { _t=0; while [ $_t -lt $(( ${2:-5} * 10 )) ]; do
  cap | grep -qF -- "$1" && return 0; sleep 0.1; _t=$((_t+1)); done; return 1; }
wait_ipc() { _t=0; while [ $_t -lt $(( ${3:-5} * 10 )) ]; do
  [ "$(qipc call cmdlinetest "$1")" = "$2" ] && return 0; sleep 0.1; _t=$((_t+1)); done; return 1; }
winid() { dx search --onlyvisible --name '^qs-cmdline$' | head -1; }
# run a command line in the dialog, wait until it is sent
# (Ctrl+R first: in the default history search Enter runs the best match, not
# the typed line)
run_line() { key ctrl+r; typ "$1"; key Return; }

_up=; _i=0
while [ $_i -lt 60 ]; do qipc show | grep -q cmdlinetest && { _up=1; break; }; sleep 0.5; _i=$((_i+1)); done
if [ -z "$_up" ]; then fail e2e-boot "quickshell never exposed cmdlinetest"; tail -5 "$DT/qs.out"; else
qipc call cmdline toggle >/dev/null
_w=; _i=0; while [ $_i -lt 30 ]; do _w="$(winid)"; [ -n "$_w" ] && break; sleep 0.2; _i=$((_i+1)); done
[ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.5

PH="[sudo] password for t: (sudo)"

# GUARD: the pane must resolve `sudo` to the FAKE before any sudo line runs.
# Real sudo must never be reachable from this section.
run_line 'echo SUDOPATH=$(command -v sudo)-END'
if ! wait_cap "SUDOPATH=$EBIN/sudo-END" 5; then
  fail e2e-path-guard "pane sudo is not the fake: $(cap | grep SUDOPATH | tail -1)"
else

# ---- secret-reaches-sudo + leak scenarios in one run -----------------------
run_line 'sudo'
wait_ipc masked 1 6 && mk=y || mk=n
sleep 1; : > "$STUB/carapace.log"          # drain unmasked-typing carapace calls
EXP_PH="$PH"; [ "$SELFTEST" = 1 ] && EXP_PH="wrong"
[ "$mk" = y ] && [ "$(qipc call cmdlinetest placeholder)" = "$EXP_PH" ] && ok masked-prompt-placeholder \
  || fail masked-prompt-placeholder "masked=$mk ph=[$(qipc call cmdlinetest placeholder)]"
typ "$SECRET"
sleep 1.2
[ ! -s "$STUB/carapace.log" ] && ok carapace-silent-while-masked \
  || fail carapace-silent-while-masked "$(cat "$STUB/carapace.log")"
# sample ps through the whole write window: only processes of THIS test tree
# (descendants of quickshell -> the secret writer, and of the private tmux
# server -> pane, fake sudo, askpass), not the whole system.
TMUX_PID="$(tmux -L "$E2E_SOCK" display-message -p '#{pid}' 2>/dev/null)"
( _k=0; while [ $_k -lt 60 ]; do
    ps -eo pid=,ppid=,args= 2>/dev/null | awk -v roots="$QS_PID ${TMUX_PID:-x}" '
      BEGIN { n = split(roots, r, " "); for (i = 1; i <= n; i++) keep[r[i]] = 1 }
      { pid[NR] = $1; pp[NR] = $2; line[NR] = $0 }
      END { do { ch = 0; for (i = 1; i <= NR; i++)
                   if (!(pid[i] in keep) && (pp[i] in keep)) { keep[pid[i]] = 1; ch = 1 } } while (ch)
            for (i = 1; i <= NR; i++) if (pid[i] in keep) print line[i] }' >> "$PSD/ps.log"
    sleep 0.05; _k=$((_k+1)); done ) &
PSP=$!; PIDS="$PIDS $PSP"
sleep 0.2
key Return
EXP_GOT="GOT:${#SECRET}"; [ "$SELFTEST" = 1 ] && EXP_GOT="GOT:999"
if wait_cap "$EXP_GOT" 6; then ok secret-reaches-sudo; else fail secret-reaches-sudo "pane lacks $EXP_GOT"; fi
wait "$PSP" 2>/dev/null
wait_ipc masked 0 3 && [ "$(qipc call cmdlinetest inp)" = "" ] && ok masked-cleared-after-answer \
  || fail masked-cleared-after-answer
cap > "$DT/pane.txt"
if [ "$SELFTEST" = 1 ]; then echo "$SECRET" >> "$DT/pane.txt"; fi
grep -qF "$SECRET" "$DT/pane.txt" && fail secret-not-in-pane || ok secret-not-in-pane
[ "$SELFTEST" = 1 ] && echo "$SECRET" >> "$PSD/ps.log"
if grep -qF "$SECRET" "$PSD/ps.log"; then fail secret-not-in-ps "$(grep -F "$SECRET" "$PSD/ps.log" | sort -u | head -3 | cut -c1-200)"; else ok secret-not-in-ps; fi
# history: dialog history, any file in the private tree except the test's own
HF="$DSTATE/quickshell/cmdline-history"
[ "$SELFTEST" = 1 ] && echo "$SECRET" >> "$HF"
if grep -rlF "$SECRET" "$DSTATE" "$DT/home" "$DRUN" "$STUB" 2>/dev/null | grep -q .; then
  fail secret-not-in-history "$(grep -rlF "$SECRET" "$DSTATE" "$DT/home" "$DRUN" "$STUB" 2>/dev/null)"
else ok secret-not-in-history; fi
grep -qxF 'sudo' "$HF" && ok history-has-command-not-secret || fail history-has-command-not-secret
grep -qF "$SECRET" "$DT/qs.out" && fail secret-not-in-qs-log || ok secret-not-in-qs-log

# ---- esc-cancels ------------------------------------------------------------
run_line 'sudo'
wait_ipc masked 1 6; sleep 0.3
typ "abc"; key Escape
if wait_cap "SUDO-FAILED" 6 && wait_ipc masked 0 3 && [ "$(qipc call cmdlinetest shown)" = 1 ]; then
  ok esc-cancels
else fail esc-cancels "masked=$(qipc call cmdlinetest masked)"; fi
# esc-cancel-is-silent (user 2026-12-12): no "exit 1" status and no output
# area (sudo's "authentication required") after the user cancels
sleep 0.6
_cs="$(qipc call cmdlinetest status)"; _co="$(qipc call cmdlinetest outvis)"
if [ "$_cs" = "" ] && [ "$_co" = 0 ]; then ok esc-cancel-is-silent
else fail esc-cancel-is-silent "status=[$_cs] outputVisible=$_co"; fi

# ---- hide-while-masked counts as Esc ---------------------------------------
: > "$DT/mark"
run_line 'echo hm-$((1+1)); sudo'
wait_ipc masked 1 6; sleep 0.3
qipc call cmdline toggle >/dev/null
if wait_ipc shown 0 3 && wait_cap "SUDO-FAILED" 6 && wait_ipc masked 0 3; then ok hide-while-masked-cancels
else fail hide-while-masked-cancels "shown=$(qipc call cmdlinetest shown)"; fi
qipc call cmdline toggle >/dev/null; sleep 0.5
_w="$(winid)"; [ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.4

# ---- retry-reprompts --------------------------------------------------------
run_line 'FAKE_SUDO_MODE=retry sudo'
wait_ipc masked 1 6 && a=y || a=n
ph1="$(qipc call cmdlinetest placeholder)"
typ "wrongpw"; key Return
wait_cap "Sorry, try again." 6
_t=0; b=n; while [ $_t -lt 40 ]; do
  [ "$(qipc call cmdlinetest masked)" = 1 ] && [ "$(qipc call cmdlinetest inp)" = "" ] && { b=y; break; }
  sleep 0.15; _t=$((_t+1)); done
ph2="$(qipc call cmdlinetest placeholder)"
typ "rightpw12"; key Return
if [ "$a$b" = yy ] && [ "$ph1" = "[sudo] password for t: (FAKE_SUDO_MODE=retry sudo)" ] \
   && [ "$ph2" = "$ph1" ] && wait_cap "GOT:9" 6; then ok retry-reprompts
else fail retry-reprompts "a=$a b=$b ph1=[$ph1] ph2=[$ph2]"; fi

# ---- askpass-over-tty-secret (sp052): an askpass request while a terminal
# password prompt is masked. Askpass wins and the typed text is dropped; its
# answer goes to the FIFO only; then the terminal prompt is masked again and
# its answer goes to the pane only.
run_line "bash -c 'read -rsp TTYASK x; echo TTYLEN=\${#x}'"
wait_ipc placeholder "password (bash -c 'read -rsp TTYASK x; echo TTYLEN=\${#x}')" 6 && a=y || a=n
typ "ttyhalf"
AF="$DRUN/qs-cmdline/ask-888888"; mkfifo "$AF"; timeout 10 cat "$AF" > "$DT/af.out" & AFP=$!; PIDS="$PIDS $AFP"
qipc call cmdline askpass "Over:" "$AF" >/dev/null; sleep 0.4
b="$(qipc call cmdlinetest masked)|$(qipc call cmdlinetest inp)"; ph="$(qipc call cmdlinetest placeholder)"
typ "over-pw"; key Return; wait "$AFP" 2>/dev/null
c="$(cat "$DT/af.out")"; sleep 0.4
d="$(qipc call cmdlinetest masked)|$(qipc call cmdlinetest inp)"
cap | grep -q TTYLEN=[0-9] && e=early || e=waits
typ "tty-pw-9c"; key Return
EXP_D="1|"; [ "$SELFTEST" = 1 ] && EXP_D=wrong
if [ "$a" = y ] && [ "$b" = "1|" ] && case "$ph" in "Over:"*) true ;; *) false ;; esac && [ "$c" = over-pw ] \
   && [ "$d" = "$EXP_D" ] && [ "$e" = waits ] && wait_cap "TTYLEN=9" 5 \
   && ! grep -rqE 'over-pw|tty-pw-9c|ttyhalf' "$DSTATE" "$STUB" "$DT/qs.out"; then ok askpass-over-tty-secret
else fail askpass-over-tty-secret "a=$a b=[$b] ph=[$ph] fifo=[$c] d=[$d] e=$e"; fi
rm -f "$AF"; wait_ipc masked 0 4

# ---- askpass-no-undo: typed, deleted, cancelled: Ctrl+Z brings nothing back
run_line 'sudo'; wait_ipc masked 1 6
typ "undo7"; for _k in 1 2 3 4 5; do dx key BackSpace; done; sleep 0.2
key ctrl+c; wait_ipc masked 0 4; key ctrl+z; z="$(qipc call cmdlinetest inp)"; key ctrl+z; z="$z$(qipc call cmdlinetest inp)"
EXP_Z=; [ "$SELFTEST" = 1 ] && EXP_Z=wrong
[ "$z" = "$EXP_Z" ] && ok askpass-no-undo || fail askpass-no-undo "undo=[$z]"
for _k in 1 2 3 4 5; do dx key BackSpace; done; sleep 1

# ---- fifo-gone: write fails, mode exits, one error line, secret in NO file.
# The writer opens before it checks, so a vanished path may be left as an
# EMPTY regular file (never the secret); askpass `rm -f`s it before mkfifo.
BOGUS="$DRUN/qs-cmdline/ask-999999"
qipc call cmdline askpass "p" "$BOGUS" >/dev/null
wait_ipc masked 1 4; typ "gone-secret-1"; key Return
sleep 1
st="$(qipc call cmdlinetest status)"
if [ "$(qipc call cmdlinetest masked)" = 0 ] && [ -n "$st" ] && [ "$(printf '%s\n' "$st" | wc -l | tr -d ' ')" = 1 ] \
   && [ ! -s "$BOGUS" ] && [ ! -p "$BOGUS" ] && ! grep -rlF "gone-secret-1" "$DRUN" "$DSTATE" 2>/dev/null | grep -q .; then
  ok fifo-gone-error-line
else fail fifo-gone-error-line "masked=$(qipc call cmdlinetest masked) st=[$st] size=$(stat -c %s "$BOGUS" 2>/dev/null)"; fi
rm -f "$BOGUS"

# ---- fifo-path-regular-file-refused: a regular file where the FIFO should
# be (or an IPC caller naming any file) gets no write; mode exits, one error line
REGF="$DRUN/qs-cmdline/ask-999998"
mkdir -p "$DRUN/qs-cmdline"; echo keep > "$REGF"
qipc call cmdline askpass "p" "$REGF" >/dev/null
wait_ipc masked 1 4; typ "reg-secret-2"; key Return
sleep 1
st="$(qipc call cmdlinetest status)"
if [ "$(qipc call cmdlinetest masked)" = 0 ] && [ -n "$st" ] && [ "$(printf '%s\n' "$st" | wc -l | tr -d ' ')" = 1 ] \
   && [ "$(cat "$REGF")" = keep ] && ! grep -rlF "reg-secret-2" "$DRUN" "$DSTATE" 2>/dev/null | grep -q .; then
  ok fifo-path-regular-file-refused
else fail fifo-path-regular-file-refused "masked=$(qipc call cmdlinetest masked) st=[$st] content=[$(cat "$REGF")]"; fi
rm -f "$REGF"

fi # guard
fi # boot
fi # display
rm -rf "$PSD"
fi # tools

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
