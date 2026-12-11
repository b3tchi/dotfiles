import Quickshell
import Quickshell.Io
import QtQuick
import "ShellLine.js" as ShellLine

// Completion rows for a shell command line (ft020 / sp049).
//   first token  -> $PATH executables starting with the token (scanned once)
//   later tokens -> `carapace <cmd> export <cmd> <args...> <cur>`, only when
//                   <cmd> is in `carapace --list` (read once)
// All spawns are argv arrays. Responses carry a sequence number; anything
// older than the latest request is dropped. Errors -> rows = [], one warn.
Item {
    id: root

    property string line: ""
    property int cursor: 0
    property int debounce: 80
    property string carapaceBin: "carapace"   // override only for tests
    readonly property var rows: _rows
    readonly property int maxRows: 200

    property var _rows: []
    property var _nospace: ""
    property var _ctx: ShellLine.context("", 0)
    property int _seq: 0
    property var _pathNames: []
    property var _pathBuf: []
    property bool _pathReady: false
    property var _known: ({})
    property bool _listReady: false

    function apply(row) {
        var ctx = ShellLine.context(root.line, root.cursor)
        return ShellLine.apply(root.line, root.cursor, ctx, row.value, root._nospace)
    }

    onLineChanged: debounceTimer.restart()
    onCursorChanged: debounceTimer.restart()

    Timer {
        id: debounceTimer
        interval: root.debounce
        onTriggered: root._request()
    }

    // Same scan as the mod+d launcher (Overlay.qml pathScanner).
    Process {
        running: true
        command: ["sh", "-c",
            "echo $PATH | tr ':' '\\n' | xargs -I{} find -L {} -maxdepth 1 -executable -type f 2>/dev/null | sed 's|.*/||' | sort -u"]
        stdout: SplitParser {
            onRead: data => {
                var t = data.trim()
                if (t !== "") root._pathBuf.push(t)
            }
        }
        onExited: {
            root._pathNames = root._pathBuf
            root._pathBuf = []
            root._pathReady = true
            root._request()
        }
    }

    Process {
        id: lister
        running: true
        command: [root.carapaceBin, "--list"]
        stdout: StdioCollector {}
        // A missing binary never emits exited: running just drops to false.
        onRunningChanged: if (!running && !root._listReady) root._listDone(-1)
        onExited: (code, status) => root._listDone(code)
    }

    function _listDone(code) {
        if (_listReady) return
        {
            var known = {}
            if (code === 0) {
                try {
                    var o = JSON.parse(lister.stdout.text)
                    for (var k in o) known[k] = true
                } catch (e) {
                    console.warn("CarapaceSource: bad --list output: " + e)
                }
            }
            _known = known
            _listReady = true
            _request()
        }
    }

    Component {
        id: reqComp
        Process {
            id: p
            property int seq: 0
            property bool outDone: false
            property bool exitDone: false
            property int exitCode: -1
            running: true
            stdout: StdioCollector {
                onStreamFinished: { p.outDone = true; p.finish() }
            }
            onExited: (code, status) => { p.exitCode = code; p.exitDone = true; p.finish() }
            function finish() {
                if (!outDone || !exitDone) return
                root._reply(seq, exitCode, stdout.text)
                p.destroy()
            }
        }
    }

    function _request() {
        if (!_pathReady || !_listReady) return
        var ctx = ShellLine.context(line, cursor)
        _ctx = ctx
        var seq = ++_seq
        if (ctx.cmd === "") {
            var out = []
            for (var i = 0; i < _pathNames.length && out.length < maxRows; i++) {
                var n = _pathNames[i]
                if (n.indexOf(ctx.cur) === 0) out.push({ value: n, description: "", display: n })
            }
            _nospace = ""
            _rows = out
            return
        }
        if (!_known[ctx.cmd]) {
            _rows = []
            return
        }
        var argv = [carapaceBin, ctx.cmd, "export", ctx.cmd].concat(ctx.args).concat([ctx.cur])
        reqComp.createObject(root, { seq: seq, command: argv })
    }

    function _reply(seq, code, text) {
        if (seq !== _seq) return
        if (code !== 0) {
            console.warn("CarapaceSource: carapace exited " + code)
            _rows = []
            return
        }
        var j
        try { j = JSON.parse(text) } catch (e) {
            console.warn("CarapaceSource: invalid JSON from carapace: " + e)
            _rows = []
            return
        }
        var vals = (j && j.values) ? j.values : []
        var out = []
        for (var i = 0; i < vals.length && out.length < maxRows; i++) {
            var v = vals[i]
            if (!v || typeof v.value !== "string") continue
            out.push({ value: v.value, description: v.description || "", display: v.display || v.value })
        }
        _nospace = (j && typeof j.nospace === "string") ? j.nospace : ""
        _rows = out
    }
}
