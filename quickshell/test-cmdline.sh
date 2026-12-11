#!/bin/sh
# test-cmdline.sh — suite for the carapace command dialog (sp049, ft021).
#
# Sections:
#   BACKEND  qs-cmdline.sh + cmdline/init.nu against tmux (task 6, dotfiles-nb9s.6)
#   DIALOG   (task 8 adds Cmdline.qml scenarios below its own marker)
#
# SAFETY: every tmux call goes to a PRIVATE socket (-Lqs-test-$$) via
# QS_CMDLINE_TMUX. Cleanup is `tmux -L <that socket> kill-server` and nothing
# else; the user's default tmux server is never touched ([[adr0043]]).
# No X server needed for the backend section.
set -u
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
CMD="$HERE/qs-cmdline.sh"
SOCK="qs-test-$$"
export QS_CMDLINE_TMUX="-L$SOCK"
export QS_CMDLINE_INIT="$HERE/cmdline/init.nu"
PASS=0; FAIL=0

cleanup() { tmux -L "$SOCK" kill-server >/dev/null 2>&1; }
trap cleanup EXIT

ok()   { PASS=$((PASS+1)); printf 'ok   %s\n' "$1"; }
fail() { FAIL=$((FAIL+1)); printf 'FAIL %s%s\n' "$1" "${2:+ — $2}"; }
tm()   { tmux -L "$SOCK" "$@"; }

# wait_cap <fixed-string> [seconds]: poll capture until it contains the string
wait_cap() {
  _t=0; _max=$(( ${2:-8} * 10 ))
  while [ "$_t" -lt "$_max" ]; do
    sh "$CMD" capture 2>/dev/null | grep -qF -- "$1" && return 0
    sleep 0.1; _t=$((_t+1))
  done
  return 1
}
windows() { tm list-windows -t cmdline 2>/dev/null | wc -l | tr -d ' '; }

# ===================================================== BACKEND (task 6) ====

# stub shell: plain sh, so no nu config/startup in the way
QS_CMDLINE_SHELL=sh; export QS_CMDLINE_SHELL

# session-idempotent
sh "$CMD" session; r1=$?
sh "$CMD" session; r2=$?
if [ $r1 -eq 0 ] && [ $r2 -eq 0 ] && [ "$(windows)" = 1 ]; then ok session-idempotent
else fail session-idempotent "rc=$r1/$r2 windows=$(windows)"; fi

# send-roundtrip
printf 'echo hi-%s\n' "$$" | sh "$CMD" send
if wait_cap "hi-$$"; then ok send-roundtrip; else fail send-roundtrip; fi

# dash-line: leading '-' is text, not a tmux flag
printf -- '-n x\n' | sh "$CMD" send
if wait_cap "-n x"; then ok dash-line; else fail dash-line; fi

# empty line: Enter only, no failure
if printf '\n' | sh "$CMD" send; then ok empty-line; else fail empty-line; fi

# interrupt-stops-sleep: prompt returns in <2 s
printf 'sleep 30\n' | sh "$CMD" send
sleep 0.5
sh "$CMD" interrupt
printf 'echo back-%s\n' "$$" | sh "$CMD" send
# the typed text echoes at once; the OUTPUT line starts at column 0
_t=0; _got=
while [ "$_t" -lt 20 ]; do
  if sh "$CMD" capture | grep -qx "back-$$"; then _got=1; break; fi
  sleep 0.1; _t=$((_t+1))
done
if [ -n "$_got" ]; then ok interrupt-stops-sleep; else fail interrupt-stops-sleep "no prompt within 2s"; fi

# recreate-after-kill
tm kill-session -t cmdline
printf 'echo again-%s\n' "$$" | sh "$CMD" send
if wait_cap "again-$$" && [ "$(windows)" = 1 ]; then ok recreate-after-kill
else fail recreate-after-kill; fi

