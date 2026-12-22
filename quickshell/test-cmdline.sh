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
# -f /dev/null: the user's tmux.conf hooks run tmux-cleanup on every window
# switch, which kills unviewed windows - the main one too (dotfiles-dmkp).
export QS_CMDLINE_TMUX="-L$SOCK -f /dev/null"
export QS_CMDLINE_INIT="$HERE/cmdline/init.nu"
# Run as if started from the user's nushell: it exports its cmd-anchor guards
# (CMD_ANCHOR_HOOKS from scripts/cmd-anchor.nu, CMD_ANCHOR_PROMPT from
# apps/starship.nu). A fresh nu must still add its own stamp hooks and the
# init.nu prompt, so the whole suite runs with the inherited values set.
export CMD_ANCHOR_HOOKS=1 CMD_ANCHOR_PROMPT=1
PASS=0; FAIL=0

# notify-send stub for the WHOLE suite (sp051 task 2): a finished job-N command
# notifies, and a test must never raise a real desktop notification. Logs
# every argument as [arg].
NDIR="$(mktemp -d /tmp/qs-cmdline-ntf.XXXXXX)"; NLOG="$NDIR/notify.log"
mkdir -p "$NDIR/stub"; : > "$NLOG"
cat > "$NDIR/stub/notify-send" <<SH
#!/bin/sh
for a in "\$@"; do printf '[%s]\\n' "\$a"; done >> "$NLOG"
SH
chmod +x "$NDIR/stub/notify-send"
PATH="$NDIR/stub:$PATH"; export PATH

cleanup() { tmux -L "$SOCK" kill-server >/dev/null 2>&1; rm -rf "$NDIR"; }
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

# recreate-main-window (dotfiles-okm8): the main shell exited but a finished job
# window keeps the session alive: window 0 comes back at 160x48, the job stays
tm new-window -d -t cmdline:1 -n job-1-done sh
tm kill-window -t cmdline:0
sh "$CMD" session; _rc=$?
_w0="$(tm list-windows -t cmdline -F '#{window_index} #{window_width}x#{window_height}' 2>/dev/null | grep '^0 ')"
printf 'echo main-%s\n' "$$" | sh "$CMD" send 2>/dev/null
if [ $_rc -eq 0 ] && [ "$_w0" = "0 160x48" ] && wait_cap "main-$$" 3 && [ "$(windows)" = 2 ] \
   && tm list-windows -t cmdline -F '#{window_name}' | grep -qx job-1-done; then ok recreate-main-window
else fail recreate-main-window "rc=$_rc w0=[$_w0] windows=$(windows)"; fi
tm kill-window -t cmdline:1 >/dev/null 2>&1
tm has-session -t =cmdline 2>/dev/null || sh "$CMD" session

# no-tmux: session logs one line, non-zero, no hang
_nb="$(mktemp -d)"; ln -s "$(command -v dirname)" "$_nb/dirname"
_out="$(PATH="$_nb" /bin/sh "$CMD" session 2>&1)"; _rc=$?; rm -rf "$_nb"
if [ $_rc -ne 0 ] && [ "$(printf '%s\n' "$_out" | wc -l | tr -d ' ')" = 1 ]; then ok no-tmux-one-line
else fail no-tmux-one-line "rc=$_rc out=$_out"; fi

# ============ sp051 task 3 (dotfiles-21we.3): `terminal` verb — BEGIN ======
# Stubs: launcher (logs argv) and background (QS_CMDLINE_BACKGROUND_CMD).
T3="$(mktemp -d /tmp/qs-cmdline-t3.XXXXXX)"
cat > "$T3/launch" <<SH
#!/bin/sh
echo "\$*" >> "$T3/launch.log"
SH
cat > "$T3/bg-idle" <<'SH'
#!/bin/sh
exit 0
SH
cat > "$T3/bg-job" <<'SH'
#!/bin/sh
tmux $QS_CMDLINE_TMUX new-window -d -t cmdline:7 -n job-1 sh 2>>"${0%/*}/bg.err"
echo job-1
SH
# the job finished and was renamed before the verb resolved it
cat > "$T3/bg-renamed" <<'SH'
#!/bin/sh
tmux $QS_CMDLINE_TMUX new-window -d -t cmdline:7 -n job-1-done sh
echo job-1
SH
mkdir -p "$T3/fakebin"; printf '#!/bin/sh\nexit 0\n' > "$T3/fakebin/foot"
chmod +x "$T3/launch" "$T3/bg-idle" "$T3/bg-job" "$T3/bg-renamed" "$T3/fakebin/foot"
t3run() { # <bg stub> [term]  -> runs the verb; term "" = unset QS_CMDLINE_TERM
  : > "$T3/launch.log"
  if [ -n "${2:-}" ]; then
    QS_CMDLINE_TERM="$2" QS_CMDLINE_LAUNCH="$T3/launch" QS_CMDLINE_BACKGROUND_CMD="$T3/$1" \
      sh "$CMD" terminal 2>"$T3/err"
  else
    env -u QS_CMDLINE_TERM WAYLAND_DISPLAY="${T3_WL-wayland-t}" XDG_SESSION_TYPE="${T3_ST-wayland}" \
      PATH="$T3/fakebin:$PATH" QS_CMDLINE_LAUNCH="$T3/launch" \
      QS_CMDLINE_BACKGROUND_CMD="$T3/$1" sh "$CMD" terminal 2>"$T3/err"
  fi
}
EXP_T3J="cmdline:7"; [ "${SELFTEST:-0}" = 1 ] && EXP_T3J="cmdline:job-1"
t3run bg-job sh; _rc=$?
if [ $_rc -eq 0 ] && [ "$(cat "$T3/launch.log")" = "sh --session $EXP_T3J" ]; then ok terminal-running-job-argv
else fail terminal-running-job-argv "rc=$_rc log=[$(cat "$T3/launch.log")] windows=[$(tm list-windows -t cmdline -F '#{window_index}:#{window_name}' 2>&1 | tr '\n' ' ')] stub=[$(cat "$T3/bg.err" 2>/dev/null)]"; fi
# terminal-target-survives-rename: the target is the window index, so the
# finish hook's job-1 -> job-1-done rename cannot break the attach
tm kill-window -t cmdline:7 >/dev/null 2>&1
t3run bg-renamed sh; _rc=$?
_tg="$(sed -n 's/^sh --session //p' "$T3/launch.log")"
if [ $_rc -eq 0 ] && [ "$_tg" = "$EXP_T3J" ] \
   && [ "$(tm display-message -p -t "$_tg" '#W')" = job-1-done ]; then ok terminal-target-survives-rename
else fail terminal-target-survives-rename "rc=$_rc log=[$(cat "$T3/launch.log")]"; fi
tm kill-window -t cmdline:7 >/dev/null 2>&1
t3run bg-idle sh; _rc=$?
if [ $_rc -eq 0 ] && [ "$(cat "$T3/launch.log")" = "sh --session cmdline:0" ]; then ok terminal-idle-main-argv
else fail terminal-idle-main-argv "rc=$_rc log=[$(cat "$T3/launch.log")]"; fi
t3run bg-idle ""; _rc=$?
if [ $_rc -eq 0 ] && [ "$(cat "$T3/launch.log")" = "foot --session cmdline:0" ]; then ok terminal-default-foot
else fail terminal-default-foot "rc=$_rc log=[$(cat "$T3/launch.log")]"; fi
# terminal-x11-st: foot is Wayland-only; from X11 on WSL it would open on the
# Windows desktop (WSLg's wayland-0). No WAYLAND_DISPLAY, or a leaked one in
# an x11 session: st, though foot is on PATH
printf '#!/bin/sh\nexit 0\n' > "$T3/fakebin/st"; chmod +x "$T3/fakebin/st"
T3_WL= T3_ST=x11; t3run bg-idle ""; _a="$(cat "$T3/launch.log")"
T3_WL=wayland-0; t3run bg-idle ""; _b="$(cat "$T3/launch.log")"
unset T3_WL T3_ST
if [ "$_a|$_b" = "st --session cmdline:0|st --session cmdline:0" ]; then ok terminal-x11-st
else fail terminal-x11-st "unset=[$_a] leaked=[$_b]"; fi
t3run bg-job qs-no-such-terminal-$$; _rc=$?
if [ $_rc -ne 0 ] && grep -q 'no terminal' "$T3/err" && [ ! -s "$T3/launch.log" ]; then ok terminal-missing-binary
else fail terminal-missing-binary "rc=$_rc err=[$(cat "$T3/err")] log=[$(cat "$T3/launch.log")]"; fi
rm -rf "$T3"
# ============ sp051 task 3 — END ===========================================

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

