#!/bin/sh
# qs-cmdline.sh — tmux backend of the carapace command dialog (sp049 task 6,
# dotfiles-nb9s.6; [[ft021]] cmdline-dialog).
#
# usage: qs-cmdline.sh session     create the `cmdline` tmux session if absent
#        qs-cmdline.sh send        read ONE line on stdin, run it in the pane
#        qs-cmdline.sh state       print what the pane is doing: idle | reply | secret
#        qs-cmdline.sh reply       read ONE line on stdin, give it to the RUNNING
#                                  command; prints the state it acted on (idle =
#                                  nothing sent)
#        qs-cmdline.sh interrupt   send C-c to the pane
#        qs-cmdline.sh capture     print the pane (with SGR) + 500 lines of history
#                                  (the dialog cuts out the last command's block
#                                  by the init.nu marker lines: Common/OutBlock.js)
#        qs-cmdline.sh background  move a RUNNING command (unfinished block in
#                                  cmdline:0.0) to a new window job-N; a fresh shell
#                                  becomes cmdline:0.0. Prints job-N; idle = no-op.
#        qs-cmdline.sh toggle      open/close the dialog in the live quickshell
#        qs-cmdline.sh terminal    background a running block, open a terminal on it
#
# TMUX CARVE-OUT — [[adr0043]]. [[adr0028]] bans `send-keys` for agent workers.
# This script is the ONE place the carve-out applies: `send-keys -l`,
# `send-keys C-c`, `capture-pane`, against the target `cmdline:0.0` on the
# server named by QS_CMDLINE_TMUX, and nothing else. Never a %pane/@window id.
# `background` (sp051) adds lifecycle ops only on `job-N` windows:
# new-window, swap-pane, list-windows, kill-window (its own unused window).
# `state` / `reply` (sp052, [[adr0045]]) add list-panes (pid and tty of
# cmdline:0.0) and load-buffer - / paste-buffer -d / delete-buffer into it.
#
# QS_CMDLINE_TMUX  tmux socket args prepended to every tmux call (e.g.
#                  `-Lqs-test-123`); unset = the user's default server. The
#                  suites set it to a private socket. Word-split on purpose.
#
# sh, not nu: sources the sh library qs-session.sh and is a short shim on the
# hot toggle path ([[adr0002]] rule 4). The pane itself runs nushell, which
# sources cmdline/init.nu ([[adr0001]]).
#
# Test: quickshell/test-cmdline.sh (backend section; private tmux socket).
set -u

PROG="${0##*/}"
SELF_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
SESSION=cmdline
TARGET="$SESSION:0.0"
IPC_TARGET=cmdline               # the IpcHandler target in Cmdline.qml
INIT_NU="${QS_CMDLINE_INIT:-$SELF_DIR/cmdline/init.nu}"
SHELL_CMD="${QS_CMDLINE_SHELL:-nu -e 'source $INIT_NU'}"

die() { printf '%s: %s\n' "$PROG" "$1" >&2; exit 1; }

# shellcheck disable=SC2086  # QS_CMDLINE_TMUX is socket args, split on purpose
tm() { tmux ${QS_CMDLINE_TMUX:-} "$@"; }

need_tmux() { command -v tmux >/dev/null 2>&1 || die "tmux not found in PATH"; }

# ---------------------------------------------------------------- session ---
# Idempotent. Detached, fixed size so wrapping is stable for the dialog's
# capture. A terminal attached (`terminal`, `tmux attach`) gets the window
# at its own size instead (window-size latest), not a 160x48 crop of it;
# detached, the window is back at 160x48 (manual). The hooks are (re)set
# on every call, so a session made before them gets them too.
fit_hooks() {
  tm set-hook -t "$SESSION" client-attached "set-option -w window-size latest" >/dev/null 2>&1
  tm set-hook -t "$SESSION" client-detached "set-option -w window-size manual ; resize-window -x 160 -y 48" >/dev/null 2>&1
}
# The session can outlive its main window: the shell in it exits while a job
# window keeps the session up. Window 0 is then made again (dotfiles-okm8).
has_main() { tm list-windows -t "=$SESSION" -F '#{window_index}' 2>/dev/null | grep -qx 0; }
main_window() {
  has_main && return 0
  if ! tm new-window -d -t "=$SESSION:0" "$SHELL_CMD" 2>/dev/null; then
    has_main && return 0         # lost a race with another caller
    die "cannot create the main window of tmux session '$SESSION'"
  fi
  tm set-option -w -t "=$SESSION:0" window-size manual >/dev/null 2>&1
  tm resize-window -t "=$SESSION:0" -x 160 -y 48 >/dev/null 2>&1
  return 0
}
cmd_session() {
  need_tmux
  if tm has-session -t "=$SESSION" 2>/dev/null; then fit_hooks; main_window; return; fi
  if ! tm new-session -d -s "$SESSION" -x 160 -y 48 "$SHELL_CMD" 2>/dev/null; then
    # Lost a race with a concurrent creator? Then it exists and we are done.
    tm has-session -t "=$SESSION" 2>/dev/null && return 0
    die "cannot create tmux session '$SESSION'"
  fi
  tm set-option -t "$SESSION" history-limit 10000 >/dev/null 2>&1
  tm set-option -t "$SESSION" @qs_shell "$SHELL_CMD" >/dev/null 2>&1  # for background
  tm set-option -w -t "$SESSION" window-size manual >/dev/null 2>&1
  fit_hooks
  return 0
}

