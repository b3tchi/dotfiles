#!/usr/bin/env bash
# test-carapace-source.sh — headless tests for Common/CarapaceSource.qml
# (sp049 Task 5 / ft020). A STUB `carapace` is first on PATH: it logs argv
# (one `ARGV|a|b|...|` line per call) and replies from files in $STUB_DIR,
# keyed by the last argument (the current token): reply.<cur> (default
# reply.default), sleep.<cur> (seconds), fail.<cur> (exit 3).
# Harness pattern copied from test-cmdline-js.sh (own Xvfb via -displayfd,
# xcb forced, ~200 ms quit Timer, cleanup kills only our own Xvfb).
# usage: quickshell/test-carapace-source.sh   env: SELFTEST=1 XVFB= QUICKSHELL=
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
COMMON_DIR="$SCRIPT_DIR/config/Common"
XVFB="${XVFB:-Xvfb}"
QUICKSHELL="${QUICKSHELL:-quickshell}"
DPY="${TEST_DISPLAY:-}"
SELFTEST="${SELFTEST:-0}"
XVFB_PID=

TMP="/tmp/qs-carapace-test.$$"
CFG="$TMP/cfg"; RUN="$TMP/run"; CCH="$TMP/cache"; CASES="$TMP/cases.txt"
STUB_DIR="$TMP/stub"; BIN="$TMP/bin"; FAKE="$TMP/fakebin"
PASS=0; FAIL=0