# ---- sp051 task 1: background verb (real nu + init.nu command stamps) ----
# A running command (unfinished block: a start stamp, no end stamp) moves to window job-N with its
# pane (same pids); cmdline:0.0 becomes a fresh shell at a prompt.
if command -v nu >/dev/null 2>&1; then
  tm kill-session -t cmdline >/dev/null 2>&1
  QS_CMDLINE_SHELL="nu --no-config-file -e 'source $HERE/cmdline/init.nu'"; export QS_CMDLINE_SHELL
  sh "$CMD" session
  wait_cap "❯" 15 || fail background-prompt "nu never showed a prompt"
  panepid() { tm display-message -p -t "$1" '#{pane_pid}' 2>/dev/null; }
  # pid of window <name>'s pane; exact name (display-message on a missing
  # window falls back to the current pane)
  winpid()  { tm list-windows -t cmdline -F '#{window_name} #{pane_pid}' 2>/dev/null | awk -v n="$1" '$1 == n { print $2 }'; }
  jobs_n()  { tm list-windows -t cmdline -F '#{window_name}' 2>/dev/null | grep -c '^job-'; }
  # start stamps ("<HH:MM:SS> <id>" ending a line: nushell/scripts/cmd-anchor.nu)
  STAMP_RE='[0-9]{2}:[0-9]{2}:[0-9]{2} [0-9a-z]{13} *$'
  stamp_n() { sh "$CMD" capture 2>/dev/null | sed 's/\x1b\[[0-9;:]*m//g' | grep -cE "$STAMP_RE"; }
  # run_bg <cmd>: send it, wait until its start stamp is in the pane
  run_bg() {
    _q=$(stamp_n); printf '%s\n' "$1" | sh "$CMD" send
    _t=0; while [ $_t -lt 80 ]; do [ "$(stamp_n)" -gt "$_q" ] && break; sleep 0.1; _t=$((_t+1)); done
    sleep 0.3
  }

  # background-noop-when-idle: no running block -> nothing changes, exit 0
  _p0=$(panepid cmdline:0.0); _w0=$(windows)
  _out="$(sh "$CMD" background)"; _rc=$?
  if [ $_rc -eq 0 ] && [ -z "$_out" ] && [ "$(windows)" = "$_w0" ] && [ "$(panepid cmdline:0.0)" = "$_p0" ]; then
    ok background-noop-when-idle
  else fail background-noop-when-idle "rc=$_rc out=[$_out] windows=$(windows) want $_w0"; fi

  # background-moves-running: sleep keeps running (same pid) under job-1
  run_bg '^sleep 30'
  _kid=$(pgrep -P "$_p0" -x sleep | head -1)
  _out="$(sh "$CMD" background)"; _rc=$?
  _jp=$(winpid job-1); _mp=$(panepid cmdline:0.0)
  EXP_J=job-1; [ "${SELFTEST:-0}" = 1 ] && EXP_J=job-9
  _fresh=; wait_cap "❯" 15 && _fresh=1
  if [ $_rc -eq 0 ] && [ "$_out" = "$EXP_J" ] && [ "$_jp" = "$_p0" ] && [ -n "$_mp" ] && [ "$_mp" != "$_p0" ] \
     && [ -n "$_kid" ] && kill -0 "$_kid" 2>/dev/null && pgrep -P "$_jp" -x sleep | grep -qx "$_kid" \
     && [ -n "$_fresh" ]; then ok background-moves-running
  else fail background-moves-running "rc=$_rc out=[$_out] job=$_jp orig=$_p0 main=$_mp sleep=$_kid fresh=$_fresh"; fi
  # the fresh shell in cmdline:0.0 is the session's own (stamps, usable)
  printf 'print fresh-%s\n' "$$" | sh "$CMD" send
  if wait_cap "fresh-$$" 8 && [ "$(stamp_n)" -gt 0 ]; then ok background-fresh-shell-usable
  else fail background-fresh-shell-usable; fi

  # background-numbering: the second job is job-2 (1 + highest job-N)
  _p1=$(panepid cmdline:0.0)
  run_bg '^sleep 30'
  _out="$(sh "$CMD" background)"
  if [ "$_out" = job-2 ] && [ "$(winpid job-2)" = "$_p1" ] && [ "$(jobs_n)" = 2 ]; then ok background-numbering
  else fail background-numbering "out=[$_out] jobs=$(jobs_n)"; fi

  # background-no-session: exit 0, recreates nothing
  tm kill-session -t cmdline >/dev/null 2>&1
  _out="$(sh "$CMD" background)"; _rc=$?
  if [ $_rc -eq 0 ] && [ -z "$_out" ] && ! tm has-session -t =cmdline 2>/dev/null; then ok background-no-session
  else fail background-no-session "rc=$_rc out=[$_out]"; fi

  # ---- sp051 task 2: a finished job-N command notifies ----
  sh "$CMD" session
  wait_cap "❯" 15 || fail notify-prompt "nu never showed a prompt"
  sleep 0.5
  # wait_log [seconds]: until the stub has logged a call
  wait_log() { _t=0; while [ $_t -lt $(( ${1:-10} * 10 )) ]; do [ -s "$NLOG" ] && { sleep 0.3; return 0; }; sleep 0.1; _t=$((_t+1)); done; return 1; }
  # job <cmd>: run it in cmdline:0.0, background it, wait for the fresh shell
  job() { : > "$NLOG"; run_bg "$1"; _job="$(sh "$CMD" background)"; wait_cap "❯" 15; }

  # job-notifies-on-finish: argv = summary, "done" + output; nothing else
  job 'sleep 2sec; print job-out'
  wait_log
  EXP_N="[cmdline: sleep 2sec; print job-out]
[done
job-out]"
  [ "${SELFTEST:-0}" = 1 ] && EXP_N=wrong
  if [ "$(cat "$NLOG")" = "$EXP_N" ]; then ok job-notifies-on-finish
  else fail job-notifies-on-finish "log=[$(cat "$NLOG")]"; fi

  # job-notifies-once: the reported window is renamed job-N-done, so what the
  # user types there later (continue in terminal) stays silent
  _jpane="$(tm display-message -p -t "cmdline:$_job.0" '#{pane_id}')"
  _first="$(cat "$NLOG")"
  tm send-keys -t "$_jpane" -l 'print again-zz'; tm send-keys -t "$_jpane" Enter
  _t=0; while [ $_t -lt 80 ]; do tm capture-pane -p -t "$_jpane" | grep -qx again-zz && break; sleep 0.1; _t=$((_t+1)); done
  sleep 1.5
  _wn="$(tm display-message -p -t "$_jpane" '#W')"
  EXP_W="$_job-done"; [ "${SELFTEST:-0}" = 1 ] && EXP_W=wrong
  if [ -n "$_first" ] && [ "$(cat "$NLOG")" = "$_first" ] && [ "$_wn" = "$EXP_W" ] \
     && tm capture-pane -p -t "$_jpane" | grep -qx again-zz; then ok job-notifies-once
  else fail job-notifies-once "window=$_wn log=[$(cat "$NLOG")]"; fi

  # job-body-raw: no markup escaping (ft010 shows text as plain and escapes
  # it again, so entities would appear literally)
  job "sleep 2sec; print '<b>x</b> & y'"
  wait_log
  EXP_M="[cmdline: sleep 2sec; print '<b>x</b> & y']
[done
<b>x</b> & y]"
  [ "${SELFTEST:-0}" = 1 ] && EXP_M=wrong
  if [ "$(cat "$NLOG")" = "$EXP_M" ]; then ok job-body-raw
  else fail job-body-raw "log=[$(cat "$NLOG")]"; fi

  # job-numbering-after-done: a finished job-N-done still holds its number
  _dn="$(tm list-windows -t cmdline -F '#{window_name}' | sed -n 's/^job-\([0-9]*\).*/\1/p' | sort -n | tail -1)"
  run_bg '^sleep 30'; _nx="$(sh "$CMD" background)"; wait_cap "❯" 15
  EXP_NX="job-$((_dn + 1))"; [ "${SELFTEST:-0}" = 1 ] && EXP_NX=job-1
  if [ "$_nx" = "$EXP_NX" ]; then ok job-numbering-after-done
  else fail job-numbering-after-done "got=$_nx want=$EXP_NX"; fi
  tm kill-window -t "cmdline:$_nx" >/dev/null 2>&1

  # job-exit-code: no output -> body is the exit line only
  job 'sleep 2sec; ^false'
  wait_log
  EXP_E="[cmdline: sleep 2sec; ^false]
[exit 1]"
  [ "${SELFTEST:-0}" = 1 ] && EXP_E=wrong
  if [ "$(cat "$NLOG")" = "$EXP_E" ]; then ok job-exit-code
  else fail job-exit-code "log=[$(cat "$NLOG")]"; fi

  # job-last-lines-argv: only the last 3 lines; quotes and backslashes reach
  # notify-send as one argument (backslash doubled: notify-send unescapes body)
  job "sleep 2sec; print l1 l2 \"it's\" 'a\\nb \$HOME'"
  wait_log
  EXP_L="[cmdline: sleep 2sec; print l1 l2 \"it's\" 'a\\nb \$HOME']
[done
l2
it's
a\\\\nb \$HOME]"
  [ "${SELFTEST:-0}" = 1 ] && EXP_L=wrong
  if [ "$(cat "$NLOG")" = "$EXP_L" ]; then ok job-last-lines-argv
  else fail job-last-lines-argv "log=[$(cat "$NLOG")] want=[$EXP_L]"; fi

  # job-interrupted: Ctrl+C from an attached terminal -> shell's 128+signal
  # (nu itself reports SIGINT as -2). send-keys on the private test server only
  : > "$NLOG"; run_bg '^sleep 30'; _job="$(sh "$CMD" background)"; wait_cap "❯" 15
  tm send-keys -t "cmdline:$_job.0" C-c
  wait_log
  EXP_I="[exit 130"; [ "${SELFTEST:-0}" = 1 ] && EXP_I=wrong
  if [ "$(sed -n 2p "$NLOG")" = "$EXP_I" ]; then ok job-interrupted
  else fail job-interrupted "log=[$(cat "$NLOG")]"; fi

  # foreground-no-notify: commands finishing in cmdline:0.0 stay silent
  : > "$NLOG"
  run_bg 'print fg-out'
  wait_cap "fg-out" 8; sleep 1.5
  EXP_F=; [ "${SELFTEST:-0}" = 1 ] && EXP_F=wrong
  if [ "$(cat "$NLOG")" = "$EXP_F" ]; then ok foreground-no-notify
  else fail foreground-no-notify "log=[$(cat "$NLOG")]"; fi

  # no-notify-send-silent: PATH without any notify-send -> no error in the job
  # pane, the shell is back at a prompt
  mkdir -p "$NDIR/nonotify"; ln -sf "$(command -v tmux)" "$NDIR/nonotify/tmux"
  printf '$env.PATH = ["%s"]\n' "$NDIR/nonotify" | sh "$CMD" send; sleep 0.8
  : > "$NLOG"
  run_bg 'sleep 2sec; print quiet-out'
  _job="$(sh "$CMD" background)"; wait_cap "❯" 15
  sleep 4
  _jt="$(tm capture-pane -p -J -S -500 -t "cmdline:$_job.0")"
  _after="$(printf '%s\n' "$_jt" | sed -En '/(ms|sec|min|hr) [0-9a-z]{13} *$/,$p')"   # from the end stamp on
  _err=; printf '%s\n' "$_jt" | grep -qiE 'error|not found|notify-send' && _err=1
  EXP_Q=; [ "${SELFTEST:-0}" = 1 ] && EXP_Q=1
  if [ -n "$_job" ] && [ -n "$_after" ] && printf '%s\n' "$_after" | grep -q '❯' \
     && [ "$_err" = "$EXP_Q" ] && [ ! -s "$NLOG" ]; then ok no-notify-send-silent
  else fail no-notify-send-silent "job=$_job err=$_err pane=[$_jt]"; fi
  tm kill-session -t cmdline >/dev/null 2>&1
  QS_CMDLINE_SHELL=sh; export QS_CMDLINE_SHELL
else
  printf 'skip background cases (no nu)\n'
fi

