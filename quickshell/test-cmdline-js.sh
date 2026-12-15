#!/usr/bin/env bash
# test-cmdline-js.sh — headless table tests for the pure JS modules of the
# carapace command dialog (sp049): Common/Sgr.js (Task 4) and
# Common/ShellLine.js (Task 3). Same discipline as test-combo.sh: own Xvfb
# display, isolated XDG_* dirs, a throwaway quickshell harness config that
# imports the repo's Common/ and prints `CASE <name> <payload>` lines, and a
# SELFTEST=1 mode that flips one expectation so the suite MUST fail.
#
# Layout: each module owns one QML emit function (emit_sgr, ...) and one bash
# assertion function (check_sgr, ...) inside clearly delimited sections, so
# the two tasks merge without touching each other's lines.
#
# usage: quickshell/test-cmdline-js.sh
# env:   XVFB= QUICKSHELL=  TEST_DISPLAY=  SELFTEST=1
#   TEST_DISPLAY unset (default): Xvfb picks a free display itself
#   (-displayfd), so concurrent runs never share or kill each other's server.
#   TEST_DISPLAY=:N: use :N, starting Xvfb there only if nothing listens yet.
#   No Xvfb binary (or XVFB=/nonexistent): Qt offscreen platform instead.
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
COMMON_DIR="$SCRIPT_DIR/config/Common"

XVFB="${XVFB:-Xvfb}"
QUICKSHELL="${QUICKSHELL:-quickshell}"
DPY="${TEST_DISPLAY:-}"
SELFTEST="${SELFTEST:-0}"

TMP="/tmp/qs-cmdline-js-test.$$"
CFG="$TMP/cfg"; RUN="$TMP/run"; CCH="$TMP/cache"; CASES="$TMP/cases.txt"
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
  [ -n "${XVFB_PID:-}" ] && kill "$XVFB_PID" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

command -v "$QUICKSHELL" >/dev/null 2>&1 \
  || { echo "FATAL: $QUICKSHELL not found (QUICKSHELL= to override)" >&2; exit 1; }
# Pure-JS tests open no window: with no Xvfb on the box fall back to Qt's
# offscreen platform instead of failing.
if command -v "$XVFB" >/dev/null 2>&1; then USE_XVFB=1; else USE_XVFB=0; fi
[ -d "$COMMON_DIR" ] || { echo "FATAL: $COMMON_DIR not a directory" >&2; exit 1; }

mkdir -p "$TMP" "$CFG" "$RUN" "$CCH"
chmod 700 "$RUN"
ln -s "$COMMON_DIR" "$CFG/Common"

# ================== harness QML ============================================
cat > "$CFG/shell.qml" <<'QMLEOF'
import Quickshell
import QtQuick
import "./Common"
import "./Common/Sgr.js" as Sgr
import "./Common/ShellLine.js" as ShellLine
import "./Common/OutBlock.js" as OutBlock

