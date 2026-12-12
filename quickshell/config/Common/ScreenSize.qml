pragma Singleton
import Quickshell
import QtQuick

// Live screen width, in the compositor's logical pixels (user 2026-12-12).
// Qt's own screen size (Window.screen / Quickshell.screens) goes stale after
// a display scale change: on the phone, 2 -> 1.5 -> 2 left a running
// quickshell reporting 720 instead of 540 until it restarted (dotfiles-xaz3).
// The bar (Bar.qml) is a PanelWindow anchored left+right, so the compositor
// sizes it to the real output on every change; it publishes that width
// (plus its own side margins) here. 0 = no bar yet: callers fall back to
// Qt's screen size.
Singleton {
    property int width: 0
}
