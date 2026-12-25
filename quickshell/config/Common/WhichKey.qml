import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Window

// The which-key panel: hotkeyd's menu layer, opened by tapping the leader
// modifier, listed as key + what it does. hotkeyd owns the keys and the
// contents (`hotkeyd which-key`, cmd/hotkeyd/whichkey.go), so this window
// only draws, and takes no focus. A plain top-level window titled
// qs-whichkey; kwi3's config.js puts it in the bottom right corner.
Window {
    id: panel
    required property string layer    // hotkeyd's layer and held sublayer
    required property string mod      // "", "shift", "ctrl"
    required property string command  // the hotkeyd binary
    required property int screenW
    required property int screenH

    property var pages: ({})
    readonly property var rows: pages[mod] || []

    // Measured over every page, so holding Shift does not resize the panel.
    readonly property var extent: {
        var n = 0, k = 0, t = 0
        for (var p in pages) {
            n = Math.max(n, pages[p].length)
            for (var i = 0; i < pages[p].length; i++) {
                k = Math.max(k, keyFm.advanceWidth(pages[p][i].key))
                t = Math.max(t, textFm.advanceWidth(pages[p][i].text))
            }
        }
        return { rows: n, key: cells(k), text: cells(t) }
    }
    // On kwi3 every column is whole cells, as in the controls panel.
    readonly property int cellW: Kwi3Grid.active ? Kwi3Grid.moduleW : 0
    function cells(w) { return cellW > 0 ? Math.ceil(w / cellW) * cellW : Math.ceil(w) }
    readonly property int gap: DialogTheme.textLeftMargin
    readonly property int borderV: Kwi3Grid.active ? Kwi3Grid.moduleH : 2 * gap
    readonly property int colW: extent.key + extent.text + 4 * gap
    // One column, unless the screen is too low for it (the phone on its side):
    // then as few as fit. 4 rows are left for the bar, 1 for the footer.
    readonly property int fitRows: Math.max(1,
        Math.floor((screenH - 2 * borderV) / DialogTheme.rowHeight) - 5)
    readonly property int columns: Math.max(1, Math.min(Math.ceil(extent.rows / fitRows),
        Math.floor((screenW - 2 * gap) / colW)))
    readonly property int perColumn: Math.ceil(extent.rows / columns)

    FontMetrics { id: keyFm; font.family: DialogTheme.font; font.pixelSize: DialogTheme.fontSize; font.bold: true }
    FontMetrics { id: textFm; font.family: DialogTheme.font; font.pixelSize: DialogTheme.fontSize }

    transientParent: null
    visible: layer === "which-key" && extent.rows > 0
    title: "qs-whichkey"
    flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
    width: columns * colW + 2 * gap
    height: (perColumn + 1) * DialogTheme.rowHeight + 2 * borderV
    color: DialogTheme.bodyBg

    // Read at start, so the first tap is not kept waiting, and again on every
    // opening: hotkeyd may have been rebuilt since.
    Process {
        id: menuRead
        command: [panel.command, "which-key"]
        running: true
        stdout: SplitParser {
            onRead: data => { try { panel.pages = JSON.parse(data) } catch (err) {} }
        }
    }
    onLayerChanged: if (layer === "which-key") menuRead.running = true

    Grid {
        x: panel.gap
        y: panel.borderV
        flow: Grid.TopToBottom
        rows: panel.perColumn
        columns: panel.columns
        Repeater {
            model: panel.rows
            Item {
                required property var modelData
                width: panel.colW
                height: DialogTheme.rowHeight
                Text {
                    x: panel.gap
                    width: panel.extent.key
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    text: modelData.key
                    color: ModeBarTheme.highlight
                    font.family: DialogTheme.font
                    font.pixelSize: DialogTheme.fontSize
                    font.bold: true
                    renderType: Text.NativeRendering
                }
                Text {
                    x: 2 * panel.gap + panel.extent.key
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.text
                    // "+name" opens another layer
                    color: modelData.text.charAt(0) === "+" ? DialogTheme.accent : DialogTheme.fg
                    font.family: DialogTheme.font
                    font.pixelSize: DialogTheme.fontSize
                    renderType: Text.NativeRendering
                }
            }
        }
    }
    Text {
        x: 2 * panel.gap
        y: panel.borderV + panel.perColumn * DialogTheme.rowHeight
        height: DialogTheme.rowHeight
        verticalAlignment: Text.AlignVCenter
        text: panel.mod === "" ? "⇧ ⌃ more  Esc closes" : "⇧⌃"[panel.mod === "shift" ? 0 : 1] + " held"
        color: DialogTheme.muted
        font.family: DialogTheme.font
        font.pixelSize: DialogTheme.fontSize
        renderType: Text.NativeRendering
    }
}
