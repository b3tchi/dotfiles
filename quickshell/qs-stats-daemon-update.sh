#!/bin/sh
# Build ~/.local/bin/qs-stats-daemon from qs-stats-daemon.c when the binary
# is missing or the source changed. The source is hash-checked (sha1 in
# ~/.cache/qs-stats-daemon.sha) so a `git pull` triggers a rebuild even
# though git does not bump file mtimes.
#
# Prints "rebuilt" after a fresh build, so a caller knows a running daemon
# is stale and must restart. Exits 0 when there is nothing to do or no
# compiler (the bar then polls on its own); 1 only when a build failed.
#
# Callers: quickshell/dot.yaml's install (every session type, including
# sessions that start quickshell without qs-start.sh, e.g. the
# kwi3-phone session's bar-loop) and qs-start.sh (rebuild after a pull).
# Termux (outside proot) builds with qs-stats-daemon-build.sh instead.

DAEMON="$HOME/.local/bin/qs-stats-daemon"
SRC="$(cd "$(dirname "$0")" && pwd)/qs-stats-daemon.c"
HASH_FILE="$HOME/.cache/qs-stats-daemon.sha"

[ -f "$SRC" ] || exit 0
CC=""
for c in clang gcc cc; do
    if command -v "$c" >/dev/null 2>&1; then CC="$c"; break; fi
done
[ -n "$CC" ] || exit 0

mkdir -p "$(dirname "$DAEMON")" "$(dirname "$HASH_FILE")"
new="$(sha1sum "$SRC" | awk '{print $1}')"
old="$(cat "$HASH_FILE" 2>/dev/null || echo none)"
[ -x "$DAEMON" ] && [ "$new" = "$old" ] && exit 0

echo "Building qs-stats-daemon ($CC)..." >&2
"$CC" -O2 -Wall -o "$DAEMON" "$SRC" || exit 1
chmod +x "$DAEMON"
echo "$new" >"$HASH_FILE"
echo rebuilt