# ------------------------------------------------------------------- send ---
# ONE line from stdin. -l = literal (no key-name parsing), `--` = a line that
# starts with `-` is text, not a flag. An empty line sends Enter only.
# Always (re)creates the session first: a killed session is recreated here.
cmd_send() {
  IFS= read -r _line || _line=""
  cmd_session || exit 1
  if [ -n "$_line" ]; then
    tm send-keys -t "$TARGET" -l -- "$_line" || die "send-keys failed"
  fi
  tm send-keys -t "$TARGET" Enter || die "send-keys failed"
}

cmd_interrupt() {
  need_tmux
  tm send-keys -t "$TARGET" C-c 2>/dev/null || die "no '$SESSION' session"
}

cmd_capture() {
  need_tmux
  tm capture-pane -p -e -J -S -500 -t "$TARGET" 2>/dev/null || die "no '$SESSION' session"
}

# ------------------------------------------------------------- background ---
# sp051. Lifecycle ops only on job windows (new-window, swap-pane, list-windows):
# never send-keys / capture to a job-* window ([[adr0043]]). The running pane is
# swapped OUT of cmdline:0.0, so the dialog target never changes and the job is
# never signalled. Only after the swap does the job window exist with the
# command in it; the dialog keeps talking to cmdline:0.0 (the fresh shell).
# Unfinished block = the last start stamp ("<HH:MM:SS> <id>" ending a line,
# nushell/scripts/cmd-anchor.nu) has no line ending in an end stamp with the
# same id after it (same rule as Common/OutBlock.js).
block_running() {
  tm capture-pane -p -J -S -500 -t "$TARGET" 2>/dev/null | awk '
    BEGIN { id = ""; run = 0 }
    NF >= 2 && $(NF-1) ~ /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/ && length($NF) == 13 && $NF ~ /^[0-9a-z]+$/ { id = $NF; run = 1; next }
    run && NF >= 2 && $NF == id { run = 0 }
    END { exit run ? 0 : 1 }'
}

# ---------------------------------------------------------- state, reply ---
# sp052. What is cmdline:0.0 doing?
#   idle    no command runs (or there is no session)
#   reply   a command runs: typed text is a reply to it
#   secret  a command runs and asks for a password
# Running = an unfinished block, or the tty's foreground process group is not
# the shell's own (an external program; also right when the start stamp has
# scrolled out of the capture).
# Secret = line mode with echo off (read -s, getpass, ssh, gpg), or the last
# line on the screen reads like a password prompt: nu's `input -s` has the same
# tty flags as its plain `input`, so only the text tells them apart.
main_pane() { # -> "<pid> <tty>"
  tm list-panes -t "=$SESSION:0" -F '#{pane_index} #{pane_pid} #{pane_tty}' 2>/dev/null | sed -n 's/^0 //p'
}
foreign_group() { # <shell pid>: another process group is in the foreground
  _s="$(cat "/proc/$1/stat" 2>/dev/null)" || return 1
  # after the last ")" (comm may hold anything): state ppid pgrp session tty tpgid
  # shellcheck disable=SC2086  # split into fields on purpose
  set -- ${_s##*) }
  [ "${6:-0}" -gt 0 ] && [ "$6" != "$3" ]
}
hidden_input() { # <tty>: line mode, echo off
  _f=" $(stty -F "$1" -a 2>/dev/null | tr ';\n' '  ') "
  case "$_f" in *' icanon '*) ;; *) return 1 ;; esac
  case "$_f" in *' -echo '*) return 0 ;; esac
  return 1
}
secret_text() {
  tm capture-pane -p -J -t "$TARGET" 2>/dev/null | grep -v '^[[:space:]]*$' | tail -n 1 \
    | grep -qiE '(^|[^[:alnum:]])(password|passphrase|passcode|pin|token|secret|otp)([^[:alnum:]].*)?[:?>][[:space:]]*$'
}
pane_state() {
  _p="$(main_pane)"
  if [ -z "$_p" ]; then echo idle
  elif ! block_running && ! foreign_group "${_p%% *}"; then echo idle
  elif hidden_input "${_p#* }" || secret_text; then echo secret
  else echo reply; fi
}
cmd_state() { need_tmux; pane_state; }

