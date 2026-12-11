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
# (appended by dotfiles-nb9s.8)

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