# ---- sp052 task 1: `state` and `reply` verbs (real nu + init.nu) ----
# state = what cmdline:0.0 is doing: idle | reply | secret. reply = one stdin
# line to the running command; prints the state it acted on. Dummy secrets only.
if command -v nu >/dev/null 2>&1; then
  tm kill-session -t cmdline >/dev/null 2>&1
  RD="$(mktemp -d /tmp/qs-cmdline-reply.XXXXXX)"
  EXP_IDLE=idle; [ "${SELFTEST:-0}" = 1 ] && EXP_IDLE=wrong

  # state-no-session: idle, creates nothing
  _out="$(sh "$CMD" state 2>&1)"; _rc=$?
  if [ $_rc -eq 0 ] && [ "$_out" = "$EXP_IDLE" ] && ! tm has-session -t =cmdline 2>/dev/null; then ok state-no-session
  else fail state-no-session "rc=$_rc out=[$_out]"; fi

  QS_CMDLINE_SHELL="nu --no-config-file -e 'source $HERE/cmdline/init.nu'"; export QS_CMDLINE_SHELL
  sh "$CMD" session
  wait_cap "❯" 15 || fail state-prompt "nu never showed a prompt"
  sleep 0.5
  # wait_state <want>: poll up to 8 s, leaves the last answer in $_st
  wait_state() { _t=0; while [ $_t -lt 80 ]; do _st="$(sh "$CMD" state 2>&1)"; [ "$_st" = "$1" ] && return 0; sleep 0.1; _t=$((_t+1)); done; return 1; }
  # st_case <name> <command> <want>: run it, check the state once it has asked
  # (its prompt, "Q>" style text given as $4, is on screen), end it with Ctrl+C
  st_case() {
    printf '%s\n' "$2" | sh "$CMD" send
    _t=0; while [ $_t -lt 80 ]; do sh "$CMD" capture | sed 's/\x1b\[[0-9;:]*m//g' | grep -q "^$4" && break; sleep 0.1; _t=$((_t+1)); done
    sleep 0.4; _st="$(sh "$CMD" state 2>&1)"
    if [ "$_st" = "$3" ]; then ok "$1"; else fail "$1" "got=[$_st] want=$3"; fi
    sh "$CMD" interrupt; wait_state idle || fail "$1-ends" "state=[$_st]"
    tm clear-history -t cmdline:0.0
  }

  if wait_state "$EXP_IDLE"; then ok state-idle; else fail state-idle "got=[$_st]"; fi
  st_case state-reply-read       "bash -c 'read -p \"name1: \" x'"          reply  'name1: '
  st_case state-secret-read-s    "bash -c 'read -s -p \"hidden2: \" x'"     secret 'hidden2: '
  st_case state-plain-nu-input   'input "name3: "'                          reply  'name3: '
  st_case state-secret-nu-input-s 'input -s "Password: "'                   secret 'Password: '
  st_case state-secret-text-user "bash -c 'read -e -p \"[x] password for jo: \" x'" secret '\[x\] password for jo: '
  st_case state-text-not-prompt  "bash -c 'echo Password changed; sleep 20'" reply 'Password changed'
  st_case state-text-whole-word  "bash -c 'read -p \"spinning: \" x'"       reply  'spinning: '
  st_case state-scrolled-out     "bash -c 'seq 700; read -s -p \"hidden4: \" x'" secret 'hidden4: '

  # rd_case <name> <reader command> <prompt> <text> <want state>: the program
  # must read exactly <text>
  rd_case() {
    rm -f "$RD/out"
    printf '%s\n' "$2" | sh "$CMD" send
    wait_cap "$3" 8; sleep 0.4
    _st="$(printf '%s\n' "$4" | sh "$CMD" reply 2>&1)"; _rc=$?
    _t=0; while [ $_t -lt 50 ] && [ ! -e "$RD/out" ]; do sleep 0.1; _t=$((_t+1)); done
    sleep 0.2
    printf '[%s]' "$4" > "$RD/want"
    if [ $_rc -eq 0 ] && [ "$_st" = "$5" ] && cmp -s "$RD/out" "$RD/want"; then ok "$1"
    else fail "$1" "rc=$_rc state=[$_st] out=[$(cat "$RD/out" 2>/dev/null)]"; fi
    wait_state idle
  }
  rd_case reply-byte-exact  "bash -c 'read -rp \"r1: \" x; printf \"[%s]\" \"\$x\" > $RD/out'"  "r1: " "-n; it's \"q\" \\t é \$HOME" reply
  rd_case reply-secret      "bash -c 'read -rsp \"r2: \" x; printf \"[%s]\" \"\$x\" > $RD/out'" "r2: " "dummy; s3" secret
  rd_case reply-empty       "bash -c 'read -rp \"r3: \" x; printf \"[%s]\" \"\$x\" > $RD/out'"  "r3: " "" reply

  # reply-idle-sends-nothing: never runs as a command
  _n0=$(tm capture-pane -p -t cmdline:0.0 | cksum)
  _st="$(printf 'touch %s/ran\n' "$RD" | sh "$CMD" reply 2>&1)"; _rc=$?; sleep 1
  if [ $_rc -eq 0 ] && [ "$_st" = idle ] && [ ! -e "$RD/ran" ] && [ "$(tm capture-pane -p -t cmdline:0.0 | cksum)" = "$_n0" ]; then
    ok reply-idle-sends-nothing
  else fail reply-idle-sends-nothing "rc=$_rc state=[$_st]"; fi

  # reply-not-in-argv / reply-no-buffer-left / reply-paste-fails-clean: a tmux
  # wrapper logs every argv; with PASTE_FAIL its paste-buffer fails
  mkdir -p "$RD/bin"
  cat > "$RD/bin/tmux" <<SH
#!/bin/sh
printf '%s\\n' "\$*" >> "$RD/argv"
if [ -n "\${PASTE_FAIL:-}" ]; then   # the paste target does not exist
  for a in "\$@"; do shift; [ "\$a" = cmdline:0.0 ] && a=cmdline:99.9; set -- "\$@" "\$a"; done
fi
$(command -v tmux) "\$@"; rc=\$?
case " \$* " in *' load-buffer '*) touch "$RD/loaded"; sleep "\${LOAD_LAG:-0}" ;; esac
exit \$rc
SH
  chmod +x "$RD/bin/tmux"; : > "$RD/argv"
  printf '%s\n' "bash -c 'read -rsp \"r4: \" x; read -rsp \"r5: \" y; sleep 1'" | sh "$CMD" send
  wait_cap "r4: " 8; sleep 0.4
  _st="$(printf 'dummy-Zq9\n' | PASTE_FAIL=1 PATH="$RD/bin:$PATH" sh "$CMD" reply 2>/dev/null)"; _rc=$?
  if [ $_rc -ne 0 ] && [ -z "$_st" ] && grep -q paste-buffer "$RD/argv" && [ -z "$(tm list-buffers 2>/dev/null)" ]; then ok reply-paste-fails-clean
  else fail reply-paste-fails-clean "rc=$_rc state=[$_st] buffers=$(tm list-buffers 2>/dev/null | wc -l)"; fi
  printf 'dummy-Zq9\n' | PATH="$RD/bin:$PATH" sh "$CMD" reply >/dev/null 2>&1; _rc=$?
  if [ $_rc -eq 0 ] && wait_cap "r5: " 5 && ! grep -q 'Zq9' "$RD/argv"; then ok reply-not-in-argv
  else fail reply-not-in-argv "rc=$_rc"; fi
  if [ $_rc -eq 0 ] && [ -z "$(tm list-buffers 2>/dev/null)" ]; then ok reply-no-buffer-left
  else fail reply-no-buffer-left "rc=$_rc"; fi

  # reply-killed-no-buffer: TERM right after the text reached tmux (quickshell
  # stops the script) must not leave it in a buffer (dotfiles-zeod)
  sh "$CMD" interrupt; wait_state idle; rm -f "$RD/loaded"
  printf '%s\n' "bash -c 'read -rsp \"r6: \" x; sleep 1'" | sh "$CMD" send
  wait_cap "r6: " 8; sleep 0.4
  printf 'dummy-Zq9\n' > "$RD/in"
  LOAD_LAG=2 PATH="$RD/bin:$PATH" sh "$CMD" reply < "$RD/in" >/dev/null 2>&1 & _rp=$!
  _t=0; while [ $_t -lt 50 ] && [ ! -e "$RD/loaded" ]; do sleep 0.1; _t=$((_t+1)); done
  kill -TERM "$_rp"; wait "$_rp" 2>/dev/null
  if [ -e "$RD/loaded" ] && [ -z "$(tm list-buffers 2>/dev/null)" ]; then ok reply-killed-no-buffer
  else fail reply-killed-no-buffer "buffers=$(tm list-buffers 2>/dev/null | wc -l)"; fi

  rm -rf "$RD"
  tm kill-session -t cmdline >/dev/null 2>&1
  QS_CMDLINE_SHELL=sh; export QS_CMDLINE_SHELL
else
  printf 'skip state/reply cases (no nu)\n'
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
  rm -rf "$DT" "$NDIR"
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
# a slow delivery: the state is read, the text not yet in the pane
[ -e "$STUB_DIR/load.lag" ] && case " \$* " in *' load-buffer '*) sleep 0.7 ;; esac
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
# sp051 task 3 stubs: launcher, background verb, a terminal binary on PATH
cat > "$DBIN/launch" <<SH
#!/bin/sh
echo "\$*" >> "$STUB_DIR/launch.log"
SH
cat > "$DBIN/bg" <<SH
#!/bin/sh
[ -s "$STUB_DIR/bg.mode" ] || exit 0
"$REAL_TMUX" \$QS_CMDLINE_TMUX list-windows -t cmdline -F '#{window_name}' | grep -qx job-1 \\
  || "$REAL_TMUX" \$QS_CMDLINE_TMUX new-window -d -t cmdline:7 -n job-1 sh
echo job-1
SH
printf '#!/bin/sh\nexit 0\n' > "$DBIN/qsterm-$$"
chmod +x "$DBIN/launch" "$DBIN/bg" "$DBIN/qsterm-$$"
chmod +x "$DBIN/tmux" "$DBIN/carapace"
: > "$STUB_DIR/tmux.log"
# history seed: 520 lines, cap is 500
i=1; while [ $i -le 520 ]; do echo "seed$i"; i=$((i+1)); done > "$DSTATE/quickshell/cmdline-history"

cat > "$DCFG/shell.qml" <<'QML'
import Quickshell
import Quickshell.Io
import QtQuick
import "./Common"