pass() { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL  %s\n         expected: %s\n         actual:   %s\n' "$1" "$2" "$3"; }
scenario() { printf '\n[%s]\n' "$1"; }
case_of() { sed -n "s/^CASE $1 //p" "$CASES" | head -1; }
assert_case() { local got; got="$(case_of "$1")"; if [ "$2" = "$got" ]; then pass "$1"; else fail "$1" "$2" "$got"; fi; }
assert_eq() { if [ "$2" = "$3" ]; then pass "$1"; else fail "$1" "$2" "$3"; fi; }

cleanup() {
  [ -n "${XVFB_PID:-}" ] && kill "$XVFB_PID" 2>/dev/null
  rm -rf "$TMP"
}
trap cleanup EXIT

command -v "$QUICKSHELL" >/dev/null 2>&1 || { echo "FATAL: $QUICKSHELL not found" >&2; exit 1; }
if command -v "$XVFB" >/dev/null 2>&1; then USE_XVFB=1; else USE_XVFB=0; fi

mkdir -p "$TMP" "$CFG" "$RUN" "$CCH" "$STUB_DIR" "$BIN" "$FAKE"
chmod 700 "$RUN"
ln -s "$COMMON_DIR" "$CFG/Common"

# ---- stub carapace + fixtures ----
cat > "$BIN/carapace" <<'SH'
#!/bin/sh
if [ "$1" = "--list" ]; then
  printf '{"nmcli":[{"name":"nmcli"}],"sudo":[{"name":"sudo"}]}\n'; exit 0
fi
printf 'ARGV' >> "$STUB_DIR/argv.log"
for a in "$@"; do printf '|%s' "$a" >> "$STUB_DIR/argv.log"; done
printf '|\n' >> "$STUB_DIR/argv.log"
for last in "$@"; do :; done
[ -f "$STUB_DIR/sleep.$last" ] && sleep "$(cat "$STUB_DIR/sleep.$last")"
[ -f "$STUB_DIR/fail.$last" ] && exit 3
if [ -f "$STUB_DIR/reply.$last" ]; then cat "$STUB_DIR/reply.$last"; else cat "$STUB_DIR/reply.default"; fi
SH
chmod +x "$BIN/carapace"
printf '#!/bin/sh\n' > "$FAKE/qsfake-alpha"; cp "$FAKE/qsfake-alpha" "$FAKE/qsfake-beta"
chmod +x "$FAKE/qsfake-alpha" "$FAKE/qsfake-beta"
: > "$STUB_DIR/argv.log"
echo '{"values":[{"value":"connection","description":"Manage connections"}],"nospace":""}' > "$STUB_DIR/reply.default"
echo '{"values":[{"value":"from-a","description":"A"}]}' > "$STUB_DIR/reply.a"
echo '{"values":[{"value":"from-b","description":"B","display":"B!"}]}' > "$STUB_DIR/reply.b"
echo 0.8 > "$STUB_DIR/sleep.a"
echo 'not json {' > "$STUB_DIR/reply.bad"
: > "$STUB_DIR/fail.fail"
awk 'BEGIN{printf "{\"values\":["; for(i=1;i<=1000;i++){printf "%s{\"value\":\"v%d\",\"description\":\"d\"}", (i>1?",":""), i} print "]}"}' > "$STUB_DIR/reply.cap"

cat > "$CFG/shell.qml" <<'QMLEOF'
import Quickshell
import QtQuick
import "./Common"

ShellRoot {
  function emit(name, payload) { console.log("CASE " + name + " " + payload) }
  function vals(s) { return JSON.stringify(s.rows.map(function (r) { return r.value })) }

  CarapaceSource { id: main; debounce: 10 }
  CarapaceSource { id: nocar; debounce: 10; carapaceBin: "carapace-does-not-exist" }

  property int t: 0
  Timer {
    interval: 50; running: true; repeat: true
    onTriggered: { t += 50; step(t) }
  }
  function step(t) {
    if (t === 400) main.line = "nmcli con ", main.cursor = 10
    if (t === 700) { emit("argv-rows", vals(main)); emit("argv-row0", JSON.stringify(main.rows[0])) ; main.line = "sudo nmcli c"; main.cursor = 12 }
    if (t === 1000) { emit("sudo-rows", vals(main)); main.line = "pactl set "; main.cursor = 10 }
    if (t === 1300) { emit("unknown-rows", vals(main)); main.line = "qsfake-"; main.cursor = 7 }
    if (t === 1600) { emit("path-rows", vals(main)); main.line = "nmcli a"; main.cursor = 7 }
    if (t === 1800) { main.line = "nmcli b"; main.cursor = 7 }
    if (t === 2100) { emit("stale-rows-early", vals(main)) }
    if (t === 3000) { emit("stale-rows-late", vals(main)); main.line = "nmcli good"; main.cursor = 10 }
    if (t === 3300) { emit("pre-bad-rows", vals(main)); main.line = "nmcli bad"; main.cursor = 9 }
    if (t === 3600) { emit("bad-json-rows", vals(main)); main.line = "nmcli good"; main.cursor = 10 }
    if (t === 3900) { main.line = "nmcli fail"; main.cursor = 10 }
    if (t === 4200) { emit("exit-fail-rows", vals(main)); main.line = "nmcli cap"; main.cursor = 9 }
    if (t === 4500) { emit("cap-count", main.rows.length); main.line = "nmcli con"; main.cursor = 9; nocar.line = "nmcli con"; nocar.cursor = 9 }
    if (t === 4800) { emit("apply", JSON.stringify(main.apply(main.rows[0]))) ; nocar.line = "qsfake-"; nocar.cursor = 7 }
    if (t === 5100) { emit("nocarapace-path", vals(nocar)) }
    if (t === 5200) { emit("DONE", "1"); quitTimer.start() }
  }
  Timer { id: quitTimer; interval: 200; onTriggered: Qt.quit() }
  // nocar later-token check happens at t=4500 -> 4800
  Timer { interval: 4790; running: true; onTriggered: emit("nocarapace-later", vals(nocar)) }
}
QMLEOF

start_xvfb_free() {
  local i n=""
  "$XVFB" -displayfd 3 -screen 0 640x480x24 3>"$TMP/xvfb.dpy" >"$TMP/xvfb.log" 2>&1 &
  XVFB_PID=$!
  for i in $(seq 1 40); do
    n="$(tr -dc '0-9' < "$TMP/xvfb.dpy" 2>/dev/null)"
    [ -n "$n" ] && break
    kill -0 "$XVFB_PID" 2>/dev/null || break
    sleep 0.25
  done
  [ -n "$n" ] || { echo "FATAL: Xvfb reported no display" >&2; exit 1; }
  DPY=":$n"
}
if [ "$USE_XVFB" = 1 ]; then
  [ -z "$DPY" ] && start_xvfb_free
  PLAT=(env DISPLAY="$DPY" QT_QPA_PLATFORM=xcb)
else
  PLAT=(env QT_QPA_PLATFORM=offscreen)
fi

timeout 40 env -u SWAYSOCK -u KWI3SOCK -u WAYLAND_DISPLAY "${PLAT[@]}" \
  PATH="$BIN:$FAKE:$PATH" STUB_DIR="$STUB_DIR" \
  XDG_CONFIG_HOME="$CFG" XDG_RUNTIME_DIR="$RUN" XDG_CACHE_HOME="$CCH" \
  "$QUICKSHELL" -p "$CFG" >"$TMP/qs.out" 2>&1
grep -a 'CASE ' "$TMP/qs.out" | sed 's/^.*CASE /CASE /' > "$CASES"
if ! grep -q '^CASE DONE 1$' "$CASES"; then
  echo "FATAL: harness did not complete" >&2; tail -30 "$TMP/qs.out" >&2; exit 1
fi

scenario "argv-shape"
EXP_ARGV='ARGV|nmcli|export|nmcli|con||'
[ "$SELFTEST" = "1" ] && EXP_ARGV='ARGV|nmcli|export|con||'   # self-test: wrong -> FAIL
assert_eq "argv-exact" "$EXP_ARGV" "$(grep -F 'ARGV|nmcli|export|nmcli|con|' "$STUB_DIR/argv.log" | head -1)"
assert_case "argv-rows" '["connection"]'
assert_case "argv-row0" '{"value":"connection","description":"Manage connections","display":"connection"}'
assert_eq "sudo-argv" 'ARGV|sudo|export|sudo|nmcli|c|' "$(grep -F 'ARGV|sudo|' "$STUB_DIR/argv.log" | head -1)"

scenario "unknown-cmd-no-spawn"
assert_eq "pactl-not-spawned" "0" "$(grep -c pactl "$STUB_DIR/argv.log")"
assert_case "unknown-rows" '[]'

scenario "path-first-token"
assert_case "path-rows" '["qsfake-alpha","qsfake-beta"]'
assert_eq "path-no-carapace-spawn" "0" "$(grep -c 'qsfake' "$STUB_DIR/argv.log")"

scenario "stale-dropped"
assert_case "stale-rows-early" '["from-b"]'
assert_case "stale-rows-late" '["from-b"]'

scenario "errors -> empty rows, one warn each"
assert_case "pre-bad-rows" '["connection"]'
assert_case "bad-json-rows" '[]'
assert_case "exit-fail-rows" '[]'
assert_eq "warn-count" "2" "$(grep -ac 'CarapaceSource: ' "$TMP/qs.out")"

scenario "cap-200"
assert_case "cap-count" '200'

scenario "apply"
assert_case "apply" '{"line":"nmcli connection ","cursor":17}'

scenario "carapace missing from PATH"
assert_case "nocarapace-later" '[]'
assert_case "nocarapace-path" '["qsfake-alpha","qsfake-beta"]'

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
