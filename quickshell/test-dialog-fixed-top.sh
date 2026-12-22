#!/bin/sh
# The dialogs' input row stays put while the list under it shrinks, on kwi3's
# KWin host (config/Common/FixedTopHeight.qml): KWin keeps the centre of a
# window that resizes itself, so a window that followed its list moved.
# Headless: own KWin, D-Bus, runtime dir and config. ~10 s. Skips (0) without
# kwin_wayland or the deployed i3kwin script.
HERE=$(cd "$(dirname "$0")" && pwd)
LIB=$HOME/.local/lib
if ! command -v kwin_wayland >/dev/null || ! command -v dbus-run-session >/dev/null ||
   [ ! -d "$HOME/.local/share/kwin/scripts/i3kwin" ]; then
    echo "SKIP: needs kwin_wayland and the deployed i3kwin script"; exit 0
fi
T=$(mktemp -d) || exit 1
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/cfg/kwi3" "$T/qml"; mkdir -m 700 "$T/rt"
printf '[Plugins]\ni3kwinEnabled=true\n' >"$T/cfg/kwinrc"
ln -s "$HERE/../kwi3/config.js" "$T/cfg/kwi3/config.js"
ln -s "$HERE/config/Common" "$T/qml/Common"

cat >"$T/geo.js" <<'J'
workspace.windowAdded.connect(function (w) {
    if (!/^qs-/.test(w.caption)) return;
    w.frameGeometryChanged.connect(function () {
        var g = w.frameGeometry;
        console.warn("GEO " + w.caption + " y=" + g.y + " h=" + g.height);
    });
});
J
# qs-projects uses the helper; qs-launcher follows its list, as the control
# that shows this KWin does move such a window.
cat >"$T/qml/shell.qml" <<'Q'
import QtQuick
import Quickshell
import "Common"
ShellRoot {
    id: root
    property int rows: 8
    property int step: 0
    readonly property int listH: (rows + 1) * 20
    Window {
        id: fixed; title: "qs-projects"; width: 480; height: sizer.windowHeight
        flags: Qt.FramelessWindowHint
        FixedTopHeight { id: sizer; window: fixed; content: root.listH; reserve: 180 }
    }
    Window {
        id: loose; title: "qs-launcher"; width: 480; height: root.listH
        flags: Qt.FramelessWindowHint
    }
    Timer {
        interval: 600; running: true; repeat: true
        onTriggered: {
            root.step++
            if (root.step === 2) { fixed.visible = true; loose.visible = true }
            if (root.step === 4) root.rows = 1
            if (root.step === 5) root.rows = 0
            if (root.step === 6) root.rows = 8
            if (root.step === 7) Qt.quit()
        }
    }
}
Q
cat >"$T/inner.sh" <<I
sleep 2
gdbus call --session -d org.kde.KWin -o /Scripting -m org.kde.kwin.Scripting.loadScript "$T/geo.js" geo
gdbus call --session -d org.kde.KWin -o /Scripting -m org.kde.kwin.Scripting.start
timeout 10 quickshell -p "$T/qml"
I
env -u WAYLAND_DISPLAY -u DISPLAY -u DBUS_SESSION_BUS_ADDRESS \
    XDG_CONFIG_HOME="$T/cfg" XDG_RUNTIME_DIR="$T/rt" KWI3SOCK="$T/rt/k.sock" \
    QT_QPA_PLATFORM=wayland QT_FORCE_STDERR_LOGGING=1 QT_LOGGING_RULES='js.debug=true' \
    QML_IMPORT_PATH="$LIB/kwi3/qml" QT_PLUGIN_PATH="$LIB/qt6/plugins" \
    timeout -k 2 13 dbus-run-session -- kwin_wayland --virtual --width 1920 --height 1080 \
    --no-lockscreen --socket "kwtop$$" "sh $T/inner.sh" >"$T/log" 2>&1

ys() { sed -n "s/.*GEO $1 y=\([0-9.]*\) .*/\1/p" "$T/log" | sort -u | tr '\n' ' '; }
F=$(ys qs-projects); L=$(ys qs-launcher)
rc=0
[ "$(echo "$L" | wc -w)" -gt 1 ] && echo "PASS control: a window that follows its list moves (y $L)" ||
    { echo "FAIL control: window without the helper did not move (y '$L')"; rc=1; }
[ "$(echo "$F" | wc -w)" = 1 ] && echo "PASS the input row stays on one y ($F)" ||
    { echo "FAIL the input row moved (y '$F')"; rc=1; }
[ "$rc" = 0 ] || tail -20 "$T/log"
exit "$rc"
