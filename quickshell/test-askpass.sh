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
cleanup() { for p in $PIDS; do kill "$p" 2>/dev/null; done; rm -rf "$T"; }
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
#   none: never writes   fail: exit 1
cat > "$T/bin/quickshell" <<'FQ'
#!/bin/sh
echo "$*" >> "$QS_FAKE_LOG"
for a; do fifo=$a; done
case "${QS_FAKE_MODE:-answer}" in
  fail) exit 1 ;;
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
QS_FAKE_MODE=empty run p >"$T/o"; rc=$?
[ "$rc" = 1 ] && [ ! -s "$T/o" ] && nofifo && ok empty-is-failure || fail empty-is-failure "rc=$rc"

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

printf '\n%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = 0 ]