ShellRoot {
  function emit(name, payload) { console.log("CASE " + name + " " + payload) }
  function j(v) { return JSON.stringify(v) }

  // ---------- BEGIN Sgr.js (sp049 Task 4) ----------
  function emit_sgr() {
    var P = DialogTheme.ansi
    var E = "\u001b"
    emit("sgr-palette-size", P.length)
    // all 16 entries: fallback copy == DialogTheme.ansi, and the fallback is
    // what toHtml uses for every normal (30-37) and bright (90-97) fg code
    var same = Sgr.DEFAULT_PALETTE.length === 16 && P.length === 16
    for (var k = 0; k < 16; k++) {
      if (Sgr.DEFAULT_PALETTE[k] !== P[k]) same = false
      var code = k < 8 ? 30 + k : 90 + k - 8
      if (Sgr.toHtml(E + "[" + code + "mx", undefined) !== Sgr.toHtml(E + "[" + code + "mx", P)) same = false
    }
    emit("sgr-default-palette-matches-theme", j(same))
    // escape-first: markup in the output is escaped INSIDE the red span
    emit("escape-before-color", j(Sgr.toHtml(E + "[31m<b>" + E + "[0m", P)))
    emit("escape-script", j(Sgr.toHtml("<script>alert(1)</script> & co", P)))
    emit("reset-closes-all", j(Sgr.toHtml(E + "[1m" + E + "[31ma" + E + "[0mb", P)))
    emit("nested-bold-color", j(Sgr.toHtml(E + "[1;32mok" + E + "[22m!" + E + "[39m.", P)))
    emit("reset-no-open-span", j(Sgr.toHtml("a" + E + "[0mb" + E + "[mc", P)))
    emit("bright-and-bg", j(Sgr.toHtml(E + "[91;42mx", P)))
    emit("color256", j(Sgr.toHtml(E + "[38;5;196mr" + E + "[48;5;21mb" + E + "[38;5;244mg" + E + "[38;5;9mp", P)))
    emit("truecolor", j(Sgr.toHtml(E + "[38;2;1;2;255mt" + E + "[48;2;16;32;48mu", P)))
    emit("truecolor-colon-colorspace", j(Sgr.toHtml(E + "[38:2::10:20:30mt" + E + "[48:2:0:16:32:48mu", P)))
    emit("truecolor-colon-no-colorspace", j(Sgr.toHtml(E + "[38:2:10:20:30mt", P)))
    emit("color256-colon", j(Sgr.toHtml(E + "[38:5:196mr" + E + "[1;48:5:21mb", P)))
    emit("strip-osc-title-bel", j(Sgr.toHtml(E + "]0;evil <b>\u0007after", P)))
    emit("strip-osc-title-st", j(Sgr.toHtml(E + "]2;t" + E + "\\after", P)))
    emit("strip-cursor-move", j(Sgr.toHtml("a" + E + "[2J" + E + "[10;5Hb" + E + "[?25lc" + E + "(Bd", P)))
    // CSI with private-parameter bytes < = > ? (modifyOtherKeys, kitty
    // keyboard protocol, DA2): removed whole, never leaves residue
    emit("strip-private-csi-gt-m", j(Sgr.toHtml(E + "[>4;2mX", P)))
    emit("strip-private-csi-lt-u", j(Sgr.toHtml(E + "[<uY", P)))
    emit("strip-private-csi-gt-c", j(Sgr.toHtml(E + "[>0cZ", P)))
    emit("strip-private-csi-eq-u", j(Sgr.toHtml(E + "[=1;1uW", P)))
    emit("strip-private-csi-keeps-color", j(Sgr.toHtml(E + "[31ma" + E + "[>4;2mb" + E + "[<1uc", P)))
    // `&` (0x26) is a legal intermediate byte; escape() turns it into &amp;
    emit("strip-amp-intermediate", j(Sgr.toHtml(E + "[1&xY" + E + "&zW", P)))
    emit("truncated-amp-intermediate", j(Sgr.toHtml("a" + E + "[1&", P) + "|" + Sgr.toHtml("b" + E + "&", P)))
    emit("truncated-private-csi", j(Sgr.toHtml("a" + E + "[>", P)))
    emit("truncated-private-csi-params", j(Sgr.toHtml("a" + E + "[<1;2", P)))
    emit("truncated-esc", j(Sgr.toHtml("line" + E, P)))
    emit("truncated-csi", j(Sgr.toHtml("line" + E + "[38;5;", P)))
    emit("truncated-osc", j(Sgr.toHtml("line" + E + "]0;tit", P)))
    emit("newlines", j(Sgr.toHtml("a\nb\r\nc", P)))
    emit("newline-in-span", j(Sgr.toHtml(E + "[31ma\nb" + E + "[0m", P)))
    emit("unknown-sgr-ignored", j(Sgr.toHtml(E + "[4;3mu" + E + "[7mv", P)))
    emit("empty", j(Sgr.toHtml("", P)))
  }
  // ---------- END Sgr.js ----------

  // ---------- BEGIN ShellLine.js (sp049 Task 3) ----------
  function emit_shellline() {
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
  }
  // ---------- END ShellLine.js ----------

  // ---------- BEGIN OutBlock.js (dotfiles-nb9s.11) ----------
  function emit_outblock() {
    var M = "\uf8ff", E = "\u001b"
    function b(id) { return M + "QSB " + id + "\n" }
    function e(code) { return M + "QSE " + code + "\n" }
    emit("ob-no-markers",     j(OutBlock.extract("a\nb")))
    emit("ob-empty-raw",      j(OutBlock.extract("")))
    emit("ob-finished",       j(OutBlock.extract("> echo hi\n" + b(111) + "hi\n" + e(0) + "> ")))
    emit("ob-running",        j(OutBlock.extract("> seq\n" + b(112) + "1\n2\n")))
    emit("ob-last-block-wins", j(OutBlock.extract("> a\n" + b(1) + "one\n" + e(0) + "> b\n" + b(2) + "two\n" + e(0) + "> ")))
    emit("ob-running-after-old", j(OutBlock.extract(b(1) + "old\n" + e(0) + "> x\n" + b(2) + "live\n")))
    emit("ob-exit-nonzero",   j(OutBlock.extract(b(3) + "boom\n" + e(127) + "> ")))
    emit("ob-empty-body",     j(OutBlock.extract(b(4) + e(1) + "> ")))
    emit("ob-marker-partial", j(OutBlock.extract("> x\n" + M + "QSB 7")))
    emit("ob-no-newline-output", j(OutBlock.extract(b(8) + "abc" + M + "QSE 0\n> ")))
    emit("ob-sgr-prefix",     j(OutBlock.extract(E + "[0m" + b(9) + E + "[31mred" + E + "[0m\n" + E + "[0m" + e(0))))
    emit("ob-trim-trailing",  j(OutBlock.extract(b(10) + "x  \n\n\n" + e(0))))
    emit("ob-keeps-leading-blank", j(OutBlock.extract(b(11) + "\nx\n" + e(0))))
    emit("ob-qse-partial",    j(OutBlock.extract(b(12) + "x\n" + M + "QSE")))
    function ei(id, code) { return M + "QSE " + id + " " + code + "\n" }
    emit("ob-id-pairs",       j(OutBlock.extract(b(20) + "hi\n" + ei(20, 3) + "> ")))
    emit("ob-spoof-no-id",    j(OutBlock.extract(ei(0, 0) + "> x\n" + b(21) + "spoof\n" + M + "QSE 0\nhidden\n" + ei(21, 0) + "> ")))
    emit("ob-spoof-wrong-id", j(OutBlock.extract(ei(0, 0) + b(22) + "a\n" + M + "QSE 5 0\nb\n" + ei(22, 0) + "> ")))
    emit("ob-legacy-no-id",   j(OutBlock.extract(b(23) + "old\n" + e(2) + "> ")))
    emit("ob-running-after-spoof", j(OutBlock.extract(ei(0, 0) + b(24) + "a\n" + M + "QSE 0\nstill\n")))
    emit("ob-running-wrong-id-only", j(OutBlock.extract(ei(0, 0) + b(25) + "a\n" + ei(9, 0) + "b\n")))
    emit("ob-id-partial-exit", j(OutBlock.extract(ei(0, 0) + b(26) + "a\n" + M + "QSE 26 ")))
    emit("ob-duration", j(OutBlock.extract(ei("0", 0) + b("k1") + "a\n" + M + "QSE k1 2 1207\n> ")))
    emit("ob-duration-old", j(OutBlock.extract(b("k2") + "a\n" + M + "QSE k2 0\n> ")))
    emit("fmt-duration", JSON.stringify([0, 12, 1207, 75000, 7505000].map(OutBlock.fmtDuration)))
    emit("ob-base36-id", j(OutBlock.extract(ei("1l9rwfzevp2fa", 0) + b("1l9rwfzevp2fc") + "a\n" + ei("1l9rwfzevp2fa", 0) + "b\n" + ei("1l9rwfzevp2fc", 3) + "> ")))
  }
  // ---------- END OutBlock.js ----------

  Component.onCompleted: {
    emit_sgr()
    emit_shellline()
    emit_outblock()
    emit("DONE", "1")
    quitTimer.start()
  }
  Timer { id: quitTimer; interval: 200; onTriggered: Qt.quit() }
}
QMLEOF

