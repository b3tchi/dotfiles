#!/usr/bin/env bash
# test-bar-symlink-safe.sh - kwi3/dot.yaml's step 3 (link the binary and
# session scripts; kwi3-8wb.2), with no network, no build and no real rotz.
#
#   kwi3/test-bar-symlink-safe.sh
#
# ---------------------------------------------------------------------------
# WHY THIS EXISTS
# ---------------------------------------------------------------------------
# kwi3-8wb.2, live: this dot used to `cp -a "$SRC/i3kwin/bar/." \
# "$HOME/.config/quickshell/kwi3/"`. On a box where ~/.config/quickshell is a
# symlink into this repo's own top-level quickshell config (it has its own
# shell.qml at quickshell/config/shell.qml), that copy followed the symlink
# and landed inside ~/.dotfiles itself as an untracked
# quickshell/config/kwi3/ - and it did not even fix the original bug: once a
# top-level shell.qml exists in a search path, quickshell 0.3.x's own `-c`
# resolution stops considering subdirectories entirely, so `qs -c kwi3`
# still failed. The fix removed the copy outright. (KWI3_BAR_PATH and the
# clone-relative bar it pointed at are themselves gone now too: sp004 Task
# 15, kwi3-234.15, dropped KWI3_BAR_PATH and switched the bar to the
# dotfiles main quickshell config, started as a bare `quickshell` with no
# dependency on $SRC at all; sp004 Task 18, kwi3-234.18, then deleted the
# i3kwin/bar/ directory. See i3kwin/session/kwi3-x11-session and
# i3kwin/README.md in the kwi3 repo.) This test is the regression guard:
# step 3, run for real against a symlinked ~/.config/quickshell, must
# write NOTHING under the symlink's target.
#
# ---------------------------------------------------------------------------
# WHY THIS EXTRACTS THE REAL SCRIPT RATHER THAN RESTATING IT
# ---------------------------------------------------------------------------
# Same technique as test-xrdp-install.sh: the text under test is read
# straight out of kwi3/dot.yaml with `yq`, between the "# 3. Link the
# binary" and "# 4. This BOX's own kwi3 xrdp listener" markers - the exact
# characters `rotz install kwi3` would run for this step. Steps 1 (clone)
# and 2 (build) are not under test here: they need network and a compiler,
# and step 3 only reads the variables ($SRC, $FINAL_BIN) they would have set,
# never their side effects, so this test sets those two itself.
#
# ---------------------------------------------------------------------------
# WHAT IS STUBBED, AND WHY
# ---------------------------------------------------------------------------
#   rotz   a pure recorder, exit 0. The real binary would try to read this
#          account's actual dotfiles link graph, which a throwaway $HOME has
#          none of; stubbing it is also what keeps this test from linking
#          anything into a real home even by accident.
#
# `ln`, `mkdir` are NOT stubbed: they are the ordinary, harmless filesystem
# operations step 3 actually performs, confined entirely to $FAKE_HOME
# (a mktemp -d), which is exactly what this test needs to be honest about.
#
# ---------------------------------------------------------------------------
# SAFETY
# ---------------------------------------------------------------------------
#   - never runs rotz for real, never touches the real $HOME or
#     ~/.dotfiles - every path is inside $STATE (a mktemp -d), removed on
#     exit;
#   - the symlink target it writes into for the test is ALSO inside $STATE,
#     never the real ~/.dotfiles/quickshell/config;
#   - asserts the extracted fragment's TEXT contains no "quickshell" at all,
#     as a second, independent guard on top of the filesystem check - a
#     fragment that stopped touching the symlink by accident (e.g. by
#     copying somewhere else inside ~/.config) would still fail this one.

set -u -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
DOT_YAML="$REPO_ROOT/kwi3/dot.yaml"

command -v yq >/dev/null 2>&1 || { echo "test-bar-symlink-safe: needs yq" >&2; exit 2; }
[ -r "$DOT_YAML" ] || { echo "test-bar-symlink-safe: missing $DOT_YAML" >&2; exit 2; }

