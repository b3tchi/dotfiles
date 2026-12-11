#!/usr/bin/env bash
# test-cmdline-js.sh — table tests for the pure JS modules of the cmdline
# dialog (sp049): Common/ShellLine.js (Task 3) and Common/Sgr.js (Task 4).
# Same discipline as test-combo.sh: isolated XDG dirs, a throwaway quickshell
# harness config that imports the repo's Common/ (symlinked by absolute
# path), prints `CASE <name> <payload>` lines and exits; this script asserts
# each line. Own Xvfb display when Xvfb exists; the modules are pure (no
# window), so without Xvfb it falls back to QT_QPA_PLATFORM=offscreen.
#
# Layout: harness QML has one clearly delimited block of emit() calls per
# module; this file has one assertion function per module. Add a module by
# adding a block in each place (BEGIN/END markers below).
#
# usage: quickshell/test-cmdline-js.sh
# env:   XVFB= QUICKSHELL= TEST_DISPLAY=:96
#        SELFTEST=1   flip one expectation wrong -> suite MUST fail.
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
COMMON_DIR="$SCRIPT_DIR/config/Common"

XVFB="${XVFB:-Xvfb}"
QUICKSHELL="${QUICKSHELL:-quickshell}"
DPY="${TEST_DISPLAY:-:96}"
SELFTEST="${SELFTEST:-0}"

TMP="/tmp/qs-cmdline-js-test.$$"
CFG="$TMP/cfg"; RUN="$TMP/run"; CCH="$TMP/cache"
CASES="$TMP/cases.txt"
XVFB_PID=""

PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n         expected: %s\n         actual:   %s\n' "$1" "$2" "$3"; }
scenario() { printf '\n[%s]\n' "$1"; }
case_of() { sed -n "s/^CASE $1 //p" "$CASES" | head -1; }
assert_case() { # <name> <expected>
  local got; got="$(case_of "$1")"
  if [ "$2" = "$got" ]; then pass "$1"; else fail "$1" "$2" "$got"; fi
}