# ================== run =====================================================
dpy_up() { # <display>
  [ -e "/tmp/.X11-unix/X${1#:}" ] && return 0
  grep -q "@/tmp/\.X11-unix/X${1#:}\$" /proc/net/unix 2>/dev/null
}
# Only the Xvfb this run started (XVFB_PID) is ever killed, by cleanup().
start_xvfb_free() { # sets DPY from the number Xvfb writes to -displayfd
  local i n=""
  "$XVFB" -displayfd 3 -screen 0 640x480x24 3>"$TMP/xvfb.dpy" >"$TMP/xvfb.log" 2>&1 &
  XVFB_PID=$!
  for i in $(seq 1 40); do
    n="$(tr -dc '0-9' < "$TMP/xvfb.dpy" 2>/dev/null)"
    [ -n "$n" ] && break
    kill -0 "$XVFB_PID" 2>/dev/null || break
    sleep 0.25
  done
  [ -n "$n" ] || { echo "FATAL: Xvfb -displayfd reported no display" >&2; cat "$TMP/xvfb.log" >&2; exit 1; }
  DPY=":$n"
}
start_xvfb_fixed() { # TEST_DISPLAY given: reuse it if up, else start it
  local i
  dpy_up "$DPY" && return 0
  "$XVFB" "$DPY" -screen 0 640x480x24 >"$TMP/xvfb.log" 2>&1 &
  XVFB_PID=$!
  for i in $(seq 1 20); do dpy_up "$DPY" && break; sleep 0.5; done
  dpy_up "$DPY" || { echo "FATAL: Xvfb $DPY did not start" >&2; exit 1; }
}
if [ "$USE_XVFB" = 1 ]; then
  if [ -n "$DPY" ]; then start_xvfb_fixed; else start_xvfb_free; fi
  # Force xcb: the session's QT_QPA_PLATFORM (e.g. wayland) would otherwise
  # be inherited and abort quickshell once WAYLAND_DISPLAY is unset.
  PLAT=(env DISPLAY="$DPY" QT_QPA_PLATFORM=xcb)