ShellRoot {
  Cmdline { id: dlg; maxCols: 1000 }   // uncapped: the layout tests use the full width
  IpcHandler {
    target: "cmdlinetest"
    function out(): string { return dlg.outputHtml }
    function inp(): string { return dlg.inputText }
    function shown(): string { return dlg.shown ? "1" : "0" }
    function focus(): string { return dlg.focusState }
    function activate(on: bool): string { dlg._focusChanged(on); return dlg.focusState }
    function status(): string { return dlg.statusText }
    function running(): string { return dlg.blockRunning ? "1" : "0" }
    function mode(): string { return dlg.inputMode }
    function forcestate(v: string): string { dlg._paneState = v; return dlg.inputMode }
    function histmode(): string { return dlg.histSearch ? "1" : "0" }
    function placeholder(): string { return dlg.placeholderText }
    function rows(): string { return String(dlg.rowCount()) }
    function exitline(): string { return dlg.exitLineText }
    // sp050 task 2 layout probes (window coords == screen coords under Xvfb)
    function geom(): string { return [dlg.inputRowY, dlg.inputRowH, dlg.resultsBottom, dlg.dropdownTop, dlg.screenH].join(" ") }
    function outvis(): string { return dlg.outputVisible ? "1" : "0" }
    function paneltop(): string { return String(dlg.panelTop) }
    function res(): string { return [dlg.resultsTop, dlg.outTextBottom, dlg.outAtEnd ? 1 : 0].join(" ") }
    function scroll(): string { return dlg.outScroll }
    function wrap(): string { return dlg.outWrapMode }
    function row(i: int): string { return dlg.rowText(i) }
    function rowfmt(i: int): string { return dlg.rowFormat(i) }
    function termbtn(): string { return [dlg.termBtnX, dlg.termBtnY, dlg.termBtnW, dlg.termBtnH, dlg.termBtnVisible ? 1 : 0].join(" ") }
    function tabbtn(): string { return [dlg.tabBtnX, dlg.tabBtnY, dlg.tabBtnW, dlg.tabBtnH, dlg.tabBtnVisible ? 1 : 0].join(" ") }
    function inputright(): string { return String(dlg.inputRight) }
    function panelright(): string { return String(dlg.panelRight) }
    function maxcols(n: int): string { dlg.maxCols = n; return String(DialogTheme.textLeftMargin) }
    function charw(): string { return String(dlg.charW) }
    function statusbox(): string { return [dlg.statusTop, dlg.statusH].join(" ") }
    function wrapsplits(): string { return dlg.outWordSplits() }
    function maxrowsfor(h: int): string { return String(dlg.maxRowsFor(h)) }
    function masked(): string { return dlg.masked ? "1" : "0" }
    // fake a screen-size change (rotation / scale): what the bar publishes live
    function screenw(w: int): string { ScreenSize.width = w; return String(ScreenSize.width) }
    function inputleft(): string { return String(dlg.inputLeft) }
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
  # WSLg mounts /tmp/.X11-unix read-only: no socket file can be made there, so
  # retry on the abstract socket only, at a number no session uses
  _n=90
  while [ -z "$DPY" ] && [ $_n -lt 100 ]; do
    "$XVFB" ":$_n" -nolisten unix -screen 0 1080x2400x24 >"$DT/xvfb.log" 2>&1 &
    XVFB_PID=$!; sleep 1
    if kill -0 "$XVFB_PID" 2>/dev/null; then DPY=":$_n"; else _n=$((_n+1)); fi
  done
fi
if [ -z "$DPY" ]; then fail dialog-xvfb "no display"; else
env -u SWAYSOCK -u KWI3SOCK -u WAYLAND_DISPLAY DISPLAY="$DPY" QT_QPA_PLATFORM=xcb \
  PATH="$DBIN:$PATH" STUB_DIR="$STUB_DIR" QS_CMDLINE_SH="$CMD"  \
  QS_CMDLINE_LAUNCH="$DBIN/launch" QS_CMDLINE_BACKGROUND_CMD="$DBIN/bg" QS_CMDLINE_TERM="qsterm-$$" \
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

# history-up: Up/Down walk history on an empty line, Down restores the draft
typ 'zzqq'; key Return; sleep 0.3
typ 'zzqq '; key Return; sleep 0.3   # ("zzqq " is "zzqq": stored once)
key Up;   a=$(wait_inp 'zzqq' 2 && echo y)
key Up;   b=$(wait_inp 'echo dlg-$((40+2))' 2 && echo y)
key Down; c=$(wait_inp 'zzqq' 2 && echo y)
key Down; d=$(wait_inp '' 2 && echo y)
if [ "$a$b$c$d" = yyyy ]; then ok history-up; else fail history-up "steps=$a$b$c$d"; fi

# history-no-hints-empty: no dropdown before the first character
EXP_NH=0; [ "$SELFTEST" = 1 ] && EXP_NH=1
if [ "$(qipc call cmdlinetest rows)" = "$EXP_NH" ]; then ok history-no-hints-empty
else fail history-no-hints-empty "rows=[$(qipc call cmdlinetest rows)]"; fi

# history-default: typing shows the history (each command once, most used
# and newest first), fuzzy, the matched letters highlighted (rich text)
typ 'zq'; sleep 0.3
_h="$(qipc call cmdlinetest row 0)"; _h1="$(qipc call cmdlinetest row 1)"
case "$_h" in *"<b>z</b>"*"<b>q</b>"*) _hok=1 ;; *) _hok= ;; esac
if [ -n "$_hok" ] && [ "$(qipc call cmdlinetest rows)" -ge 1 ] && [ "$(qipc call cmdlinetest rowfmt 0)" = other ]; then ok history-default
else fail history-default "row0=[$_h] rows=[$(qipc call cmdlinetest rows)] fmt=[$(qipc call cmdlinetest rowfmt 0)]"; fi
for _k in 1 2; do dx key BackSpace; done; sleep 0.3

# history-tab-picks: Tab puts the found command in the input, completions on
typ 'dlg42'; sleep 0.3
key Tab
if wait_inp 'echo dlg-$((40+2))' 2 && [ "$(qipc call cmdlinetest histmode)" = 0 ]; then ok history-tab-picks
else fail history-tab-picks "input=[$(qipc call cmdlinetest inp)] histmode=$(qipc call cmdlinetest histmode)"; fi
for _k in $(seq 1 24); do dx key BackSpace; done; sleep 0.3
key ctrl+r   # back to the history

# history-enter-runs-found: Enter runs the found command, not the query
typ 'dlg42'; key Return
if wait_out 'dlg-42' 3 && wait_inp '' && [ "$(qipc call cmdlinetest histmode)" = 1 ]; then ok history-enter-runs-found
else fail history-enter-runs-found "out=[$(qipc call cmdlinetest out)] input=[$(qipc call cmdlinetest inp)]"; fi

# tab-completes: stub carapace -> `nmcli c` becomes `nmcli connection `
# (dotfiles-rxt5: no fixed sleeps - under host load keystrokes and the
# debounced carapace reply arrive late, so wait for the real state)
key ctrl+r   # the completions (the dropdown shows the history by default)
_tc=0
while [ $_tc -lt 3 ]; do
  typ 'nmcli c'
  wait_inp 'nmcli c' 3 && break
  for _k in 1 2 3 4 5 6 7 8 9 10; do dx key BackSpace; done; sleep 0.3
  _tc=$((_tc+1))
done
_r=0; while [ $_r -lt 50 ]; do [ "$(qipc call cmdlinetest row 0)" = connection ] && break; sleep 0.1; _r=$((_r+1)); done
key Tab
if wait_inp 'nmcli connection ' 3; then ok tab-completes
else fail tab-completes "input=[$(qipc call cmdlinetest inp)] row0=[$(qipc call cmdlinetest row 0)] retypes=$_tc"; fi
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

# panel-margins-equal (user 2026-12-12, overrides input-x-like-dialogs):
# the wide panel is centred, same space left and right (no kwi3 grid under
# Xvfb, so exact), and keeps the 16 px minimum margin on the 1080 px screen
_il="$(qipc call cmdlinetest inputleft)"; _pr="$(qipc call cmdlinetest panelright)"
_rm=$(( 1080 - _pr ))
if [ -n "$_il" ] && [ -n "$_pr" ] && [ "$_il" = "$_rm" ] && [ "$_il" -ge 16 ]; then ok panel-margins-equal
else fail panel-margins-equal "left=[$_il] right=[$_rm]"; fi
# panel-margins-two-chars (user 2026-12-12): each side is 2 characters of
# the dialog font wide (rounded up), not a fixed pixel margin
_cw="$(qipc call cmdlinetest charw)"; _m2=$(awk -v c="$_cw" 'BEGIN{v=2*c; i=int(v); if (v>i) i++; print i}')
if [ -n "$_cw" ] && [ "$_il" = "$_m2" ] && [ "$_rm" = "$_m2" ]; then ok panel-margins-two-chars
else fail panel-margins-two-chars "left=[$_il] right=[$_rm] want=[$_m2] charW=[$_cw]"; fi
# panel-width-cap (user 2026-12-15): at most maxCols characters plus the text
# padding, still centred (1 px for an odd remainder)
_tm="$(qipc call cmdlinetest maxcols 60)"; sleep 0.2
_il="$(qipc call cmdlinetest inputleft)"; _pr="$(qipc call cmdlinetest panelright)"
_want=$(awk -v c="$_cw" -v m="$_tm" 'BEGIN{v=60*c; i=int(v); if (v>i) i++; print i+2*m}')
[ "$SELFTEST" = 1 ] && _want=0
if [ -n "$_il" ] && [ $(( _pr - _il )) = "$_want" ] && [ "$(absd "$_il" $(( 1080 - _pr )))" -le 1 ]; then ok panel-width-cap
else fail panel-width-cap "left=[$_il] right=[$_pr] want width=[$_want]"; fi
qipc call cmdlinetest maxcols 1000 >/dev/null; sleep 0.2
# reopen-full-screen: a size the window manager gave the window (tiled) is
# dropped on the next open; it used to stick and put the panel off-centre
dx windowsize "$(winid)" 624 1008; sleep 0.4
qipc call cmdline toggle >/dev/null; sleep 0.4
qipc call cmdline toggle >/dev/null; sleep 0.6
_w="$(winid)"; [ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.4
_ws="$(dx getwindowgeometry --shell "$_w" | sed -n 's/^WIDTH=//p;s/^HEIGHT=//p' | tr '\n' ' ')"
EXP_WS="1080 2400 "; [ "$SELFTEST" = 1 ] && EXP_WS="624 1008 "
if [ "$_ws" = "$EXP_WS" ]; then ok reopen-full-screen
else fail reopen-full-screen "size=[$_ws] want=[$EXP_WS]"; fi

# ---- dotfiles-oj0f: output area hidden on open, shown after first command ----
# output-hidden-on-open: fresh show() = no panel above the input row
IY0=$IY
EXP_OV=0; [ "$SELFTEST" = 1 ] && EXP_OV=1
if [ "$(qipc call cmdlinetest outvis)" = "$EXP_OV" ] && [ "$(absd "$(qipc call cmdlinetest paneltop)" "$IY0")" -le 1 ]; then ok output-hidden-on-open
else fail output-hidden-on-open "outvis=$(qipc call cmdlinetest outvis) paneltop=$(qipc call cmdlinetest paneltop) inputY=$IY0"; fi
# empty-enter-keeps-hidden: an empty line runs nothing, shows nothing
key Return; sleep 0.4
if [ "$(qipc call cmdlinetest outvis)" = "$EXP_OV" ]; then ok empty-enter-keeps-hidden
else fail empty-enter-keeps-hidden "outvis=$(qipc call cmdlinetest outvis)"; fi

# dropdown below the input; input stays centered with rows showing
key ctrl+r   # the completions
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
IY=$(gf 1); IH=$(gf 2)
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

# wrap-word-boundary: a ~300-char line of short words (lengths 2..8, so a
# wrap column lands mid-word unless the wrap is at word boundaries) is laid
# out; wrapsplits() reads the REAL layout (outText.positionToRectangle of
# each word's first and last char) and answers "<lines> <splits>":
# splits = words broken across lines although they fit on one line.
EXP_WRAP=Wrap; [ "$SELFTEST" = 1 ] && EXP_WRAP=WrapAnywhere
typ 'for w in $(seq 100 150); do printf "%.$((w%7+2))d " $w; done; echo'; key Return
wait_out '00150' 3
# (dotfiles-zxt8: no fixed sleep - wait until the block finished and the
# layout read is stable: two identical reads 0.3 s apart, max ~6 s)
_w=0; while [ $_w -lt 30 ]; do [ "$(qipc call cmdlinetest running)" = 0 ] && break; sleep 0.1; _w=$((_w+1)); done
_prev=; _w=0
while [ $_w -lt 20 ]; do
  _cur="$(qipc call cmdlinetest wrapsplits)"
  [ -n "$_cur" ] && [ "$_cur" = "$_prev" ] && break
  _prev="$_cur"; sleep 0.3; _w=$((_w+1))
done
set -- $_cur
EXP_SPLITS=0; [ "$SELFTEST" = 1 ] && EXP_SPLITS=1
if [ "$(qipc call cmdlinetest wrap)" = "$EXP_WRAP" ] && [ "${1:-0}" -ge 3 ] && [ "${2:-x}" = "$EXP_SPLITS" ]; then
  ok wrap-word-boundary
else fail wrap-word-boundary "mode=[$(qipc call cmdlinetest wrap)] lines/splits=[$*]"; fi

# results-bottom-aligned: 3 lines of output end at the input row
typ 'printf "l1\nl2\nl3\n"'; key Return; wait_out l3 3; sleep 0.5
set -- $(qipc call cmdlinetest res); IY=$(gf 1)
if [ -n "${2:-}" ] && [ "$(absd "${2%.*}" "$IY")" -le 2 ]; then ok results-bottom-aligned
else fail results-bottom-aligned "res=[$*] inputY=$IY"; fi

# output-shown-after-submit + input-centered-both-states
EXP_OS=1; [ "$SELFTEST" = 1 ] && EXP_OS=0
case "$(qipc call cmdlinetest out)" in *l3*) _hasl3=1 ;; *) _hasl3= ;; esac
if [ "$(qipc call cmdlinetest outvis)" = "$EXP_OS" ] && [ -n "$_hasl3" ] && [ "$(qipc call cmdlinetest paneltop)" -lt "$IY0" ]; then ok output-shown-after-submit
else fail output-shown-after-submit "outvis=$(qipc call cmdlinetest outvis) out=[$(qipc call cmdlinetest out)]"; fi
if [ "$(gf 1)" = "$IY0" ]; then ok input-centered-both-states
else fail input-centered-both-states "inputY before=$IY0 after=$(gf 1)"; fi

