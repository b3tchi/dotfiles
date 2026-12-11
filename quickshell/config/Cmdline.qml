// Cmdline.qml — the carapace command dialog (sp049 task 8, dotfiles-nb9s.8;
// [[ft021]] cmdline-dialog).
//
// A keyboard-driven command line: the output of a pinned tmux session
// `cmdline` (one long-lived nushell, created by `qs-cmdline.sh session`)
// mirrored above a single input line with carapace argument completion
// ([[ft020]] CarapaceSource). Commands run with full shell state that
// outlives the dialog; `tmux attach -t cmdline` shows the same session.
//
// Hosted in the MAIN quickshell instance beside ClipHistory (shell.qml), so
// `qs-cmdline.sh toggle` finds exactly one dialog per session. Window title
// `qs-cmdline` (task .10 adds the hotkey + window rules).
//
// ALL tmux traffic goes through qs-cmdline.sh ([[adr0043]] carve-out); this
// file never calls tmux. Every Process here is an ARGV ARRAY — the typed line
// reaches qs-cmdline.sh on STDIN only, never a shell string. The input line
// is never logged.
//
// Polling: `qs-cmdline.sh capture` every 150 ms ONLY while the window is
// visible; the Timer is stopped on hide (no polling while hidden).
//
// Keys (Combo submitMode): Enter -> send; Tab -> complete; Up/Down walk the
// dialog history when there are no completion rows (else Combo navigates the
// rows); Ctrl+C -> interrupt; Esc -> hide.
//
// Env knobs (all optional; tests set them):
//   QS_CMDLINE_SH   path to qs-cmdline.sh (default ~/.dotfiles/quickshell/qs-cmdline.sh)
//   QS_CMDLINE_TMUX read by qs-cmdline.sh itself (inherited by the children)
//   XDG_RUNTIME_DIR owner pid file: $XDG_RUNTIME_DIR/qs-cmdline/owner (dir 0700)
//   XDG_STATE_HOME  history: $XDG_STATE_HOME/quickshell/cmdline-history
//
// Test: quickshell/test-cmdline.sh (DIALOG section; Xvfb + xdotool + a
// private tmux socket).
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Window
import "Common"
import "Common/Sgr.js" as Sgr