cleanup() {
  [ -n "$XVFB_PID" ] && kill "$XVFB_PID" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

command -v "$QUICKSHELL" >/dev/null 2>&1 \
  || { echo "FATAL: $QUICKSHELL not found (QUICKSHELL= to override)" >&2; exit 1; }
[ -d "$COMMON_DIR" ] || { echo "FATAL: $COMMON_DIR not a directory" >&2; exit 1; }

mkdir -p "$TMP" "$CFG" "$RUN" "$CCH"
chmod 700 "$RUN"
# copy, not symlink: quickshell reports a symlinked Common/ as "ambiguous" (qs:@/qs/Common/ twice)
cp -r "$COMMON_DIR" "$CFG/Common"

cat > "$CFG/shell.qml" <<'QMLEOF'
import Quickshell
import QtQuick
import "./Common"
// .js modules are imported by path, never via qmldir (a qmldir JS entry makes
// quickshell fail the whole Common/ dir as "ambiguous"); same as CameraOverlay.qml
import "./Common/ShellLine.js" as ShellLine

ShellRoot {
  function emit(name, payload) { console.log("CASE " + name + " " + payload) }
  function j(v) { return JSON.stringify(v) }

  Component.onCompleted: {
    // ==== BEGIN ShellLine cases (sp049 Task 3) ============================
    // context(line, cursor)
    emit("sl-nmcli-sub",         j(ShellLine.context("nmcli c", 7)))
    emit("sl-trailing-space",    j(ShellLine.context("nmcli con ", 10)))
    emit("sl-pipe-last-segment", j(ShellLine.context("ls | grep fo", 12)))
    emit("sl-semicolon-segment", j(ShellLine.context("ls; gr", 6)))
    emit("sl-quoted-pipe",       j(ShellLine.context("echo 'a|b' x", 12)))
    emit("sl-dquote-group",      j(ShellLine.context('echo "a b" c', 12)))
    emit("sl-unterminated-quote", j(ShellLine.context("echo 'a b", 9)))
    emit("sl-backslash-space",   j(ShellLine.context("ls My\\ Wifi", 11)))
    emit("sl-empty-line",        j(ShellLine.context("", 0)))
    emit("sl-first-token",       j(ShellLine.context("nmc", 3)))
    emit("sl-mid-token",         j(ShellLine.context("nmcli con", 8)))
    emit("sl-sudo",              j(ShellLine.context("sudo nmcli c", 12)))
    emit("sl-unicode",           j(ShellLine.context("echo žluť🎉", 11)))
    emit("sl-after-pipe-space",  j(ShellLine.context("ls | ", 5)))
    // apply(line, cursor, ctx, value, nospace)
    emit("sl-apply-quotes-space", j(ShellLine.apply("nmcli c", 7, ShellLine.context("nmcli c", 7), "My Wifi", "")))
    emit("sl-apply-nospace",      j(ShellLine.apply("ls co", 5, ShellLine.context("ls co", 5), "con/", "/")))
    emit("sl-apply-plain",        j(ShellLine.apply("nmcli c", 7, ShellLine.context("nmcli c", 7), "connection", "")))
    emit("sl-apply-nospace-miss", j(ShellLine.apply("ls co", 5, ShellLine.context("ls co", 5), "conf", "/")))
    emit("sl-apply-apostrophe",   j(ShellLine.apply("echo i", 6, ShellLine.context("echo i", 6), "it's", "")))
    emit("sl-apply-keeps-tail",   j(ShellLine.apply("ls co | wc", 5, ShellLine.context("ls co | wc", 5), "con/", "/")))
    emit("sl-apply-empty-cur",    j(ShellLine.apply("nmcli ", 6, ShellLine.context("nmcli ", 6), "con", "")))
    // ==== END ShellLine cases =============================================

    emit("DONE", "1")
    Qt.callLater(function() { Quickshell.exit(0) })
  }
}
QMLEOF

dpy_up() { # both X socket namespaces (file + abstract), see test-combo.sh
  [ -e "/tmp/.X11-unix/X${1#:}" ] && return 0
  grep -q "@/tmp/\.X11-unix/X${1#:}\$" /proc/net/unix 2>/dev/null
}

QENV=(env -u SWAYSOCK -u WAYLAND_DISPLAY XDG_CONFIG_HOME="$CFG" XDG_RUNTIME_DIR="$RUN" XDG_CACHE_HOME="$CCH")
if command -v "$XVFB" >/dev/null 2>&1; then
  "$XVFB" "$DPY" -screen 0 640x480x24 >"$TMP/xvfb.log" 2>&1 &
  XVFB_PID=$!
  for i in $(seq 1 20); do dpy_up "$DPY" && break; sleep 0.5; done
  dpy_up "$DPY" || { echo "FATAL: Xvfb $DPY did not start" >&2; exit 1; }
  QENV+=(DISPLAY="$DPY")
else
  echo "note: no Xvfb; pure-JS cases run on QT_QPA_PLATFORM=offscreen" >&2
  QENV+=(QT_QPA_PLATFORM=offscreen)
fi

timeout 30 "${QENV[@]}" "$QUICKSHELL" -p "$CFG" >"$TMP/qs.out" 2>&1
grep -a 'CASE ' "$TMP/qs.out" | sed 's/^.*CASE /CASE /' > "$CASES"
if ! grep -q '^CASE DONE 1$' "$CASES"; then
  echo "FATAL: harness did not run to completion (no DONE marker)" >&2
  tail -30 "$TMP/qs.out" >&2
  exit 1
fi

# ============================================================================
# ==== BEGIN ShellLine assertions (sp049 Task 3) ============================
shellline_assertions() {
  scenario "ShellLine.context — tokenizer"
  local EXP_SUB='{"cmd":"nmcli","args":[],"cur":"c","curStart":6}'
  [ "$SELFTEST" = "1" ] && EXP_SUB='{"cmd":"nmcli","args":[],"cur":"c","curStart":99}'  # must FAIL
  assert_case "sl-nmcli-sub"          "$EXP_SUB"
  assert_case "sl-trailing-space"     '{"cmd":"nmcli","args":["con"],"cur":"","curStart":10}'
  assert_case "sl-pipe-last-segment"  '{"cmd":"grep","args":[],"cur":"fo","curStart":10}'
  assert_case "sl-semicolon-segment"  '{"cmd":"","args":[],"cur":"gr","curStart":4}'
  assert_case "sl-quoted-pipe"        '{"cmd":"echo","args":["a|b"],"cur":"x","curStart":11}'
  assert_case "sl-dquote-group"       '{"cmd":"echo","args":["a b"],"cur":"c","curStart":11}'
  assert_case "sl-unterminated-quote" '{"cmd":"echo","args":[],"cur":"a b","curStart":5}'
  assert_case "sl-backslash-space"    '{"cmd":"ls","args":[],"cur":"My Wifi","curStart":3}'
  assert_case "sl-empty-line"         '{"cmd":"","args":[],"cur":"","curStart":0}'
  assert_case "sl-first-token"        '{"cmd":"","args":[],"cur":"nmc","curStart":0}'
  assert_case "sl-mid-token"          '{"cmd":"nmcli","args":[],"cur":"co","curStart":6}'
  assert_case "sl-sudo"               '{"cmd":"sudo","args":["nmcli"],"cur":"c","curStart":11}'
  assert_case "sl-unicode"            '{"cmd":"echo","args":[],"cur":"žluť🎉","curStart":5}'
  assert_case "sl-after-pipe-space"   '{"cmd":"","args":[],"cur":"","curStart":5}'

  scenario "ShellLine.apply — quoting, trailing space, nospace"
  assert_case "sl-apply-quotes-space" "{\"line\":\"nmcli 'My Wifi' \",\"cursor\":16}"
  assert_case "sl-apply-nospace"      '{"line":"ls con/","cursor":7}'
  assert_case "sl-apply-plain"        '{"line":"nmcli connection ","cursor":17}'
  assert_case "sl-apply-nospace-miss" '{"line":"ls conf ","cursor":8}'
  assert_case "sl-apply-apostrophe"   "{\"line\":\"echo 'it'\\\\''s' \",\"cursor\":15}"
  assert_case "sl-apply-keeps-tail"   '{"line":"ls con/ | wc","cursor":7}'
  assert_case "sl-apply-empty-cur"    '{"line":"nmcli con ","cursor":10}'
}
# ==== END ShellLine assertions =============================================

shellline_assertions

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