# results-scroll-newest: 400 lines fill the capped results area (half the
# space above the input, never up to the top edge) and show the newest
typ 'seq 1 400'; key Return; wait_out 400 4; sleep 0.8
set -- $(qipc call cmdlinetest res)
_iy=$(gf 1); _cap=$(( (${_iy%.*} - 16) / 2 )); _exp=$(( ${_iy%.*} - _cap ))
# the cap is rounded DOWN to whole lines (out-height-whole-lines), so the top
# sits at most one line (<= 24 px) below the exact half-way point
if [ -n "${1:-}" ] && [ "${1%.*}" -ge $((_exp - 2)) ] && [ "${1%.*}" -le $((_exp + 24)) ] && [ "${3:-0}" = 1 ]; then ok results-scroll-newest
else fail results-scroll-newest "res=[$*] expTop=$_exp inputY=$_iy"; fi

# out-height-whole-lines / scroll-snaps-to-line (user 2026-12-13): the
# results area is a whole number of lines tall and its scroll position never
# rests mid-line - neither at the bottom nor after a wheel scroll.
_whole() { awk -v a="$1" -v b="$2" 'BEGIN{ if (b<=0) {print 0; exit}; q=a/b; d=q-int(q+0.5); if (d<0) d=-d; print (d<0.02)?1:0 }'; }
set -- $(qipc call cmdlinetest scroll)   # contentY height lineH x y w
if [ "$(_whole "$2" "$3")" = 1 ] && [ "$(_whole "$1" "$3")" = 1 ]; then ok out-height-whole-lines
else fail out-height-whole-lines "contentY=$1 height=$2 lineH=$3"; fi
_y0=$1
dx mousemove $(awk -v x="$4" -v w="$6" 'BEGIN{print int(x+w/2)}') $(awk -v y="$5" -v h="$2" 'BEGIN{print int(y+h/2)}')
dx click 4; sleep 0.15; dx click 4; sleep 0.15; dx click 4; sleep 1.0
set -- $(qipc call cmdlinetest scroll)
if awk -v a="$1" -v b="$_y0" 'BEGIN{exit !(a<b)}' && [ "$(_whole "$1" "$3")" = 1 ]; then ok scroll-snaps-to-line
else fail scroll-snaps-to-line "contentY before=$_y0 after=$1 lineH=$3"; fi

# tab-button-no-overlap: the button sits right of the input (never over the
# TextInput), is one input row square and ends at the panel's right edge
set -- $(qipc call cmdlinetest tabbtn); _ir="$(qipc call cmdlinetest inputright)"; IH=$(gf 2)
_pr="$(qipc call cmdlinetest panelright)"
EXP_BW="$IH"; [ "$SELFTEST" = 1 ] && EXP_BW=56
if [ -n "$_ir" ] && [ "${1:-0}" -ge "$_ir" ] && [ "${3:-}" = "$EXP_BW" ] && [ "${4:-}" = "$IH" ] \
   && [ "$(absd $(( ${1:-0} + ${3:-0} )) "${_pr:-0}")" -le 1 ]; then
  ok tab-button-no-overlap
else fail tab-button-no-overlap "btn=[$*] inputRight=[$_ir] panelRight=[$_pr] inputRowH=$IH"; fi

# dropdown-min-rows-short-screen: the dropdown row budget never drops under 3
# (a 200 px screen leaves room for ~1 row below the centered input)
EXP_MIN=3; [ "$SELFTEST" = 1 ] && EXP_MIN=99
_m1="$(qipc call cmdlinetest maxrowsfor 200)"; _m2="$(qipc call cmdlinetest maxrowsfor 2400)"
if [ -n "$_m1" ] && [ "$_m1" -ge "$EXP_MIN" ] && [ "$_m2" -ge "$_m1" ]; then ok dropdown-min-rows-short-screen
else fail dropdown-min-rows-short-screen "rows(200)=[$_m1] rows(2400)=[$_m2]"; fi