# no-tmux: session logs one line, non-zero, no hang
_nb="$(mktemp -d)"; ln -s "$(command -v dirname)" "$_nb/dirname"
_out="$(PATH="$_nb" /bin/sh "$CMD" session 2>&1)"; _rc=$?; rm -rf "$_nb"
if [ $_rc -ne 0 ] && [ "$(printf '%s\n' "$_out" | wc -l | tr -d ' ')" = 1 ]; then ok no-tmux-one-line
else fail no-tmux-one-line "rc=$_rc out=$_out"; fi

# sudo-alias: real nu
if command -v nu >/dev/null 2>&1; then
  tm kill-session -t cmdline >/dev/null 2>&1
  unset QS_CMDLINE_SHELL
  sh "$CMD" session
  wait_cap "❯" 15 || fail sudo-alias-prompt  # nu drops input typed during startup
  printf 'print $"mark-($env.QS_CMDLINE)-end"\n' | sh "$CMD" send
  _a=; wait_cap "mark-1-end" 15 && _a=1
  printf 'print $"ask-($env.SUDO_ASKPASS)"\n' | sh "$CMD" send
  _b=; wait_cap "ask-$HOME/.dotfiles/quickshell/cmdline/qs-askpass.nu" 8 && _b=1
  printf 'which sudo | get type.0\n' | sh "$CMD" send
  _c=; wait_cap "alias" 8 && _c=1
  if [ -n "$_a" ] && [ -n "$_b" ] && [ -n "$_c" ]; then ok sudo-alias
  else fail sudo-alias "mark=$_a ask=$_b alias=$_c"; fi
else
  printf 'skip sudo-alias (no nu)\n'
fi

# ===================================================== DIALOG (task 8) =====
# Cmdline.qml hosted by a private quickshell under Xvfb, driven with xdotool;
# private tmux socket (QS_CMDLINE_TMUX above) behind a call-counting tmux stub.
# env: SELFTEST=1 (expected values deliberately wrong -> must FAIL)
#      XVFB= QUICKSHELL= XDOTOOL= TEST_DISPLAY=
XVFB="${XVFB:-Xvfb}"; QUICKSHELL="${QUICKSHELL:-quickshell}"; XDOTOOL="${XDOTOOL:-xdotool}"
SELFTEST="${SELFTEST:-0}"
XVFB_PID=; QS_PID=; DPY="${TEST_DISPLAY:-}"
DT="$(mktemp -d /tmp/qs-cmdline-dlg.XXXXXX)"
cleanup() {
  [ -n "${QS_PID:-}" ] && kill "$QS_PID" >/dev/null 2>&1
  [ -n "${XVFB_PID:-}" ] && kill "$XVFB_PID" >/dev/null 2>&1
  tmux -L "$SOCK" kill-server >/dev/null 2>&1
  rm -rf "$DT"
}

if ! command -v "$XVFB" >/dev/null 2>&1 || ! command -v "$XDOTOOL" >/dev/null 2>&1 \
   || ! command -v "$QUICKSHELL" >/dev/null 2>&1; then
  printf 'skip dialog section (need Xvfb, xdotool, quickshell)\n'
else
DCFG="$DT/cfg"; DRUN="$DT/run"; DSTATE="$DT/state"; DBIN="$DT/bin"; STUB_DIR="$DT/stub"
mkdir -p "$DCFG" "$DRUN" "$DSTATE/quickshell" "$DBIN" "$STUB_DIR" "$DT/cache"
chmod 700 "$DRUN"
ln -s "$HERE/config/Common" "$DCFG/Common"
ln -s "${CMDLINE_QML:-$HERE/config/Cmdline.qml}" "$DCFG/Cmdline.qml"
REAL_TMUX="$(command -v tmux)"
cat > "$DBIN/tmux" <<SH
#!/bin/sh
echo "\$*" >> "$STUB_DIR/tmux.log"
exec "$REAL_TMUX" "\$@"
SH
cat > "$DBIN/carapace" <<'SH'
#!/bin/sh
if [ "$1" = "--list" ]; then printf '{"nmcli":[{"name":"nmcli"}]}\n'; exit 0; fi
if [ "$(cat "$STUB_DIR/carapace.mode" 2>/dev/null)" = html ]; then
  printf '{"values":[{"value":"<b>x</b>","description":"d"}],"nospace":""}\n'; exit 0
