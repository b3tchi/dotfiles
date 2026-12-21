#!/bin/sh
# test-recover.sh - kwi3-kwin-recover against stub daemons. Touches no real
# session: the stubs carry a $KWI3SOCK of their own.
set -u
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
T=$(mktemp -d); mkdir "$T/bin" "$T/state"
export KWI3SOCK="$T/test.sock" KWI3_KWIN_BIN="$T/bin" XDG_STATE_HOME="$T/state"
trap 'for _f in "$T"/*.pid; do kill -9 "$(cat "$_f")" 2>/dev/null; done; rm -rf "$T"' EXIT
fails=0
ok() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails + 1)); fi; }

# A process named hotkeyd whose argv holds "--input kwin".
cat > "$T/hk.py" <<'P'
import signal, sys, time
open('/proc/self/comm', 'w').write('hotkeyd')
if 'wedged' in sys.argv: signal.signal(signal.SIGTERM, signal.SIG_IGN)
open(sys.argv[1], 'w').write(str(__import__('os').getpid()))
time.sleep(60)
P
start() { _f=$1; shift; "$@" & while [ ! -s "$_f" ]; do sleep 0.05; done; }
alive() { kill -0 "$1" 2>/dev/null && ! grep -q '^State:.Z' "/proc/$1/status"; }
printf '#!/bin/sh\necho reload >>"%s/reloads"\n' "$T" > "$T/bin/i3reload"; chmod +x "$T/bin/i3reload"

start "$T/tail.pid"  python3 "$T/hk.py" "$T/tail.pid" state-tail
start "$T/other.pid" env KWI3SOCK="$T/other.sock" python3 "$T/hk.py" "$T/other.pid" --input kwin
start "$T/old.pid"   python3 "$T/hk.py" "$T/old.pid" --input kwin wedged
old=$(cat "$T/old.pid")
# The session's respawn loop: one new daemon once the old one is gone.
( while kill -0 "$old" 2>/dev/null && ! grep -q '^State:.Z' "/proc/$old/status"; do sleep 0.1; done
  exec python3 "$T/hk.py" "$T/new.pid" --input kwin ) &

sh "$HERE/kwi3-kwin-recover" 2>"$T/err"; rc=$?
ok "exit 0 once the daemon is back"          '[ "$rc" = 0 ]'
ok "a daemon that ignores TERM is replaced"  '! alive "$old" && alive "$(cat "$T/new.pid")"'
ok "the bar's state-tail is left alone"      'alive "$(cat "$T/tail.pid")"'
ok "another session's daemon is left alone"  'alive "$(cat "$T/other.pid")"'
ok "kwi3 is reloaded once"                   '[ "$(cat "$T/reloads")" = reload ]'

( unset KWI3SOCK; sh "$HERE/kwi3-kwin-recover" 2>/dev/null ); rc=$?
ok "no session: exit 1, nothing killed"      '[ "$rc" = 1 ] && alive "$(cat "$T/new.pid")"'
[ "$fails" = 0 ] || { cat "$T/err"; exit 1; }