# The line may be a password: it goes to tmux on stdin (printf is a shell
# builtin), never in an argv, and its buffer is gone after the paste, or after
# a failed one. The state is read here again, right before the paste, so the
# caller knows what the text was used for, whatever it last saw.
cmd_reply() {
  IFS= read -r _line || [ -n "$_line" ] || _line=""
  need_tmux
  _st="$(pane_state)"
  if [ "$_st" != idle ]; then
    _buf="qs-reply-$$"
    # one tmux call: the server pastes right after the load, so this script
    # being killed cannot leave the text behind. The newline is pasted as Enter.
    if ! printf '%s\n' "$_line" | tm load-buffer -b "$_buf" - \; \
         paste-buffer -d -b "$_buf" -t "$TARGET" 2>/dev/null; then
      tm delete-buffer -b "$_buf" >/dev/null 2>&1
      die "reply not delivered"
    fi
  fi
  printf '%s\n' "$_st"
}

cmd_background() {
  need_tmux
  tm has-session -t "=$SESSION" 2>/dev/null || return 0
  block_running || return 0
  # the same shell command the session was created with (cmd_session stores
  # it); a session from before that option falls back to this script's own
  _sh="$(tm show-options -qv -t "$SESSION" @qs_shell 2>/dev/null)"
  [ -n "$_sh" ] || _sh="$SHELL_CMD"
  _max=0
  for _n in $(tm list-windows -t "=$SESSION" -F '#{window_name}' 2>/dev/null \
              | sed -n 's/^job-\([0-9][0-9]*\)\(-done\)\{0,1\}$/\1/p'); do
    [ "$_n" -gt "$_max" ] && _max="$_n"
  done
  _job="job-$((_max + 1))"
  tm new-window -d -t "$SESSION:" -n "$_job" "$_sh" || die "cannot create window $_job"
  # the command may have finished while the window was starting: undo, no-op
  if ! block_running; then
    tm kill-window -t "$SESSION:$_job" >/dev/null 2>&1
    return 0
  fi
  tm swap-pane -d -s "$SESSION:$_job.0" -t "$TARGET" || die "swap-pane failed"
  printf '%s\n' "$_job"
}

# ----------------------------------------------------------------- toggle ---
# Session resolution modelled on qs-clip.sh (dotfiles-03ym, dotfiles-sxg1):
# derive the session from live quickshell instances that answer the `cmdline`
# IPC target; the inherited DISPLAY only picks among them. Probes are bounded
# and `quickshell ipc` clients are skipped.
IPC_T="${QS_CMDLINE_IPC_TIMEOUT:-3}"
case "$IPC_T" in '' | *[!0-9]*) die "QS_CMDLINE_IPC_TIMEOUT must be a number, got '$IPC_T'" ;; esac

session_key_of() { # <pid> -> "VAR=value"
  if _e="$({ tr '\0' '\n' < "/proc/$1/environ"; } 2>/dev/null)"; then
    _v="$(printf '%s\n' "$_e" | sed -n 's/^DISPLAY=//p' | head -1)"
    [ -n "$_v" ] && { printf 'DISPLAY=%s\n' "$_v"; return 0; }
    _v="$(printf '%s\n' "$_e" | sed -n 's/^WAYLAND_DISPLAY=//p' | head -1)"
    [ -n "$_v" ] && { printf 'WAYLAND_DISPLAY=%s\n' "$_v"; return 0; }
    return 1
  fi
  # Non-dumpable instance (phone kwin_wayland): ask quickshell itself.
  _v="$(quickshell list --all 2>/dev/null | awk -v pid="$1" '
    /^Instance /                  { m = 0 }
    $1 == "Process" && $3 == pid  { m = 1 }
    m && /Display connection:/    { sub(/.*Display connection: /, ""); print; exit }
  ')"
  case "$_v" in
    wayland/?*) printf 'WAYLAND_DISPLAY=%s\n' "${_v#wayland/}" ;;
    ?*/?*)      printf 'DISPLAY=%s\n' "${_v#*/}" ;;
    *)          return 1 ;;
  esac
}

candidates() {
  for _pid in $(pgrep -x quickshell 2>/dev/null); do
    [ -r "/proc/$_pid/cmdline" ] || continue
    _cmd="$(tr '\0' ' ' < "/proc/$_pid/cmdline" 2>/dev/null)" || continue
    case " $_cmd " in *' ipc '*) continue ;; esac
    _key="$(session_key_of "$_pid")" || continue
    timeout "$IPC_T" quickshell ipc --pid "$_pid" show 2>/dev/null \
      | grep -qx "target $IPC_TARGET" || continue
    printf '%s %s\n' "$_pid" "$_key"
  done
}

