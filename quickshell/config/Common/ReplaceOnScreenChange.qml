import QtQuick
import "."

// Re-places an open dialog after the screen changes size (rotation or a
// display scale change, user 2026-12-13). kwi3 places a dialog only when it
// is mapped (kwi3/config.js dialogInputPoint), so one left open across the
// change keeps the old screen's coordinates. Unmapping and remapping the
// window has kwi3 manage it again on the new work area. Only the Window's
// visibility flips: the dialog's own state (mode, typed text, selection) is
// untouched, and the focus-loss handlers see visible == false and keep it.
Item {
    id: root
    property var window: null
    // emitted just before the remap: a dialog whose size depends on the
    // screen (the switcher's width) recomputes it here
    signal replacing()

    Connections {
        target: ScreenSize
        function onWidthChanged() {
            var w = root.window
            if (!w || !w.visible) return
            root.replacing()
            w.visible = false
            Qt.callLater(function () { w.visible = true })
        }
    }
}