# ============ sp051 task 3 (dotfiles-21we.3): terminal button — BEGIN ======
# stubs (in $STUB_DIR; the dialog's env points QS_CMDLINE_LAUNCH/_BACKGROUND_CMD at them)
launchlog() { cat "$STUB_DIR/launch.log" 2>/dev/null; }
reopen() {
  qipc call cmdline toggle >/dev/null
  _w=; _i=0; while [ $_i -lt 30 ]; do _w="$(winid)"; [ -n "$_w" ] && break; sleep 0.2; _i=$((_i+1)); done
  [ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.4
}
click_term() { set -- $(qipc call cmdlinetest termbtn)
  [ "${5:-0}" = 1 ] && { dx mousemove $(( $1 + $3/2 )) $(( $2 + $4/2 )); sleep 0.1; dx click 1; sleep 0.5; }; }
wait_launch() { _t=0; while [ $_t -lt 30 ]; do [ -s "$STUB_DIR/launch.log" ] && return 0; sleep 0.1; _t=$((_t+1)); done; return 1; }

# terminal-button-no-overlap: ⤢ sits between the input and ⇥, one input row
# square, same row, nothing overlapping
set -- $(qipc call cmdlinetest termbtn); _ir="$(qipc call cmdlinetest inputright)"; IH=$(gf 2)
set -- "$@" $(qipc call cmdlinetest tabbtn)
EXP_TW="$IH"; [ "$SELFTEST" = 1 ] && EXP_TW=56
if [ -n "$_ir" ] && [ "${1:-0}" -ge "$_ir" ] && [ "${3:-}" = "$EXP_TW" ] && [ "${4:-}" = "$IH" ] && [ "${5:-0}" = 1 ] \
   && [ "$(absd $(( ${1:-0} + ${3:-0} )) "${6:-0}")" -le 1 ] && [ "${2:-}" = "${7:-x}" ]; then
  ok terminal-button-no-overlap
else fail terminal-button-no-overlap "btns=[$*] inputRight=[$_ir] inputRowH=$IH"; fi

# terminal-idle-main: nothing running -> main window, dialog hides
: > "$STUB_DIR/launch.log"; : > "$STUB_DIR/bg.mode"
click_term; wait_launch
EXP_TI="qsterm-$$ --session cmdline:0"; [ "$SELFTEST" = 1 ] && EXP_TI="qsterm-$$ --session cmdline"
if [ "$(launchlog)" = "$EXP_TI" ] && [ "$(qipc call cmdlinetest shown)" = 0 ]; then ok terminal-idle-main
else fail terminal-idle-main "log=[$(launchlog)] shown=$(qipc call cmdlinetest shown)"; fi

# terminal-running-job: backgrounded job window is the target
reopen
: > "$STUB_DIR/launch.log"; echo job > "$STUB_DIR/bg.mode"
click_term; wait_launch
if [ "$(launchlog)" = "qsterm-$$ --session cmdline:7" ] && [ "$(qipc call cmdlinetest shown)" = 0 ]; then ok terminal-running-job
else fail terminal-running-job "log=[$(launchlog)] shown=$(qipc call cmdlinetest shown)"; fi

# ctrl-t-same-path: Ctrl+T does the same
reopen
: > "$STUB_DIR/launch.log"; echo job > "$STUB_DIR/bg.mode"
key ctrl+t; wait_launch; sleep 0.3
if [ "$(launchlog)" = "qsterm-$$ --session cmdline:7" ] && [ "$(qipc call cmdlinetest shown)" = 0 ]; then ok ctrl-t-same-path
else fail ctrl-t-same-path "log=[$(launchlog)] shown=$(qipc call cmdlinetest shown)"; fi

# terminal-missing-stays: no terminal binary -> status line, dialog stays
reopen
: > "$STUB_DIR/launch.log"; mv "$DBIN/qsterm-$$" "$DBIN/qsterm.off"
click_term; sleep 0.6
if [ ! -s "$STUB_DIR/launch.log" ] && [ "$(qipc call cmdlinetest shown)" = 1 ] \
   && qipc call cmdlinetest status | grep -q 'no terminal'; then ok terminal-missing-stays
else fail terminal-missing-stays "log=[$(launchlog)] shown=$(qipc call cmdlinetest shown) status=[$(qipc call cmdlinetest status)]"; fi
mv "$DBIN/qsterm.off" "$DBIN/qsterm-$$"

# terminal-hidden-masked: masked prompt hides ⤢ and Ctrl+T does nothing
: > "$STUB_DIR/launch.log"
_before="$(qipc call cmdlinetest termbtn | cut -d' ' -f5)"
qipc call cmdline askpass 'pw?' "$DT/ask-fifo-t3" >/dev/null; sleep 0.5
_mb="$(qipc call cmdlinetest termbtn | cut -d' ' -f5)"
key ctrl+t; sleep 0.5
if [ "$_before" = 1 ] && [ "$_mb" = 0 ] && [ ! -s "$STUB_DIR/launch.log" ] && [ "$(qipc call cmdlinetest masked)" = 1 ]; then
  ok terminal-hidden-masked
else fail terminal-hidden-masked "before=$_before masked=$_mb log=[$(launchlog)]"; fi
key Escape; sleep 0.4
tm kill-window -t cmdline:7 >/dev/null 2>&1
# ============ sp051 task 3 — END ===========================================

# tab-button-hidden-masked: masked prompt hides the button
if [ "$(qipc call cmdlinetest tabbtn | cut -d' ' -f5)" = 1 ]; then _before=1; else _before=0; fi
qipc call cmdline askpass 'pw?' "$DT/ask-fifo" >/dev/null; sleep 0.5
_masked_btn="$(qipc call cmdlinetest tabbtn | cut -d' ' -f5)"
if [ "$_before" = 1 ] && [ "$_masked_btn" = 0 ]; then ok tab-button-hidden-masked
else fail tab-button-hidden-masked "visible before=$_before while masked=[$_masked_btn]"; fi
key Escape; sleep 0.4

# tap-status-stays: the empty answer above fails ("prompt expired" status
# line, part of the panel); a tap on that status line keeps the dialog shown
_t=0; while [ $_t -lt 40 ]; do [ -n "$(qipc call cmdlinetest status)" ] && break; sleep 0.1; _t=$((_t+1)); done
set -- $(qipc call cmdlinetest statusbox)
if [ "${2:-0}" -gt 0 ]; then dx mousemove 300 $(( $1 + $2/2 )); sleep 0.1; dx click 1; sleep 0.3; fi
EXP_SS=1; [ "$SELFTEST" = 1 ] && EXP_SS=0
if [ "${2:-0}" -gt 0 ] && [ "$(qipc call cmdlinetest shown)" = "$EXP_SS" ]; then ok tap-status-stays
else fail tap-status-stays "statusbox=[$*] shown=$(qipc call cmdlinetest shown)"; fi

# tap-outside-masked-cancels: a tap outside the panel while masked answers
# the pending askpass with "" (like Esc): the FIFO reader gets EOF + nothing,
# masked mode ends, the dialog stays shown
mkfifo "$DT/ask-fifo2"
cat "$DT/ask-fifo2" > "$DT/ask-ans" 2>/dev/null & CAT_PID=$!
qipc call cmdline askpass 'pw?' "$DT/ask-fifo2" >/dev/null; sleep 0.5
_m0="$(qipc call cmdlinetest masked)"
dx mousemove 5 5; sleep 0.1; dx click 1; sleep 0.2
_t=0; while [ $_t -lt 30 ] && kill -0 "$CAT_PID" 2>/dev/null; do sleep 0.1; _t=$((_t+1)); done
if kill -0 "$CAT_PID" 2>/dev/null; then _cat=alive; kill "$CAT_PID" 2>/dev/null; else _cat=done; fi
wait "$CAT_PID" 2>/dev/null
_ans="$(wc -c < "$DT/ask-ans" | tr -d ' ')"
EXP_SHOWN=1; [ "$SELFTEST" = 1 ] && EXP_SHOWN=0
if [ "$_m0" = 1 ] && [ "$_cat" = done ] && [ "$_ans" = 0 ] && [ "$(qipc call cmdlinetest masked)" = 0 ] \
   && [ "$(qipc call cmdlinetest shown)" = "$EXP_SHOWN" ]; then ok tap-outside-masked-cancels
else fail tap-outside-masked-cancels "masked before=$_m0 reader=$_cat ans=${_ans}B masked=$(qipc call cmdlinetest masked) shown=$(qipc call cmdlinetest shown)"; fi

# askpass-placeholder-follows-mode: after a password prompt ends, the
# placeholder follows the dropdown mode again ("history" by default, Ctrl+R
# "command"), not a fixed string left by the prompt
_p0="$(qipc call cmdlinetest placeholder)"
key ctrl+r; sleep 0.2; _p1="$(qipc call cmdlinetest placeholder)"
key ctrl+r; sleep 0.2; _p2="$(qipc call cmdlinetest placeholder)"
if [ "$_p0" = history ] && [ "$_p1" = command ] && [ "$_p2" = history ]; then ok askpass-placeholder-follows-mode
else fail askpass-placeholder-follows-mode "placeholder after=[$_p0] ctrl+r=[$_p1] ctrl+r=[$_p2]"; fi

# tap-inside-stays: a tap on the panel (input row, output area) keeps it shown
IY=$(gf 1); IH=$(gf 2)
dx mousemove 300 $(( IY + IH/2 )); sleep 0.1; dx click 1; sleep 0.3
_s1="$(qipc call cmdlinetest shown)"
set -- $(qipc call cmdlinetest res)
dx mousemove 300 $(( (${1%.*} + IY) / 2 )); sleep 0.1; dx click 1; sleep 0.3
_s2="$(qipc call cmdlinetest shown)"
typ 'zq'; _k="$(qipc call cmdlinetest inp)"     # the output tap took no keyboard focus
dx key BackSpace; dx key BackSpace; sleep 0.3
if [ "$_s1$_s2" = 11 ] && [ "$_k" = zq ]; then ok tap-inside-stays
else fail tap-inside-stays "shown after input tap=$_s1 output tap=$_s2 typed=[$_k]"; fi

# tap-outside-hides: a tap outside the panel hides the dialog (like Esc)
dx mousemove 5 5; sleep 0.1; dx click 1; sleep 0.4
EXP_HID=0; [ "$SELFTEST" = 1 ] && EXP_HID=1
if [ "$(qipc call cmdlinetest shown)" = "$EXP_HID" ]; then ok tap-outside-hides
else fail tap-outside-hides "shown=$(qipc call cmdlinetest shown)"; fi
# leave the dialog hidden for the next sections
if [ "$(qipc call cmdlinetest shown)" = 1 ]; then qipc call cmdline toggle >/dev/null; sleep 0.5; fi

# output-hidden-on-reopen: earlier output exists, a fresh show() hides it again
qipc call cmdline toggle >/dev/null; sleep 0.8
if [ "$(qipc call cmdlinetest outvis)" = "$EXP_OV" ]; then ok output-hidden-on-reopen
else fail output-hidden-on-reopen "outvis=$(qipc call cmdlinetest outvis)"; fi
qipc call cmdline toggle >/dev/null; sleep 0.5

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

  # no-prompt-lines: no prompt indicator, no echoed command, no stamps
  _bad=
  case "$_o" in *"❯"*|*"&gt; "*|*print*|*[0-9][0-9]:[0-9][0-9]:[0-9][0-9]*|*QSB*|*QSE*|*"$MK"*) _bad=1 ;; esac
  if [ -n "$_o" ] && [ -z "$_bad" ]; then ok no-prompt-lines; else fail no-prompt-lines "out=[$_o]"; fi

  # streaming-live: partial output visible while the command runs
  typ 'for i in 1..4 { print $"tick-($i)"; sleep 1sec }'; key Return
  _live=; wait_out tick-1 3 && { _o="$(qipc call cmdlinetest out)"; case "$_o" in *tick-4*) ;; *) [ "$(qipc call cmdlinetest running)" = 1 ] && _live=1 ;; esac; }
  if [ -n "$_live" ] && wait_out tick-4 6; then ok streaming-live
  else fail streaming-live "live=$_live out=[$(qipc call cmdlinetest out)]"; fi
  sleep 0.5

  # exit-line-success: a command that worked gets "exit 0 <run time>" under
  # its output ("exit 0 1sec 1xxms" for a 1.1sec sleep)
  typ 'sleep 1100ms; print ok-ddd'; key Return
  _t=0; _el=; while [ $_t -lt 40 ]; do _el="$(qipc call cmdlinetest exitline)"; case "$_el" in "exit 0 "*) break ;; esac; sleep 0.1; _t=$((_t+1)); done
  case "$_el" in "exit 0 1sec "*ms) ok exit-line-success ;; *) fail exit-line-success "exitline=[$_el] out=[$(qipc call cmdlinetest out)]" ;; esac

  # empty-output-exit-code: `false` -> "exit 1 <run time>" on the line under
  # the (empty) output, above the input; not in the status row
  typ '^false'; key Return
  _t=0; _st=; while [ $_t -lt 40 ]; do _st="$(qipc call cmdlinetest exitline)"; case "$_st" in "exit 1 "*) break ;; esac; sleep 0.1; _t=$((_t+1)); done
  _o="$(qipc call cmdlinetest out)"
  EXP_EL="exit 1"; [ "$SELFTEST" = 1 ] && EXP_EL="exit 2"
  if [ "$_o" = "" ] && case "$_st" in "$EXP_EL "*ms) true ;; *) false ;; esac && [ "$(qipc call cmdlinetest status)" = "" ]; then ok empty-output-exit-code
  else fail empty-output-exit-code "exitline=[$_st] status=[$(qipc call cmdlinetest status)] out=[$_o]"; fi

  # exit-status-cleared-on-hide: hide + reopen drops the old "exit 1"
  # (user 2026-12-12); it must not come back on the next capture tick
  qipc call cmdline toggle >/dev/null; sleep 0.4; qipc call cmdline toggle >/dev/null; sleep 1.0
  _st2="$(qipc call cmdlinetest exitline)"
  if [ "$_st2" = "" ] && [ "$(qipc call cmdlinetest shown)" = 1 ]; then ok exit-status-cleared-on-hide
  else fail exit-status-cleared-on-hide "status after reopen=[$_st2]"; fi

  # hide-on-unfocus (user 2026-12-12): after the window was active, losing
  # activation hides it; a fresh show() that was never active is not hidden.
  # Xvfb has no window manager, so Qt never marks the window active: the
  # test drives the activation feed (_focusChanged) the window wires to
  # Window.onActiveChanged.
  _a0="$(qipc call cmdlinetest shown)"
  qipc call cmdlinetest activate false >/dev/null; sleep 0.2
  _a1="$(qipc call cmdlinetest shown)"            # never active: must stay
  qipc call cmdlinetest activate true >/dev/null
  qipc call cmdlinetest activate false >/dev/null; sleep 0.8
  _a2="$(qipc call cmdlinetest shown)"            # active then lost: hidden (after 500 ms)
  qipc call cmdline toggle >/dev/null; sleep 0.4
  qipc call cmdlinetest activate false >/dev/null; sleep 0.2
  _a3="$(qipc call cmdlinetest shown)"            # reopened, not yet active: stays
  if [ "$_a0" = 1 ] && [ "$_a1" = 1 ] && [ "$_a2" = 0 ] && [ "$_a3" = 1 ]; then ok hide-on-unfocus
  else fail hide-on-unfocus "shown: start=$_a0 inactiveNeverActive=$_a1 afterLoss=$_a2 reopenedInactive=$_a3"; fi
  # replace-keeps-dialog (user 2026-12-13): a screen-size change while open
  # re-places the dialog (ReplaceOnScreenChange) and leaves it shown; the
  # WM's focus shuffle right after (focus back to a tile) does not hide it;
  # a focus loss well after the change still does.
  [ "$(qipc call cmdlinetest shown)" = 1 ] || qipc call cmdline toggle >/dev/null; sleep 0.4
  qipc call cmdlinetest activate true >/dev/null
  qipc call cmdlinetest screenw 1200 >/dev/null; sleep 0.3
  _r0="$(qipc call cmdlinetest shown)"            # re-placed: still shown
  qipc call cmdlinetest activate true >/dev/null
  qipc call cmdlinetest activate false >/dev/null; sleep 0.8
  _r1="$(qipc call cmdlinetest shown)"            # loss right after: kept
  sleep 1.0
  qipc call cmdlinetest activate true >/dev/null
  qipc call cmdlinetest activate false >/dev/null; sleep 0.8
  _r2="$(qipc call cmdlinetest shown)"            # loss later: hidden
  if [ "$_r0" = 1 ] && [ "$_r1" = 1 ] && [ "$_r2" = 0 ]; then ok replace-keeps-dialog
  else fail replace-keeps-dialog "shown: afterReplace=$_r0 lossInGrace=$_r1 lossLater=$_r2"; fi

  # leave the dialog open + focused for the cases below, whatever happened
  [ "$(qipc call cmdlinetest shown)" = 1 ] || qipc call cmdline toggle >/dev/null; sleep 0.4
  _w="$(winid)"; [ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.4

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

  # spoof-end-stamp-ignored: a program printing an end stamp with another
  # id must not end the block - the text after it stays visible (the start
  # and end stamps pair by id)
  typ 'print "x\n8ms 1l9aaaaaaaaaa\nhidden"'; key Return
  _o=; wait_out hidden 4 && _o="$(qipc call cmdlinetest out)"
  EXP_SP=hidden; [ "$SELFTEST" = 1 ] && EXP_SP=nothidden
  _sp=; case "$_o" in *"$EXP_SP"*) _sp=1 ;; esac
  if [ -n "$_sp" ]; then ok spoof-end-stamp-ignored
  else fail spoof-end-stamp-ignored "out=[$_o]"; fi

  # input-to-running-keeps-output: reply to a program reading stdin; its
  # prompt text and the answer's output stay visible (submit != stale)
  typ 'let n = (input "name-hhh? "); print $"got-($n)"'; key Return
  wait_out name-hhh 4 || true
  _before="$(qipc call cmdlinetest out)"
  typ 'iii'; key Return
  _o=; wait_out got-iii 4 && _o="$(qipc call cmdlinetest out)"
  _pk=; case "$_before" in *name-hhh*) _pk=1 ;; esac
  EXP_IN=name-hhh; [ "$SELFTEST" = 1 ] && EXP_IN=gone-zzz
  if [ -n "$_pk" ] && case "$_o" in *"$EXP_IN"*got-iii*|*got-iii*"$EXP_IN"*) true ;; *) false ;; esac; then ok input-to-running-keeps-output
  else fail input-to-running-keeps-output "before=[$_before] after=[$_o]"; fi

  # ---- sp052 task 3: reply mode (a command runs; the line answers it) ----
  RF="$DSTATE/quickshell/cmdline-replies"; HF="$DSTATE/quickshell/cmdline-history"
  ti() { qipc call cmdlinetest "$@"; }
  wait_ti() { # <read-out> <want> [seconds]
    _t=0; while [ $_t -lt $(( ${3:-5} * 10 )) ]; do [ "$(ti "$1")" = "$2" ] && return 0; sleep 0.1; _t=$((_t+1)); done; return 1; }
  clr() { for _k in $(seq 1 "${1:-12}"); do dx key BackSpace; done; sleep 0.3; }
  cat > "$DBIN/asker" <<'SH'