else
  PLAT=(env QT_QPA_PLATFORM=offscreen)
fi

timeout 30 env -u SWAYSOCK -u WAYLAND_DISPLAY "${PLAT[@]}" \
  XDG_CONFIG_HOME="$CFG" XDG_RUNTIME_DIR="$RUN" XDG_CACHE_HOME="$CCH" \
  "$QUICKSHELL" -p "$CFG" >"$TMP/qs.out" 2>&1
grep -a 'CASE ' "$TMP/qs.out" | sed 's/^.*CASE /CASE /' > "$CASES"
if ! grep -q '^CASE DONE 1$' "$CASES"; then
  echo "FATAL: harness did not run to completion (no DONE marker)" >&2
  tail -30 "$TMP/qs.out" >&2
  exit 1
fi

# ================== assertions =============================================
# ---------- BEGIN Sgr.js (sp049 Task 4) ----------
check_sgr() {
  scenario "Sgr.toHtml — palette"
  assert_case "sgr-palette-size" "16"
  assert_case "sgr-default-palette-matches-theme" 'true'

  scenario "Sgr.toHtml — escape first (markup injection guard)"
  local EXP_ESC='"<span style=\"color:#dc322f\">&lt;b&gt;</span>"'
  [ "$SELFTEST" = "1" ] && EXP_ESC='"<span style=\"color:#dc322f\"><b></span>"'   # self-test: wrong -> FAIL
  assert_case "escape-before-color" "$EXP_ESC"
  assert_case "escape-script" '"&lt;script&gt;alert(1)&lt;/script&gt; &amp; co"'

  scenario "Sgr.toHtml — SGR mapping"
  assert_case "reset-closes-all"      '"<span style=\"color:#dc322f;font-weight:bold\">a</span>b"'
  assert_case "nested-bold-color"     '"<span style=\"color:#859900;font-weight:bold\">ok</span><span style=\"color:#859900\">!</span>."'
  assert_case "reset-no-open-span"    '"abc"'
  assert_case "bright-and-bg"         '"<span style=\"color:#e8604c;background-color:#859900\">x</span>"'
  assert_case "color256"              '"<span style=\"color:#ff0000\">r</span><span style=\"color:#ff0000;background-color:#0000ff\">b</span><span style=\"color:#808080;background-color:#0000ff\">g</span><span style=\"color:#e8604c;background-color:#0000ff\">p</span>"'
  assert_case "truecolor"             '"<span style=\"color:#0102ff\">t</span><span style=\"color:#0102ff;background-color:#102030\">u</span>"'
  assert_case "truecolor-colon-colorspace"    '"<span style=\"color:#0a141e\">t</span><span style=\"color:#0a141e;background-color:#102030\">u</span>"'
  assert_case "truecolor-colon-no-colorspace" '"<span style=\"color:#0a141e\">t</span>"'
  assert_case "color256-colon"        '"<span style=\"color:#ff0000\">r</span><span style=\"color:#ff0000;background-color:#0000ff;font-weight:bold\">b</span>"'
  assert_case "unknown-sgr-ignored"   '"uv"'

  scenario "Sgr.toHtml — non-SGR sequences removed, never rendered"
  assert_case "strip-osc-title-bel"   '"after"'
  assert_case "strip-osc-title-st"    '"after"'
  assert_case "strip-cursor-move"     '"abcd"'
  assert_case "strip-private-csi-gt-m" '"X"'
  assert_case "strip-private-csi-lt-u" '"Y"'
  assert_case "strip-private-csi-gt-c" '"Z"'
  assert_case "strip-private-csi-eq-u" '"W"'
  assert_case "strip-amp-intermediate" '"YW"'
  assert_case "strip-private-csi-keeps-color" '"<span style=\"color:#dc322f\">abc</span>"'

  scenario "Sgr.toHtml — truncated sequence at capture boundary dropped"
  assert_case "truncated-esc"         '"line"'
  assert_case "truncated-csi"         '"line"'
  assert_case "truncated-osc"         '"line"'
  assert_case "truncated-amp-intermediate" '"a|b"'
  assert_case "truncated-private-csi" '"a"'
  assert_case "truncated-private-csi-params" '"a"'

  scenario "Sgr.toHtml — newlines"
  assert_case "newlines"              '"a<br>b<br>c"'
  assert_case "newline-in-span"       '"<span style=\"color:#dc322f\">a<br>b</span>"'
  assert_case "empty"                 '""'
}
# ---------- END Sgr.js ----------

