#!/usr/bin/env bash
# Session.splitFor and densityFor: when the workspace tabs go to a bottom bar.
# Evaluated by a real quickshell under its own Xvfb, against this repo's
# machine files.  usage: quickshell/test-bar-split.sh   (TEST_DISPLAY=:97)
set -u
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DPY="${TEST_DISPLAY:-:97}"
T=$(mktemp -d)
trap 'kill "${X:-}" 2>/dev/null; rm -rf "$T"' EXIT
mkdir -p "$T/cfg" "$T/run" "$T/cache"
chmod 700 "$T/run"
ln -s "$HERE/config/Common" "$T/cfg/Common"
cat >"$T/cfg/shell.qml" <<'QML'
import Quickshell
import QtQuick
import "Common"
ShellRoot {
    Component.onCompleted: {
        var c = { razr: ["rdp0", 1080, 2418], razrLandscape: ["rdp0", 2418, 1080],
                  desktop: ["rdp0", 1920, 1080], portrait: ["rdp0", 1080, 1920], unknown: ["rdp0", 0, 0],
                  seat0: ["eDP-1", 1080, 2418], nothing: ["DSI-1", 540, 1200], nothingLandscape: ["DSI-1", 1200, 540] }
        for (var k in c)
            console.log("CASE " + k + "=" + Session.splitFor(c[k][0], c[k][1], c[k][2])
                + "," + Session.densityFor(c[k][0], c[k][1], c[k][2]) + ";")
        Qt.quit()
    }
}
QML
Xvfb "$DPY" -noreset -screen 0 800x600x24 >/dev/null 2>&1 &
X=$!
sleep 0.7
run() { # <machine file> [VAR=VALUE]
	local m=$1; shift
	env -u WAYLAND_DISPLAY -u SWAYSOCK -u QS_BAR_SPLIT -u QS_BAR_DENSITY "$@" DISPLAY="$DPY" QT_QPA_PLATFORM=xcb \
		XDG_RUNTIME_DIR="$T/run" XDG_CACHE_HOME="$T/cache" QS_MACHINE_CONFIG="$m" \
		timeout 10 quickshell -p "$T/cfg" 2>&1 | grep -o 'CASE [^;]*' >"$T/out"
}
fail=0
check() { # <what> <case> <want>
	local got; got=$(sed -n "s/^CASE $2=//p" "$T/out")
	if [ "$got" = "$3" ]; then echo "ok   - $1"; else echo "FAIL - $1: got '$got', want '$3'"; fail=1; fi
}
run "$HERE/machines/jan-swiftsf31441.json"
check "Razr: tabs at the bottom" razr true,compact
check "Razr on its side: one bar" razrLandscape false,full
check "a desktop client: one bar" desktop false,full
check "a portrait monitor is no phone" portrait false,compact
check "no screen yet: one bar" unknown false,minimal
check "the laptop's own screen is left alone" seat0 false,compact
run "$HERE/machines/nothing-spacewar.json"
check "Nothing phone: split as before" nothing true,compact
check "Nothing phone: on its side too" nothingLandscape true,compact
run "$HERE/machines/jan-swiftsf31441.json" QS_BAR_SPLIT=0
check "QS_BAR_SPLIT=0 wins" razr false,compact
run /nonexistent QS_BAR_SPLIT=auto
check "QS_BAR_SPLIT=auto" razr true,compact
exit $fail
