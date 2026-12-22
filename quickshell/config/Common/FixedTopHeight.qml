import QtQuick
import "."

// Window height for a dialog whose input is its top row and whose list grows
// and shrinks below it. When a Wayland window resizes itself, KWin keeps the
// window's CENTRE, not its top left, so every keystroke that shortened the
// list moved the input row down (X11 keeps the top left). On kwi3's KWin host
// the window therefore keeps one height while it is open - `reserve`, or the
// tallest content seen - and the dialog paints only `content` px of it; the
// rest is transparent. Everywhere else `height` is just `content`.
Item {
    id: root
    property var window: null
    property real content: 0        // px the dialog paints now
    property real reserve: 0        // px it can grow to while open
    readonly property bool active: Qt.platform.pluginName === "wayland" && Kwi3Grid.active
    readonly property real windowHeight: active ? Math.max(content, reserve, _tallest) : content
    // a click on the transparent rest: to the user that is outside the dialog
    signal clickedOutside()

    property real _tallest: 0
    onContentChanged: if (window && window.visible) _tallest = Math.max(_tallest, content)
    Connections {
        target: root.window
        function onVisibleChanged() { root._tallest = root.window.visible ? root.content : 0 }
    }

    anchors.fill: parent
    z: -2
    MouseArea {
        y: root.content
        width: parent.width
        height: Math.max(0, parent.height - y)
        enabled: root.active
        onClicked: root.clickedOutside()
    }
}