# ---------- BEGIN ShellLine.js (sp049 Task 3) ----------
check_shellline() {
  scenario "ShellLine.context — tokenizer"
  local EXP_SUB='{"cmd":"nmcli","args":[],"cur":"c","curStart":6}'
  [ "$SELFTEST" = "1" ] && EXP_SUB='{"cmd":"nmcli","args":[],"cur":"c","curStart":99}'  # self-test: wrong -> FAIL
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
# ---------- END ShellLine.js ----------

# ---------- BEGIN OutBlock.js (dotfiles-nb9s.11) ----------
check_outblock() {
  scenario "OutBlock.extract — last command's output only"
  assert_case "ob-no-markers"   '{"mode":"raw","id":"","body":"a\nb","running":false,"exit":null,"ms":null}'
  assert_case "ob-empty-raw"    '{"mode":"raw","id":"","body":"","running":false,"exit":null,"ms":null}'
  local EXP_FIN='{"mode":"block","id":"111","body":"hi","running":false,"exit":0,"ms":null}'
  [ "$SELFTEST" = "1" ] && EXP_FIN='{"mode":"block","id":"111","body":"> echo hi\nhi","running":false,"exit":0,"ms":null}'  # self-test: wrong -> FAIL
  assert_case "ob-finished"     "$EXP_FIN"
  assert_case "ob-running"      '{"mode":"block","id":"112","body":"1\n2","running":true,"exit":null,"ms":null}'
  assert_case "ob-last-block-wins" '{"mode":"block","id":"2","body":"two","running":false,"exit":0,"ms":null}'
  assert_case "ob-running-after-old" '{"mode":"block","id":"2","body":"live","running":true,"exit":null,"ms":null}'
  assert_case "ob-exit-nonzero" '{"mode":"block","id":"3","body":"boom","running":false,"exit":127,"ms":null}'
  assert_case "ob-empty-body"   '{"mode":"block","id":"4","body":"","running":false,"exit":1,"ms":null}'
  assert_case "ob-marker-partial" '{"mode":"block","id":"7","body":"","running":true,"exit":null,"ms":null}'
  assert_case "ob-no-newline-output" '{"mode":"block","id":"8","body":"abc","running":false,"exit":0,"ms":null}'
  assert_case "ob-sgr-prefix"   '{"mode":"block","id":"9","body":"\u001b[31mred","running":false,"exit":0,"ms":null}'
  assert_case "ob-trim-trailing" '{"mode":"block","id":"10","body":"x","running":false,"exit":0,"ms":null}'
  assert_case "ob-keeps-leading-blank" '{"mode":"block","id":"11","body":"\nx","running":false,"exit":0,"ms":null}'
  assert_case "ob-qse-partial"  '{"mode":"block","id":"12","body":"x","running":true,"exit":null,"ms":null}'
  assert_case "ob-id-pairs"     '{"mode":"block","id":"20","body":"hi","running":false,"exit":3,"ms":null}'
  assert_case "ob-spoof-no-id"  '{"mode":"block","id":"21","body":"spoof\nQSE 0\nhidden","running":false,"exit":0,"ms":null}'
  assert_case "ob-spoof-wrong-id" '{"mode":"block","id":"22","body":"a\nQSE 5 0\nb","running":false,"exit":0,"ms":null}'
  assert_case "ob-legacy-no-id" '{"mode":"block","id":"23","body":"old","running":false,"exit":2,"ms":null}'
  assert_case "ob-running-after-spoof" '{"mode":"block","id":"24","body":"a\nQSE 0\nstill","running":true,"exit":null,"ms":null}'
  assert_case "ob-running-wrong-id-only" '{"mode":"block","id":"25","body":"a\nQSE 9 0\nb","running":true,"exit":null,"ms":null}'
  assert_case "ob-id-partial-exit" '{"mode":"block","id":"26","body":"a","running":true,"exit":null,"ms":null}'
  assert_case "ob-duration" '{"mode":"block","id":"k1","body":"a","running":false,"exit":2,"ms":1207}'
  assert_case "ob-duration-old" '{"mode":"block","id":"k2","body":"a","running":false,"exit":0,"ms":null}'
  assert_case "fmt-duration" '["0ms","12ms","1sec 207ms","1min 15sec","2hr 5min 5sec"]'
  assert_case "ob-base36-id" '{"mode":"block","id":"1l9rwfzevp2fc","body":"a\nQSE 1l9rwfzevp2fa 0\nb","running":false,"exit":3,"ms":null}'
}
# ---------- END OutBlock.js ----------

check_sgr
check_shellline
check_outblock

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