fi
printf '{"values":[{"value":"connection","description":"Manage connections"}],"nospace":""}\n'
SH
chmod +x "$DBIN/tmux" "$DBIN/carapace"
: > "$STUB_DIR/tmux.log"
# history seed: 520 lines, cap is 500
i=1; while [ $i -le 520 ]; do echo "seed$i"; i=$((i+1)); done > "$DSTATE/quickshell/cmdline-history"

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
    function status(): string { return dlg.statusText }
    function running(): string { return dlg.blockRunning ? "1" : "0" }
    // sp050 task 2 layout probes (window coords == screen coords under Xvfb)
    function geom(): string { return [dlg.inputRowY, dlg.inputRowH, dlg.resultsBottom, dlg.dropdownTop, dlg.screenH].join(" ") }
    function res(): string { return [dlg.resultsTop, dlg.outTextBottom, dlg.outAtEnd ? 1 : 0].join(" ") }
    function wrap(): string { return dlg.outWrapMode }
    function row(i: int): string { return dlg.rowText(i) }
    function rowfmt(i: int): string { return dlg.rowFormat(i) }
    function tabbtn(): string { return [dlg.tabBtnX, dlg.tabBtnY, dlg.tabBtnW, dlg.tabBtnH, dlg.tabBtnVisible ? 1 : 0].join(" ") }
  }
}
QML

tm kill-session -t cmdline >/dev/null 2>&1
QS_CMDLINE_SHELL=sh; export QS_CMDLINE_SHELL

if [ -z "$DPY" ]; then
  "$XVFB" -displayfd 3 -screen 0 1080x2400x24 3>"$DT/xvfb.dpy" >"$DT/xvfb.log" 2>&1 &
  XVFB_PID=$!
  _n=; _i=0
  while [ $_i -lt 40 ]; do
    _n="$(tr -dc '0-9' < "$DT/xvfb.dpy" 2>/dev/null)"; [ -n "$_n" ] && break
    kill -0 "$XVFB_PID" 2>/dev/null || break
    sleep 0.25; _i=$((_i+1))
  done
  [ -n "$_n" ] && DPY=":$_n"
fi
if [ -z "$DPY" ]; then fail dialog-xvfb "no display"; else
env -u SWAYSOCK -u KWI3SOCK -u WAYLAND_DISPLAY DISPLAY="$DPY" QT_QPA_PLATFORM=xcb \
  PATH="$DBIN:$PATH" STUB_DIR="$STUB_DIR" QS_CMDLINE_SH="$CMD" \
  XDG_CONFIG_HOME="$DCFG" XDG_RUNTIME_DIR="$DRUN" XDG_CACHE_HOME="$DT/cache" \
  XDG_STATE_HOME="$DSTATE" \
  "$QUICKSHELL" -p "$DCFG" >"$DT/qs.out" 2>&1 &
QS_PID=$!

qipc() { env XDG_CONFIG_HOME="$DCFG" XDG_RUNTIME_DIR="$DRUN" XDG_CACHE_HOME="$DT/cache" \
           "$QUICKSHELL" ipc --pid "$QS_PID" "$@" 2>/dev/null; }
dx()  { env DISPLAY="$DPY" "$XDOTOOL" "$@" 2>/dev/null; }
key() { dx key "$@"; sleep 0.25; }
typ() { dx type --delay 25 "$1"; sleep 0.3; }
wait_out() { _t=0; while [ $_t -lt $(( ${2:-3} * 10 )) ]; do
  qipc call cmdlinetest out | grep -qF -- "$1" && return 0; sleep 0.1; _t=$((_t+1)); done; return 1; }