pass=0; fail=0
ok()  { pass=$((pass + 1)); printf '  ok   %s\n' "$*"; }
bad() { fail=$((fail + 1)); printf '  FAIL %s\n' "$*"; }
check() { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (got '$1', want '$2')"; fi; }
has()  { if grep -qF -- "$2" "$1" 2>/dev/null; then ok "$3"; else bad "$3 (not in $(basename "$1"))"; fi; }
hasnt() { if grep -qF -- "$2" "$1" 2>/dev/null; then bad "$3 (found '$2')"; else ok "$3"; fi; }

STATE="$(mktemp -d "${TMPDIR:-/tmp}/kwi3-bar-symlink-test.XXXXXX")"
trap 'rm -rf "$STATE"' EXIT

BIN="$STATE/bin"
FAKE_HOME="$STATE/home"
TRACE="$STATE/trace"
mkdir -p "$BIN" "$FAKE_HOME"
: > "$TRACE"

cat > "$BIN/rotz" <<'EOF'
#!/bin/sh
printf 'rotz %s\n' "$*" >> "$TRACE"
exit 0
EOF
chmod +x "$BIN/rotz"

# --------------------------------------------------- extract the real text
FRAGMENT="$STATE/step3.sh"
yq -r '.linux.installs.cmd' "$DOT_YAML" \
  | sed -n '/^# 3\. Link the binary/,/^# 4\. This BOX'"'"'s own kwi3 xrdp listener/p' \
  | sed '$d' \
  > "$FRAGMENT"
[ -s "$FRAGMENT" ] || { echo "test-bar-symlink-safe: extracted fragment is empty - have the marker comments moved?" >&2; exit 2; }

# ===========================================================================
echo "-- the extracted step-3 text itself"
# ===========================================================================
# A comment may still warn future editors not to write through the symlink
# (and does); what must be gone is any EXECUTABLE line naming it.
CODE_MENTIONS="$(grep -v '^[[:space:]]*#' "$FRAGMENT" | grep -c 'quickshell' || true)"
check "$CODE_MENTIONS" "0" \
      "no executable line in step 3 names quickshell - the bar copy is gone, not moved"
has "$FRAGMENT" 'ln -sf "$FINAL_BIN"' "it still links the binary"
has "$FRAGMENT" "rotz link kwi3 --force" "and still links this dot's own config via rotz"

# ===========================================================================
echo "-- run it for real, against a symlinked ~/.config/quickshell"
# ===========================================================================
# The trap: ~/.config/quickshell -> a directory that has its OWN top-level
# shell.qml (Jan's real quickshell config, on this box). Fingerprint that
# target directory before running step 3, run it, and fingerprint it again -
# any new file, any changed file, is the bug back.
QS_TARGET="$STATE/real-quickshell-config"
mkdir -p "$QS_TARGET"
echo "// Jan's own top-level quickshell config" > "$QS_TARGET/shell.qml"
mkdir -p "$FAKE_HOME/.config"
ln -s "$QS_TARGET" "$FAKE_HOME/.config/quickshell"

fingerprint() { find "$QS_TARGET" -printf '%P %s %T@\n' 2>/dev/null | sort; }
FP_BEFORE="$(fingerprint)"

SRC="$STATE/fake-clone"
mkdir -p "$SRC/i3kwin/bar" "$SRC/i3kwin/adapters/x11/build" "$SRC/i3kwin/session"
echo "// fake bar source" > "$SRC/i3kwin/bar/shell.qml"
echo '#!/bin/sh' > "$SRC/i3kwin/adapters/x11/build/i3kwin-x11"
chmod +x "$SRC/i3kwin/adapters/x11/build/i3kwin-x11"
: > "$SRC/i3kwin/session/kwi3-x11-session"
: > "$SRC/i3kwin/session/kwi3-session-env.sh"
mkdir -p "$SRC/i3kwin/bin"
: > "$SRC/i3kwin/bin/kwi3-msg"
FINAL_BIN="$SRC/i3kwin/adapters/x11/build/i3kwin-x11"

env -i \
    HOME="$FAKE_HOME" \
    PATH="$BIN:/usr/bin:/bin" \
    TRACE="$TRACE" \
    SRC="$SRC" \
    FINAL_BIN="$FINAL_BIN" \
    bash "$FRAGMENT" >"$STATE/run.out" 2>&1
rc=$?
check "$rc" "0" "step 3 exits 0 against a symlinked ~/.config/quickshell"

FP_AFTER="$(fingerprint)"
check "$FP_AFTER" "$FP_BEFORE" \
      "the symlink TARGET is byte-for-byte unchanged - nothing was written through it"

if [ -e "$FAKE_HOME/.config/quickshell/kwi3" ]; then
  bad "no quickshell/kwi3 subdirectory was created through the symlink either"
else
  ok "no quickshell/kwi3 subdirectory was created through the symlink either"
fi

# the rest of step 3 still did its real job
if [ -L "$FAKE_HOME/.local/bin/i3kwin-x11" ] \
   && [ "$(readlink "$FAKE_HOME/.local/bin/i3kwin-x11")" = "$FINAL_BIN" ]; then
  ok "the binary is still linked (not copied) to the built path"
else
  bad "the binary link is missing or wrong"
fi
if [ -L "$FAKE_HOME/.local/bin/kwi3-x11-session" ]; then
  ok "kwi3-x11-session is still linked from the clone"
else
  bad "kwi3-x11-session link is missing"
fi
# kwi3-msg must be on PATH: nushell/actions/wm-ipc.nu does nothing without
# it, so wm-current-workspace answered "local" and every terminal launched on
# a project workspace joined tmux session @local instead of the project's.
# Since kwi3 2026-12-10 it is two builds: kwi3-msg-py links the clone's
# python script, kwi3-msg links kwi3-msg-py when no kwi3-msg-go was built -
# as here, a tag without i3kwin/kwi3msg and no go on PATH.
if [ -L "$FAKE_HOME/.local/bin/kwi3-msg-py" ] \
   && [ "$(readlink "$FAKE_HOME/.local/bin/kwi3-msg-py")" = "$SRC/i3kwin/bin/kwi3-msg" ]; then
  ok "kwi3-msg-py is linked from the clone"
else
  bad "kwi3-msg-py link is missing or wrong"
fi
if [ "$(readlink "$FAKE_HOME/.local/bin/kwi3-msg" 2>/dev/null)" = kwi3-msg-py ] \
   && [ ! -e "$FAKE_HOME/.local/bin/kwi3-msg-go" ]; then
  ok "no Go source: kwi3-msg -> kwi3-msg-py (wm-ipc.nu needs it on PATH)"
else
  bad "kwi3-msg should be a link to kwi3-msg-py: $(ls -l "$FAKE_HOME/.local/bin/" 2>&1 | grep kwi3-msg)"
fi

# kwi3-msg-go: a tag that has i3kwin/kwi3msg and go on PATH builds it and
# points kwi3-msg at it; a build that fails leaves the python one, removes
# the old Go binary and warns. A stand-in main.go: what is under test is the
# step's wiring, not kwi3-msg (the kwi3 repo's kwi3-msg-go-test.sh is that).
GO=$(command -v go 2>/dev/null)
if [ -z "$GO" ]; then
  echo "SKIP: no go - the kwi3-msg-go build cases"
else
  mkdir -p "$SRC/i3kwin/kwi3msg"
  printf 'module kwi3msg\n\ngo 1.22\n' > "$SRC/i3kwin/kwi3msg/go.mod"
  printf 'package main\n\nfunc main() {}\n' > "$SRC/i3kwin/kwi3msg/main.go"
  run_step() {
    env -i HOME="$FAKE_HOME" PATH="$BIN:$(dirname "$GO"):/usr/bin:/bin" TRACE="$TRACE" \
        SRC="$SRC" FINAL_BIN="$FINAL_BIN" bash "$FRAGMENT" >"$STATE/run-go.out" 2>&1
  }
  run_step; rc=$?
  check "$rc" "0" "with Go source: step 3 exits 0"
  if [ "$(readlink "$FAKE_HOME/.local/bin/kwi3-msg")" = kwi3-msg-go ] \
     && [ -f "$FAKE_HOME/.local/bin/kwi3-msg-go" ] && [ ! -L "$FAKE_HOME/.local/bin/kwi3-msg-go" ] \
     && [ -x "$FAKE_HOME/.local/bin/kwi3-msg-go" ]; then
    ok "with Go source: kwi3-msg-go is built and kwi3-msg -> kwi3-msg-go"
  else
    bad "with Go source: $(ls -l "$FAKE_HOME/.local/bin/" | grep kwi3-msg) / $(tail -3 "$STATE/run-go.out")"
  fi
  echo 'this is not go' > "$SRC/i3kwin/kwi3msg/main.go"
  run_step; rc=$?
  check "$rc" "0" "a failed Go build: step 3 still exits 0"
  if [ "$(readlink "$FAKE_HOME/.local/bin/kwi3-msg")" = kwi3-msg-py ] \
     && [ ! -e "$FAKE_HOME/.local/bin/kwi3-msg-go" ] \
     && [ ! -e "$FAKE_HOME/.local/bin/.kwi3-msg-go.new" ] \
     && grep -q 'kwi3-msg-go did not build' "$STATE/run-go.out"; then
    ok "a failed Go build: kwi3-msg -> kwi3-msg-py, the old Go binary gone, a warning"
  else
    bad "a failed Go build: $(ls -la "$FAKE_HOME/.local/bin/" | grep kwi3-msg) / $(tail -3 "$STATE/run-go.out")"
  fi
fi
has "$TRACE" "rotz link kwi3 --force" "and rotz link kwi3 --force still ran"

echo
echo "test-bar-symlink-safe: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