cmd_toggle() {
  command -v quickshell >/dev/null 2>&1 || die "quickshell not found in PATH"
  _want="${QS_CMDLINE_DISPLAY:-}"
  if [ -z "$_want" ]; then
    if [ -n "${DISPLAY:-}" ]; then _want="DISPLAY=$DISPLAY"
    elif [ -n "${WAYLAND_DISPLAY:-}" ]; then _want="WAYLAND_DISPLAY=$WAYLAND_DISPLAY"
    fi
  fi
  _found="$(candidates)"
  [ -n "$_found" ] && _n="$(printf '%s\n' "$_found" | wc -l)" || _n=0
  [ "$_n" -gt 0 ] || die "no quickshell instance exposing '$IPC_TARGET' — is the shell running?"
  _pid=""
  if [ -n "$_want" ]; then
    # Canonical key: strip only a trailing .<digits> of an X display.
    _pid="$(printf '%s\n' "$_found" | awk -v w="$_want" '
      function skey(k) { if (k ~ /^DISPLAY=/) sub(/\.[0-9]+$/, "", k); return k }
      BEGIN { w = skey(w) }
      skey($2) == w { print $1; exit }
    ')"
  fi
  if [ -z "$_pid" ]; then
    if [ "$_n" -eq 1 ]; then
      _pid="${_found%% *}"
    else
      die "'$_want' matches no running instance, and $_n sessions are live \
($(printf '%s\n' "$_found" | awk '{print $2}' | tr '\n' ' ')) \
— set QS_CMDLINE_DISPLAY to choose"
    fi
  fi
  exec quickshell ipc --pid "$_pid" call "$IPC_TARGET" toggle
}

# ---------------------------------------------------------------- terminal ---
# sp051 task 3 (dotfiles-21we.3): continue in a terminal. Backgrounds a running
# block (the `background` verb prints the job window name, e.g. job-1; idle ->
# prints nothing), then opens a terminal attached to that window — or to the
# main window 0 when idle. `tmux attach-session -t cmdline:<index>` selects that
# window (bashrc runs `tmux attach-session -t "$TMUX_TARGET"`). The target is
# the window INDEX: the finish hook (init.nu) renames job-N to job-N-done,
# which would break a name target before the terminal attaches.
# Launch is argv-only: wm-launch-terminal <term> --session <target>.
# QS_CMDLINE_TERM        terminal binary (default: foot in a Wayland session
#                        when on PATH, else st). foot is Wayland-only: from an
#                        X11 session on WSL it finds WSLg's wayland-0 and opens
#                        on the Windows desktop instead of this display.
# QS_CMDLINE_LAUNCH      launcher (default ~/.local/bin/wm-launch-terminal)
# QS_CMDLINE_BACKGROUND_CMD  command printing the job window name (tests stub
#                        it; default: this script's `background` verb)
cmd_terminal() {
  _term="${QS_CMDLINE_TERM:-}"
  if [ -z "$_term" ]; then
    _term=st
    if [ -n "${WAYLAND_DISPLAY:-}" ] && [ "${XDG_SESSION_TYPE:-}" != x11 ] \
       && command -v foot >/dev/null 2>&1; then _term=foot; fi
  fi
  command -v "$_term" >/dev/null 2>&1 || die "no terminal ($_term not found)"
  _launch="${QS_CMDLINE_LAUNCH:-$HOME/.local/bin/wm-launch-terminal}"
  [ -x "$_launch" ] || die "no terminal launcher ($_launch)"
  cmd_session || exit 1
  # shellcheck disable=SC2086  # a command line on purpose (stubs)
  if [ -n "${QS_CMDLINE_BACKGROUND_CMD:-}" ]; then _job="$($QS_CMDLINE_BACKGROUND_CMD 2>/dev/null)"
  else _job="$(sh "$0" background 2>/dev/null)"; fi
  _job="$(printf '%s\n' "$_job" | head -n 1)"
  _idx=
  if [ -n "$_job" ]; then
    _idx="$(tm list-windows -t "=$SESSION" -F '#{window_index} #{window_name}' 2>/dev/null \
            | awk -v j="$_job" '$2 == j || $2 == j "-done" { print $1; exit }')"
  fi
  _target="$SESSION:${_idx:-0}"   # idle, or the job window is already closed
  exec "$_launch" "$_term" --session "$_target"
}

# ------------------------------------------------------------------- main ---
case "${1:-toggle}" in
  session)   cmd_session ;;
  send)      cmd_send ;;
  state)     cmd_state ;;
  reply)     cmd_reply ;;
  interrupt) cmd_interrupt ;;
  capture)   cmd_capture ;;
  background) cmd_background ;;
  toggle)    cmd_toggle ;;
  terminal)  cmd_terminal ;;
  *)         die "usage: $PROG [session|send|state|reply|interrupt|capture|background|toggle|terminal]" ;;
esac