wait_inp() { _t=0; while [ $_t -lt $(( ${2:-3} * 10 )) ]; do
  [ "$(qipc call cmdlinetest inp)" = "$1" ] && return 0; sleep 0.1; _t=$((_t+1)); done; return 1; }
tmcalls() { wc -l < "$STUB_DIR/tmux.log" | tr -d ' '; }
winid() { dx search --onlyvisible --name '^qs-cmdline$' | head -1; }

_up=; _i=0
while [ $_i -lt 60 ]; do
  qipc show | grep -q cmdlinetest && { _up=1; break; }; sleep 0.5; _i=$((_i+1)); done
if [ -z "$_up" ]; then fail dialog-boot "quickshell never exposed cmdlinetest"; tail -5 "$DT/qs.out"; else

# toggle: open; owner file, window, focus
qipc call cmdline toggle >/dev/null
_w=; _i=0; while [ $_i -lt 30 ]; do _w="$(winid)"; [ -n "$_w" ] && break; sleep 0.2; _i=$((_i+1)); done
[ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.4
_own="$(cat "$DRUN/qs-cmdline/owner" 2>/dev/null)"
_mode="$(stat -c %a "$DRUN/qs-cmdline" 2>/dev/null)"
EXP_OWN="$QS_PID"; [ "$SELFTEST" = 1 ] && EXP_OWN=1
if [ "$_own" = "$EXP_OWN" ] && [ "$_mode" = 700 ]; then ok owner-file-written
else fail owner-file-written "owner=$_own mode=$_mode want $EXP_OWN/700"; fi

# enter-runs: 40+2 expands only when the pane's shell runs it
typ 'echo dlg-$((40+2))'
key Return
EXP_RUN="dlg-42"; [ "$SELFTEST" = 1 ] && EXP_RUN="dlg-43"
if wait_out "$EXP_RUN" 2 && wait_inp ""; then ok enter-runs
else fail enter-runs "output lacks $EXP_RUN or input not cleared"; fi

# history-up: Up/Down walk history on an empty / unmatched line, Down restores draft
typ 'zzqq'; key Return; sleep 0.3
key Up;   a=$(wait_inp 'zzqq' 2 && echo y)
key Up;   b=$(wait_inp 'echo dlg-$((40+2))' 2 && echo y)
key Down; c=$(wait_inp 'zzqq' 2 && echo y)
key Down; d=$(wait_inp '' 2 && echo y)
if [ "$a$b$c$d" = yyyy ]; then ok history-up; else fail history-up "steps=$a$b$c$d"; fi

# tab-completes: stub carapace -> `nmcli c` becomes `nmcli connection `
typ 'nmcli c'
sleep 1.0
key Tab
if wait_inp 'nmcli connection ' 2; then ok tab-completes
else fail tab-completes "input=[$(qipc call cmdlinetest inp)]"; fi
# clear the line
for _k in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do dx key BackSpace; done; sleep 0.3

# ctrl-c-interrupts: a 30 s sleep must not block the next command
typ 'sleep 30'; key Return; sleep 0.6
key ctrl+c
typ 'echo cc-$((20+1))'; key Return
if wait_out 'cc-21' 4; then ok ctrl-c-interrupts; else fail ctrl-c-interrupts "echo stuck behind sleep"; fi

# timer-runs-while-visible then timer-stops-on-hide (tmux stub call counter)
_c0=$(tmcalls); sleep 1; _c1=$(tmcalls)
key Escape
sleep 0.6
_s="$(qipc call cmdlinetest shown)"
_h0=$(tmcalls); sleep 1.2; _h1=$(tmcalls)
if [ $((_c1 - _c0)) -ge 3 ]; then ok timer-runs-while-visible; else fail timer-runs-while-visible "calls in 1s: $((_c1 - _c0))"; fi
if [ "$_s" = 0 ] && [ "$_h0" = "$_h1" ]; then ok timer-stops-on-hide
else fail timer-stops-on-hide "shown=$_s calls hidden $_h0 -> $_h1"; fi

# toggle-twice-fast: back to hidden, exactly one cmdline session
qipc call cmdline toggle >/dev/null; qipc call cmdline toggle >/dev/null; sleep 0.8
if [ "$(qipc call cmdlinetest shown)" = 0 ] && [ "$(tm list-sessions 2>/dev/null | grep -c '^cmdline:')" = 1 ]; then
  ok toggle-twice-fast
else fail toggle-twice-fast "shown=$(qipc call cmdlinetest shown)"; fi

# history-persisted + cap 500 (seeded 520; pushed 3 lines)
_hf="$DSTATE/quickshell/cmdline-history"
_n=$(wc -l < "$_hf" | tr -d ' ')
if [ "$_n" = 500 ] && grep -qxF 'zzqq' "$_hf" && ! grep -qxF 'seed1' "$_hf" && grep -qxF 'sleep 30' "$_hf"; then
  ok history-persisted-cap500
else fail history-persisted-cap500 "lines=$_n"; fi

# ---- sp050 task 2: centered layout, word wrap, Tab button, PlainText rows ----
qipc call cmdline toggle >/dev/null
_w=; _i=0; while [ $_i -lt 30 ]; do _w="$(winid)"; [ -n "$_w" ] && break; sleep 0.2; _i=$((_i+1)); done
[ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.5
# geometry helper: g <field 1-5> from geom()
gf() { qipc call cmdlinetest geom | cut -d' ' -f"$1"; }
absd() { _d=$(( $1 - $2 )); [ $_d -lt 0 ] && _d=$(( -_d )); echo $_d; }

IY=$(gf 1); IH=$(gf 2); RB=$(gf 3); DT_=$(gf 4); SH_=$(gf 5)
TOL=2; [ "$SELFTEST" = 1 ] && TOL=-1
if [ -n "$IY" ] && [ "$(absd $(( IY + IH/2 )) $(( SH_/2 )))" -le $TOL ]; then ok layout-input-centered
else fail layout-input-centered "geom=[$(qipc call cmdlinetest geom)]"; fi

if [ -n "$IY" ] && [ "$(absd "$RB" "$IY")" -le 1 ]; then ok layout-results-above
else fail layout-results-above "geom=[$(qipc call cmdlinetest geom)]"; fi

# dropdown below the input; input stays centered with rows showing
typ 'nmcli c'; sleep 1.0
IY=$(gf 1); IH=$(gf 2); DT_=$(gf 4); SH_=$(gf 5)
if [ -n "$IY" ] && [ "$(absd "$DT_" $(( IY + IH )))" -le 1 ] \
   && [ "$(absd $(( IY + IH/2 )) $(( SH_/2 )))" -le 2 ] && [ "$(qipc call cmdlinetest row 0)" = connection ]; then
  ok layout-dropdown-below
else fail layout-dropdown-below "geom=[$(qipc call cmdlinetest geom)] row0=[$(qipc call cmdlinetest row 0)]"; fi

# tab-button-inserts: click the button -> same result as the Tab key
set -- $(qipc call cmdlinetest tabbtn)
if [ "${5:-0}" = 1 ]; then
  dx mousemove $(( $1 + $3/2 )) $(( $2 + $4/2 )); sleep 0.1; dx click 1; sleep 0.3
fi
if wait_inp 'nmcli connection ' 2; then ok tab-button-inserts
else fail tab-button-inserts "btn=[$*] input=[$(qipc call cmdlinetest inp)]"; fi
for _k in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do dx key BackSpace; done; sleep 0.3

# row-tap-inserts: click completion row 0
typ 'nmcli c'; sleep 1.0
IY=$(gf 1); IH=$(gf 2); RH=$(( $(gf 4) ))
dx mousemove 300 $(( IY + IH + 16 )); sleep 0.1; dx click 1; sleep 0.3
if wait_inp 'nmcli connection ' 2; then ok row-tap-inserts
else fail row-tap-inserts "input=[$(qipc call cmdlinetest inp)]"; fi
for _k in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18; do dx key BackSpace; done; sleep 0.3

# row-plaintext: a value <b>x</b> shows literally, as PlainText
printf html > "$STUB_DIR/carapace.mode"
typ 'nmcli c'; sleep 1.0
EXP_FMT=plain; [ "$SELFTEST" = 1 ] && EXP_FMT=rich
if [ "$(qipc call cmdlinetest row 0)" = '<b>x</b>' ] && [ "$(qipc call cmdlinetest rowfmt 0)" = "$EXP_FMT" ]; then ok row-plaintext
else fail row-plaintext "row=[$(qipc call cmdlinetest row 0)] fmt=[$(qipc call cmdlinetest rowfmt 0)]"; fi
rm -f "$STUB_DIR/carapace.mode"
for _k in 1 2 3 4 5 6 7 8 9 10; do dx key BackSpace; done; sleep 0.3

# wrap-word-boundary: Text.Wrap (breaks at word boundaries, anywhere only if a word is too long)
EXP_WRAP=Wrap; [ "$SELFTEST" = 1 ] && EXP_WRAP=WrapAnywhere
if [ "$(qipc call cmdlinetest wrap)" = "$EXP_WRAP" ]; then ok wrap-word-boundary
else fail wrap-word-boundary "mode=[$(qipc call cmdlinetest wrap)]"; fi

# results-bottom-aligned: 3 lines of output end at the input row
typ 'printf "l1\nl2\nl3\n"'; key Return; wait_out l3 3; sleep 0.5
set -- $(qipc call cmdlinetest res); IY=$(gf 1)
if [ -n "${2:-}" ] && [ "$(absd "${2%.*}" "$IY")" -le 2 ]; then ok results-bottom-aligned
else fail results-bottom-aligned "res=[$*] inputY=$IY"; fi

# results-scroll-newest: 400 lines fill up to the top margin and show the newest
typ 'seq 1 400'; key Return; wait_out 400 4; sleep 0.8
set -- $(qipc call cmdlinetest res)
if [ -n "${1:-}" ] && [ "${1%.*}" -le 24 ] && [ "${3:-0}" = 1 ]; then ok results-scroll-newest
else fail results-scroll-newest "res=[$*]"; fi

# tab-button-hidden-masked: masked prompt hides the button
if [ "$(qipc call cmdlinetest tabbtn | cut -d' ' -f5)" = 1 ]; then _before=1; else _before=0; fi
qipc call cmdline askpass 'pw?' "$DT/ask-fifo" >/dev/null; sleep 0.5
_masked_btn="$(qipc call cmdlinetest tabbtn | cut -d' ' -f5)"
if [ "$_before" = 1 ] && [ "$_masked_btn" = 0 ]; then ok tab-button-hidden-masked
else fail tab-button-hidden-masked "visible before=$_before while masked=[$_masked_btn]"; fi
key Escape; sleep 0.4
# leave the dialog hidden for the next sections
if [ "$(qipc call cmdlinetest shown)" = 1 ]; then qipc call cmdline toggle >/dev/null; sleep 0.5; fi

# ---- last-command output only (dotfiles-nb9s.11) ----
# Real nushell (no user config) + init.nu markers; session created up front so
# the dialog finds it. Dialog is reopened to run the capture timer again.
if command -v nu >/dev/null 2>&1; then
  tm kill-session -t cmdline >/dev/null 2>&1
  QS_CMDLINE_SHELL="nu --no-config-file -e 'source $HERE/cmdline/init.nu'" sh "$CMD" session
  qipc call cmdline toggle >/dev/null
  _w=; _i=0; while [ $_i -lt 30 ]; do _w="$(winid)"; [ -n "$_w" ] && break; sleep 0.2; _i=$((_i+1)); done
  [ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.4
  _t=0; while [ $_t -lt 150 ]; do sh "$CMD" capture 2>/dev/null | grep -qF "❯" && break; sleep 0.1; _t=$((_t+1)); done
  sleep 0.5
  MK="$(printf '\357\243\277')"   # U+F8FF marker char

  # only-last-output: two commands, the area shows the second command's output only
  typ 'print first-aaa'; key Return; wait_out first-aaa 4
  typ 'print second-bbb'; key Return
  _o=; wait_out second-bbb 4 && _o="$(qipc call cmdlinetest out)"
  EXP_FIRST=absent; [ "$SELFTEST" = 1 ] && EXP_FIRST=present
  _f=absent; case "$_o" in *first-aaa*) _f=present ;; esac
  if [ -n "$_o" ] && [ "$_f" = "$EXP_FIRST" ]; then ok only-last-output
  else fail only-last-output "out=[$_o]"; fi

  # no-prompt-lines: no prompt indicator, no echoed command, no marker text
  _bad=
  case "$_o" in *"❯"*|*"&gt; "*|*print*|*QSB*|*QSE*|*"$MK"*) _bad=1 ;; esac
  if [ -n "$_o" ] && [ -z "$_bad" ]; then ok no-prompt-lines; else fail no-prompt-lines "out=[$_o]"; fi

  # streaming-live: partial output visible while the command runs
  typ 'for i in 1..4 { print $"tick-($i)"; sleep 1sec }'; key Return
  _live=; wait_out tick-1 3 && { _o="$(qipc call cmdlinetest out)"; case "$_o" in *tick-4*) ;; *) [ "$(qipc call cmdlinetest running)" = 1 ] && _live=1 ;; esac; }
  if [ -n "$_live" ] && wait_out tick-4 6; then ok streaming-live
  else fail streaming-live "live=$_live out=[$(qipc call cmdlinetest out)]"; fi
  sleep 0.5

  # empty-output-exit-code: `false` -> status "exit 1", area empty
  typ '^false'; key Return
  _t=0; _st=; while [ $_t -lt 40 ]; do _st="$(qipc call cmdlinetest status)"; case "$_st" in *"exit 1"*) break ;; esac; sleep 0.1; _t=$((_t+1)); done
  _o="$(qipc call cmdlinetest out)"
  if [ "$_o" = "" ] && case "$_st" in *"exit 1"*) true ;; *) false ;; esac; then ok empty-output-exit-code
  else fail empty-output-exit-code "status=[$_st] out=[$_o]"; fi

  # zero-exit-clears-status: next successful command drops the exit text
  typ 'print fine-ccc'; key Return
  wait_out fine-ccc 4; sleep 0.3
  if [ "$(qipc call cmdlinetest status)" = "" ]; then ok exit-status-cleared
  else fail exit-status-cleared "status=[$(qipc call cmdlinetest status)]"; fi

  # stale-cleared-on-submit: old output gone <300 ms after Enter, new not there yet
  typ 'print old-eee'; key Return; wait_out old-eee 4
  typ 'sleep 3sec; print new-fff'; dx key Return; sleep 0.3
  _o="$(qipc call cmdlinetest out)"
  _st=ok; case "$_o" in *old-eee*) _st=stale ;; esac
  if [ "$_st" = ok ]; then ok stale-cleared-on-submit; else fail stale-cleared-on-submit "out=[$_o]"; fi
  wait_out new-fff 6 && ok result-after-delay || fail result-after-delay "new-fff never appeared"

  # interrupt-ends-block: Ctrl+C mid-command, block no longer running, next command works
  typ 'sleep 30sec'; key Return; sleep 0.8
  _r1="$(qipc call cmdlinetest running)"
  key ctrl+c; sleep 0.8
  _r2="$(qipc call cmdlinetest running)"
  typ 'print after-ggg'; key Return
  if [ "$_r1" = 1 ] && [ "$_r2" = 0 ] && wait_out after-ggg 4; then ok interrupt-ends-block
  else fail interrupt-ends-block "running before=$_r1 after=$_r2"; fi
else
  printf 'skip last-output cases (no nu)\n'
fi
fi # boot
fi # display
fi # tools

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