#!/bin/sh
# asker <anything>: asks once, reports what it read
printf 'ask-me: '; IFS= read -r x; printf 'heard[%s]\n' "$x"
SH
  cp "$DBIN/asker" "$DBIN/asker2"; chmod +x "$DBIN/asker" "$DBIN/asker2"
  # the pane's nu was started without the stub dir on its PATH
  ask() { typ "^$DBIN/$1"; key Return; wait_ti mode reply 6; }
  wait_ti mode command 5

  # reply-placeholder: the mode follows the command, both ways
  _m0="$(ti mode)|$(ti placeholder)"
  ask 'asker one'
  _m1="$(ti mode)|$(ti placeholder)"
  EXP_PM="reply|reply"; [ "$SELFTEST" = 1 ] && EXP_PM=wrong
  if [ "$_m0" = "command|history" ] && [ "$_m1" = "$EXP_PM" ]; then ok reply-placeholder
  else fail reply-placeholder "idle=[$_m0] running=[$_m1]"; fi

  # reply-no-history-rows: text matching old commands offers nothing here
  typ 'print'; _rw="$(ti rows)"; clr 6
  if [ "$_rw" = 0 ]; then ok reply-no-history-rows; else fail reply-no-history-rows "rows=$_rw"; fi

  # reply-stored / reply-not-in-history: given to the command, kept apart
  typ 'blue-kkk'; key Return
  _g=; wait_out 'heard[blue-kkk]' 5 && _g=1; sleep 0.5
  if [ -n "$_g" ] && [ "$(tail -n 1 "$RF" 2>/dev/null)" = "$(printf 'asker one\tblue-kkk')" ] && [ "$(stat -c %a "$RF")" = 600 ]; then ok reply-stored
  else fail reply-stored "heard=$_g file=[$(cat "$RF" 2>/dev/null)] mode=$(stat -c %a "$RF" 2>/dev/null)"; fi
  if ! grep -q 'blue-kkk' "$HF" && grep -q 'asker one' "$HF"; then ok reply-not-in-history; else fail reply-not-in-history; fi

  # command-history-after-reply: back to commands, the reply is not one
  wait_ti mode command 5
  key Up; _u="$(ti inp)"; key Down
  if [ "$_u" = "^$DBIN/asker one" ] && [ "$(ti placeholder)" = history ]; then ok command-history-after-reply
  else fail command-history-after-reply "up=[$_u] ph=[$(ti placeholder)]"; fi

  # reply-offered-same-command: on an empty input too
  ask 'asker one -v'
  _rw="$(ti rows)"; _r0="$(ti row 0)"
  if [ "$_rw" = 1 ] && case "$_r0" in *blue-kkk*) true ;; *) false ;; esac; then ok reply-offered-same-command
  else fail reply-offered-same-command "rows=$_rw row0=[$_r0]"; fi

  # reply-tab-picks-not-sends: Tab fills the input; the command still waits
  key Tab; sleep 0.6
  if [ "$(ti inp)" = blue-kkk ] && [ "$(ti mode)" = reply ]; then ok reply-tab-picks-not-sends
  else fail reply-tab-picks-not-sends "inp=[$(ti inp)] mode=$(ti mode)"; fi
  clr 10

  # reply-enter-sends-typed: "blue" matches the past reply, Enter sends "blue"
  typ 'blue'; key Return
  if wait_out 'heard[blue]' 5; then ok reply-enter-sends-typed; else fail reply-enter-sends-typed "out=[$(ti out)]"; fi
  wait_ti mode command 5

  # reply-empty-enter: an empty line accepts a default, never a listed row
  ask 'asker one'; key Return
  if wait_out 'heard[]' 5; then ok reply-empty-enter; else fail reply-empty-enter "out=[$(ti out)]"; fi
  wait_ti mode command 5

  # reply-not-offered-other-command
  ask 'asker2 one'; _rw="$(ti rows)"
  EXP_OC=0; [ "$SELFTEST" = 1 ] && EXP_OC=1
  if [ "$_rw" = "$EXP_OC" ]; then ok reply-not-offered-other-command; else fail reply-not-offered-other-command "rows=$_rw"; fi
  typ 'green'; key Return; wait_ti mode command 5

  # reply-ctrl-r-ignored: the next command line starts from the history
  ask 'asker2 one'; key ctrl+r; _hm="$(ti histmode)"; key Return; wait_ti mode command 5
  if [ "$_hm" = 1 ]; then ok reply-ctrl-r-ignored; else fail reply-ctrl-r-ignored "histmode=$_hm"; fi

  # reply-secret-not-stored: a hidden prompt's answer reaches no file
  typ "bash -c 'read -rsp \"hid-me: \" x; echo len=\${#x}'"; key Return
  wait_ti mode secret 6; _ms="$(ti mode)"
  typ 'dummyZq9'; key Return
  _g=; wait_out 'len=8' 5 && _g=1; sleep 0.5
  if [ "$_ms" = secret ] && [ -n "$_g" ] && ! grep -rq 'dummyZq9' "$DSTATE" "$DRUN" "$STUB_DIR" "$DT/qs.out"; then ok reply-secret-not-stored
  else fail reply-secret-not-stored "mode=$_ms got=$_g files=[$(grep -rl dummyZq9 "$DSTATE" "$DRUN" "$STUB_DIR" "$DT/qs.out" 2>/dev/null)]"; fi
  wait_ti mode command 5

  # reply-idle-keeps-text: the command ended between the poll and Enter (the
  # state stub says reply, the verb itself sees an idle pane)
  ti forcestate reply >/dev/null; sleep 0.1
  _lc="$(wc -l < "$RF")"
  typ 'touch /nonexistent/qq'; ti forcestate reply >/dev/null; dx key Return; sleep 0.8
  if [ "$(ti inp)" = 'touch /nonexistent/qq' ] && [ "$(ti status)" = "command finished, reply not sent" ] \
     && [ "$(wc -l < "$RF")" = "$_lc" ] && ! grep -q nonexistent "$HF"; then ok reply-idle-keeps-text
  else fail reply-idle-keeps-text "inp=[$(ti inp)] status=[$(ti status)]"; fi
  clr 24

  # reply-foreign-block: typed in an attached terminal, so the dialog does not
  # know the command: nothing offered, nothing stored
  wait_ti mode command 5
  printf '^%s/asker one\n' "$DBIN" | sh "$CMD" send; wait_ti mode reply 6; sleep 0.3
  _rw="$(ti rows)"; _lc="$(cksum < "$RF")"
  typ 'alien'; key Return; _g=; wait_out 'heard[alien]' 5 && _g=1; sleep 0.5
  if [ "$_rw" = 0 ] && [ -n "$_g" ] && [ "$(cksum < "$RF")" = "$_lc" ]; then ok reply-foreign-block
  else fail reply-foreign-block "rows=$_rw heard=$_g"; fi
  wait_ti mode command 5; sleep 0.6

  # state-no-poll-idle: an idle dialog with unchanged output asks no state
  _n0=$(grep -c 'list-panes' "$STUB_DIR/tmux.log"); sleep 1.2; _n1=$(grep -c 'list-panes' "$STUB_DIR/tmux.log")
  if [ "$_n0" -gt 0 ] && [ "$_n0" = "$_n1" ]; then ok state-no-poll-idle; else fail state-no-poll-idle "$_n0 -> $_n1"; fi

  # ---- sp052 task 4: a terminal password prompt masks the input ----
  SEC='dummyZq7'
  hid() { typ "bash -c 'read -rsp \"hid-me: \" x; echo len=\${#x}; $1'"; key Return; wait_ti mode secret 6; }
  shut() { wait_ti mode command 6; }

  # secret-masks: masked, says what it is for, offers nothing
  hid ''; sleep 0.2
  _m="$(ti masked)|$(ti placeholder)|$(ti rows)"
  EXP_SM="1|password (bash -c 'read -rsp \"hid-me: \" x; echo len=\${#x}; ')|0"; [ "$SELFTEST" = 1 ] && EXP_SM=wrong
  if [ "$_m" = "$EXP_SM" ]; then ok secret-masks; else fail secret-masks "got=[$_m]"; fi
  # secret-delivered + secret-unmask-empty
  typ "$SEC"; key Return
  _g=; wait_out 'len=8' 5 && _g=1; shut
  if [ -n "$_g" ] && [ "$(ti masked)|$(ti inp)" = "0|" ]; then ok secret-delivered; else fail secret-delivered "got=$_g state=[$(ti masked)|$(ti inp)]"; fi

  # secret-unmask-empty: the prompt ends while typing: cleared, never shown
  typ "bash -c 'read -rs -t 3 -p \"hid-me: \" x; sleep 4'"; key Return; wait_ti mode secret 6
  typ 'half7'; _h="$(ti inp)"; wait_ti mode reply 6
  if [ "$_h" = half7 ] && [ "$(ti masked)|$(ti inp)" = "0|" ]; then ok secret-unmask-empty
  else fail secret-unmask-empty "typed=[$_h] after=[$(ti masked)|$(ti inp)]"; fi
  key ctrl+c; shut

  # secret-clears-typed: text typed before the prompt asks is not kept
  typ "bash -c 'sleep 2; read -rsp \"hid-me: \" x; echo len=\${#x}'"; key Return; wait_ti mode reply 6
  typ 'early'; _h="$(ti inp)"; wait_ti mode secret 6; sleep 0.2
  if [ "$_h" = early ] && [ "$(ti masked)|$(ti inp)" = "1|" ]; then ok secret-clears-typed
  else fail secret-clears-typed "typed=[$_h] after=[$(ti masked)|$(ti inp)]"; fi
  key Return; shut

  # secret-ctrl-c: interrupts the command (no askpass to cancel)
  hid ''; typ 'abc'; key ctrl+c; shut
  if [ "$(ti mode)|$(ti masked)|$(ti inp)|$(ti shown)" = "command|0||1" ]; then ok secret-ctrl-c
  else fail secret-ctrl-c "[$(ti mode)|$(ti masked)|$(ti inp)|$(ti shown)]"; fi

  # secret-user-then-password: the name is a reply, the password is not
  typ "bash -c 'read -rp \"login: \" u; read -rsp \"hid-me: \" p; echo \$u len=\${#p}'"; key Return; wait_ti mode reply 6
  typ 'joe-nnn'; key Return; wait_ti mode secret 6; sleep 0.2
  typ "$SEC"; key Return; _g=; wait_out 'joe-nnn len=8' 5 && _g=1; shut; sleep 0.3
  if [ -n "$_g" ] && grep -q 'joe-nnn' "$RF" && ! grep -q "$SEC" "$RF"; then ok secret-user-then-password
  else fail secret-user-then-password "got=$_g"; fi

  # secret-ctrl-t: continue in a terminal, as for any running command
  hid 'sleep 1'; : > "$STUB_DIR/launch.log"; key ctrl+t; sleep 1
  if [ -s "$STUB_DIR/launch.log" ] && [ "$(ti shown)" = 0 ]; then ok secret-ctrl-t
  else fail secret-ctrl-t "launch=[$(cat "$STUB_DIR/launch.log")] shown=$(ti shown)"; fi
  sleep 1
  # (the hide above moved it to a job window already)
  redlg() { [ "$(ti shown)" = 1 ] || qipc call cmdline toggle >/dev/null; _w="$(winid)"; [ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.8; }
  jobs_() { tm list-windows -t cmdline -F '#{window_name}' 2>/dev/null | grep -c '^job-'; }
  redlg; shut

  # secret-hide-backgrounds: Esc hides; the command waits on in a job window
  hid ''; _j0=$(jobs_); typ 'abc'; key Escape; sleep 1.2; _sh="$(ti shown)"; _j1=$(jobs_)
  redlg; _a="$(ti mode)|$(ti masked)|$(ti inp)"
  EXP_HB=$((_j0 + 1)); [ "$SELFTEST" = 1 ] && EXP_HB=99
  if [ "$_sh" = 0 ] && [ "$_j1" = "$EXP_HB" ] && [ "$_a" = "command|0|" ]; then ok secret-hide-backgrounds
  else fail secret-hide-backgrounds "shown=$_sh jobs=$_j0->$_j1 reopened=[$_a]"; fi

  # secret-no-undo: Ctrl+Z after the prompt must not bring back a password the
  # user typed and deleted (the input's undo history)
  redlg
  typ "bash -c 'read -rs -t 3 -p \"hid-me: \" x'"; key Return; wait_ti mode secret 6
  typ 'half7'; for _k in 1 2 3 4 5; do dx key BackSpace; done; sleep 0.2; _h="$(ti inp)"
  shut; key ctrl+z; _z1="$(ti inp)"; key ctrl+z; _z2="$(ti inp)"
  if [ "$_h|$(ti masked)|$_z1$_z2" = "|0|" ]; then ok secret-no-undo
  else fail secret-no-undo "deleted=[$_h] masked=$(ti masked) undo=[$_z1][$_z2]"; fi
  clr 8

  # secret-enter-then-ctrl-c / -hide: the key waits until the text on its way
  # is delivered; else the prompt is gone and the password lands in the shell
  pane0() { sh "$CMD" capture 2>/dev/null; }
  touch "$STUB_DIR/load.lag"
  hid 'sleep 5'; typ "$SEC"; dx key Return; dx key ctrl+c; sleep 2.5
  if ! pane0 | grep -q "$SEC" && wait_ti mode command 3; then ok secret-enter-then-ctrl-c
  else fail secret-enter-then-ctrl-c "mode=$(ti mode) in-pane=$(pane0 | grep -c "$SEC")"; fi
  hid 'sleep 5'; _j0=$(jobs_); typ "$SEC"; dx key Return; qipc call cmdline toggle >/dev/null; sleep 2.5
  _j1=$(jobs_); _jt="$(for _jw in $(tm list-windows -t cmdline -F '#{window_name}' | grep '^job-'); do tm capture-pane -p -J -t "cmdline:$_jw"; done)"
  if ! pane0 | grep -q "$SEC" && [ "$_j1" = $((_j0 + 1)) ] && case "$_jt" in *len=8*) true ;; *) false ;; esac; then ok secret-enter-then-hide
  else fail secret-enter-then-hide "jobs=$_j0->$_j1 in-pane=$(pane0 | grep -c "$SEC")"; fi
  redlg; shut; hid 'sleep 5'; : > "$STUB_DIR/launch.log"; typ "$SEC"; dx key Return; dx key ctrl+t; sleep 3
  if ! pane0 | grep -q "$SEC" && [ -s "$STUB_DIR/launch.log" ]; then ok secret-enter-then-ctrl-t
  else fail secret-enter-then-ctrl-t "in-pane=$(pane0 | grep -c "$SEC")"; fi
  rm -f "$STUB_DIR/load.lag"; redlg; shut

  # secret-nowhere-on-disk: all of the above left the password in no file, no
  # argv log, no read-out
  if ! grep -rqE "$SEC|half7" "$DSTATE" "$DRUN" "$STUB_DIR" "$DT/qs.out" && ! ti out | grep -q "$SEC"; then ok secret-nowhere-on-disk
  else fail secret-nowhere-on-disk "$(grep -rlE "$SEC|half7" "$DSTATE" "$DRUN" "$STUB_DIR" "$DT/qs.out")"; fi
  for _jw in $(tm list-windows -t cmdline -F '#{window_name}' | grep '^job-'); do tm kill-window -t "cmdline:$_jw"; done

  # hide-while-running-backgrounds (sp051 task 1): hiding while a command
  # runs moves it to window job-1 (still running); reopen = output hidden,
  # no status, and the next command runs in the fresh shell of cmdline:0.0
  typ 'sleep 30sec'; key Return
  _t=0; while [ $_t -lt 40 ]; do [ "$(qipc call cmdlinetest running)" = 1 ] && break; sleep 0.1; _t=$((_t+1)); done
  _r0="$(qipc call cmdlinetest running)"
  qipc call cmdline toggle >/dev/null; sleep 1.0
  qipc call cmdline toggle >/dev/null
  _w="$(winid)"; [ -n "$_w" ] && dx windowfocus "$_w"; sleep 0.8
  _ov="$(qipc call cmdlinetest outvis)"; _st="$(qipc call cmdlinetest status)"
  _jobs="$(tm list-windows -t cmdline -F '#{window_name}' 2>/dev/null | grep -c '^job-')"
  _j1=; tm list-windows -t cmdline -F '#{window_name}' 2>/dev/null | grep -qx job-1 && _j1=1
  typ 'print after-jjj'; key Return
  _af=; wait_out after-jjj 6 && _af=1
  EXP_BJ=1; [ "$SELFTEST" = 1 ] && EXP_BJ=0
  if [ "$_r0" = 1 ] && [ "$_ov" = 0 ] && [ "$_st" = "" ] && [ -n "$_j1" ] && [ "$_jobs" = "$EXP_BJ" ] && [ -n "$_af" ]; then
    ok hide-while-running-backgrounds
  else fail hide-while-running-backgrounds "running=$_r0 outvis=$_ov status=[$_st] job-1=$_j1 jobs=$_jobs after=$_af"; fi
else
  printf 'skip last-output cases (no nu)\n'
fi
# no-reference-errors: every row of the run was created and destroyed (the
# completion list); a row reading `index` in onDestruction logged one each time
if ! grep -q 'ReferenceError' "$DT/qs.out"; then ok no-reference-errors
else fail no-reference-errors "$(grep -m3 'ReferenceError' "$DT/qs.out" | tr '\n' ' ')"; fi
fi # boot
fi # display
fi # tools

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