Scope {
    id: root

    readonly property string cmdSh:
        Quickshell.env("QS_CMDLINE_SH") ?? (Quickshell.env("HOME") + "/.dotfiles/quickshell/qs-cmdline.sh")
    readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") ?? ""
    readonly property string historyPath:
        (Quickshell.env("XDG_STATE_HOME") ?? (Quickshell.env("HOME") + "/.local/state"))
        + "/quickshell/cmdline-history"
    readonly property int historyCap: 500

    // Plain read-outs for tests / task .9 (never the typed line in a log).
    readonly property bool shown: win.visible
    readonly property string outputHtml: _outputHtml
    readonly property string inputText: combo.search
    property string status: ""

    property string _outputHtml: ""
    property string _lastRaw: ""

    // ── history (oldest first; walk index counts back from the newest) ──
    property var history: []
    property int _histPos: -1        // -1 = not walking
    property string _draft: ""

    function _pushHistory(line) {
        if (line === "") return
        var h = root.history
        if (h.length > 0 && h[h.length - 1] === line) return
        h = h.concat([line])
        if (h.length > root.historyCap) h = h.slice(h.length - root.historyCap)
        root.history = h
        _saveHistory()
    }

    property var _histBuf: []
    Process {
        running: true
        command: ["cat", root.historyPath]
        stdout: SplitParser {
            onRead: data => { if (data !== "") root._histBuf.push(data) }
        }
        onExited: {
            var b = root._histBuf
            root._histBuf = []
            // lines typed before the load finished stay newest
            root.history = b.concat(root.history).slice(-root.historyCap)
        }
    }

    // Fixed writer script; path and content are positional args.
    Process {
        id: histWriter
        running: false
    }
    function _saveHistory() {
        var body = root.history.join("\n") + "\n"
        if (body.length > 100000) return   // keep under the argv limit
        histWriter.command = ["sh", "-c",
            'mkdir -p "$(dirname "$1")" && printf "%s" "$2" > "$1"',
            "sh", root.historyPath, body]
        histWriter.running = true
    }

    function _walkHistory(dir) {
        var n = root.history.length
        if (n === 0) return
        if (dir < 0) {                       // Up: older
            if (_histPos === -1) _draft = combo.search
            _histPos = Math.min(n - 1, _histPos + 1)
        } else {                             // Down: newer
            if (_histPos === -1) return
            _histPos -= 1
        }
        root._walkText = _histPos === -1 ? _draft : root.history[n - 1 - _histPos]
        combo.setText(root._walkText)
    }

    // Typing (anything but our own setText) ends a walk.
    property string _walkText: ""
    Connections {
        target: combo
        function onSearchChanged() {
            if (root._histPos !== -1 && combo.search !== root._walkText) root._histPos = -1
        }
    }

    // ── backend (argv only) ──
    Process {
        id: sessionProc
        running: false
        command: ["sh", root.cmdSh, "session"]
        onExited: (code, st) => {
            if (code !== 0) root.status = "tmux session unavailable (exit " + code + ")"
            else if (win.visible) root._capture()
        }
    }

    Process {
        id: ownerProc
        running: false
    }
    function _writeOwner() {
        if (root.runDir === "") return
        ownerProc.command = ["sh", "-c",
            'umask 077; mkdir -p "$1" && chmod 700 "$1" && printf "%s\\n" "$2" > "$1/owner"',
            "sh", root.runDir + "/qs-cmdline", String(Quickshell.processId)]
        ownerProc.running = true
    }

    Process {
        id: captureProc
        property bool outDone: false
        property bool exitDone: false
        property int code: 0
        running: false
        command: ["sh", root.cmdSh, "capture"]
        stdout: StdioCollector {
            onStreamFinished: { captureProc.outDone = true; captureProc._finish() }
        }
        onExited: (c, st) => { captureProc.code = c; captureProc.exitDone = true; captureProc._finish() }
        function _finish() {
            if (!outDone || !exitDone) return
            root._captured(code, stdout.text)
        }
    }

    function _capture() {
        if (captureProc.running || sessionProc.running) return
        captureProc.outDone = false
        captureProc.exitDone = false
        captureProc.running = true
    }

    function _captured(code, text) {
        if (code !== 0) {
            // keep the last output; one line says why
            root.status = "capture failed (exit " + code + ")"
            return
        }
        root.status = ""
        var raw = text.replace(/\s+$/, "")      // drop the blank pane tail
        if (raw === root._lastRaw) return
        root._lastRaw = raw
        root._outputHtml = Sgr.toHtml(raw, DialogTheme.ansi)
    }

    Timer {
        interval: 150
        repeat: true
        running: win.visible
        onTriggered: root._capture()
    }

    // `qs-cmdline.sh send`: the line goes in on stdin. One Process per send so
    // quick successive Enters never share a pipe.
    Component {
        id: sendComp
        Process {
            id: sp
            property string line: ""
            running: true
            stdinEnabled: true
            command: ["sh", root.cmdSh, "send"]
            onStarted: { sp.write(sp.line + "\n") }
            onExited: (code, st) => {
                if (code !== 0) root.status = "send failed (exit " + code + ")"
                sp.destroy()
            }
        }
    }

    Process {
        id: intProc
        running: false
        command: ["sh", root.cmdSh, "interrupt"]
        onExited: (code, st) => { if (code !== 0) root.status = "interrupt failed (exit " + code + ")" }
    }

    // ── actions ──
    function show() {
        if (win.visible) return
        root.status = ""
        root._histPos = -1
        win.visible = true
        combo.forceFocus()
        root._writeOwner()
        if (!sessionProc.running) sessionProc.running = true
    }

    function hide() { win.visible = false }

    function toggle() { if (win.visible) hide(); else show() }

    function submitLine(text) {
        // Seam for task .9 (masked askpass): a masked line is a secret and
        // never goes to history or `send`.
        if (!combo.masked) {
            root._pushHistory(text)
            sendComp.createObject(root, { line: text })
        }
        root._histPos = -1
        combo.setText("")
    }

    function _key(event) {
        var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        if (ctrl && event.key === Qt.Key_C) {
            intProc.running = true
            return true
        }
        // History walks when there is nothing to complete: empty input, no
        // rows, or a walk already in progress (a recalled line may itself
        // match completion rows; Up/Down must keep walking, not switch).
        var noRows = combo.search === "" || carapace.rows.length === 0 || root._histPos !== -1
        if (noRows && event.key === Qt.Key_Up) { _walkHistory(-1); return true }
        if (noRows && event.key === Qt.Key_Down) { _walkHistory(1); return true }
        return false
    }

    // ── IPC (qs-cmdline.sh toggle) ──
    IpcHandler {
        target: "cmdline"
        function toggle(): void { root.toggle() }
        // task .9 adds: function askpass(prompt: string, fifo: string): void
    }

    CarapaceSource {
        id: carapace
        line: combo.search
        cursor: combo.cursorPosition
    }

    // ── window ──
    Window {
        id: win
        visible: false
        title: "qs-cmdline"
        width: combo.implicitWidth
        height: outputArea.height + combo.implicitHeight + (root.status === "" ? 0 : 26)
        flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
        color: DialogTheme.bodyBg

        Rectangle {
            anchors.fill: parent
            color: DialogTheme.bodyBg
            z: -1
        }

        Column {
            anchors.fill: parent

            Flickable {
                id: outputArea
                width: parent.width
                height: DialogTheme.maxRows * DialogTheme.rowHeight * 2
                clip: true
                contentWidth: width
                contentHeight: outText.height
                boundsBehavior: Flickable.StopAtBounds
                onContentHeightChanged: contentY = Math.max(0, contentHeight - height)

                Text {
                    id: outText
                    x: DialogTheme.textLeftMargin
                    width: outputArea.width - 2 * DialogTheme.textLeftMargin
                    text: root._outputHtml
                    textFormat: Text.RichText
                    wrapMode: Text.WrapAnywhere
                    color: DialogTheme.fg
                    font.family: DialogTheme.font
                    font.pixelSize: DialogTheme.fontSize
                    renderType: Text.NativeRendering
                }
            }

            Rectangle {
                width: parent.width
                height: 26
                color: "#3B1F1F"
                visible: root.status !== ""
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.leftMargin: DialogTheme.textLeftMargin
                    anchors.right: parent.right
                    anchors.rightMargin: DialogTheme.textLeftMargin
                    text: root.status
                    elide: Text.ElideRight
                    color: "#E8A0A0"
                    font.family: DialogTheme.font
                    font.pixelSize: DialogTheme.fontSize - 2
                    renderType: Text.NativeRendering
                }
            }

            Combo {
                id: combo
                width: parent.width
                height: combo.implicitHeight
                // Clamp to the screen (dotfiles-sve8): the 960 px default
                // overflows narrow logical screens (phone / tablet).
                comboWidth: Math.min(DialogTheme.width * 2,
                                     (win.screen ? win.screen.width : DialogTheme.width * 2) - 32)
                submitMode: true
                filterMode: "external"
                // empty input offers nothing (else: every executable on PATH)
                model: combo.search === "" ? [] : carapace.rows
                placeholder: "command"
                keyFilter: root._key

                delegate: Component {
                    Rectangle {
                        anchors.fill: parent
                        color: isSelected ? DialogTheme.inputBg : "transparent"

                        Rectangle {
                            visible: isSelected
                            width: 4; height: parent.height
                            color: DialogTheme.accent
                        }
                        Text {
                            id: dispLabel
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: DialogTheme.textLeftMargin
                            text: row.display
                            color: DialogTheme.fg
                            font.family: DialogTheme.font
                            font.pixelSize: DialogTheme.fontSize
                            font.bold: isSelected
                            renderType: Text.NativeRendering
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: dispLabel.right
                            anchors.leftMargin: DialogTheme.pad * 2
                            anchors.right: parent.right
                            anchors.rightMargin: DialogTheme.textLeftMargin
                            text: row.description
                            elide: Text.ElideRight
                            color: DialogTheme.muted
                            font.family: DialogTheme.font
                            font.pixelSize: DialogTheme.fontSize
                            renderType: Text.NativeRendering
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: { combo.setIndex(index); root._complete(row) }
                        }
                    }
                }

                onSubmit: text => root.submitLine(text)
                onComplete: row => root._complete(row)
                onCancel: () => root.hide()
            }
        }
    }

    function _complete(row) {
        var r = carapace.apply(row)
        combo.setText(r.line)
    }
}
