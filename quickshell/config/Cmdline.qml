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
// Output area: ONLY the last command's output. init.nu makes the pane's
// nushell print begin/end marker lines; Common/OutBlock.js cuts the capture
// between them (live tail while the command runs). No markers at all (init.nu
// not loaded, a TUI program) = the raw pane. On submit a FINISHED block's
// output is cleared at once and stays blank until the new block's begin
// marker shows; a still-running block (a reply to `input`, `rm -i`) keeps
// its output.
//
// Polling: `qs-cmdline.sh capture` every 150 ms ONLY while the window is
// visible; the Timer is stopped on hide (no polling while hidden).
//
// Keys (Combo submitMode): Enter -> send; Tab -> complete; Up/Down walk the
// dialog history when there are no completion rows (else Combo navigates the
// rows); Ctrl+C -> interrupt; Ctrl+T -> continue in terminal; Esc -> hide.
// While a command runs the line is a reply to it (inputMode, sp052): see
// "input mode" below.
//
// Env knobs (all optional; tests set them):
//   QS_CMDLINE_SH   path to qs-cmdline.sh (default ~/.dotfiles/quickshell/qs-cmdline.sh)
//   QS_CMDLINE_TMUX read by qs-cmdline.sh itself (inherited by the children)
//   XDG_RUNTIME_DIR owner pid file: $XDG_RUNTIME_DIR/qs-cmdline/owner (dir 0700)
//   XDG_STATE_HOME  history: $XDG_STATE_HOME/quickshell/cmdline-history,
//                   replies: cmdline-replies beside it (0600)
//
// Test: quickshell/test-cmdline.sh (DIALOG section; Xvfb + xdotool + a
// private tmux socket).
import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Window
import "Common"
import "Common/Sgr.js" as Sgr
import "Common/OutBlock.js" as OutBlock
import "Common/ReplyHistory.js" as ReplyHistory

Scope {
    id: root

    property int maxCols: 60     // widest output line, in characters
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
    // task .9 read-outs (never the secret): masked mode, prompt, error line
    readonly property bool masked: combo.masked
    // real laid-out line height of the output (rich text adds leading, so
    // FontMetrics.lineSpacing is not it): content height / line count
    readonly property real outLineH: outText.lineCount > 0
        ? outText.contentHeight / outText.lineCount : outFm.height
    readonly property string placeholderText: combo.placeholder
    readonly property string statusText:
        root.status !== "" ? root.status : (root._askErr !== "" ? root._askErr
            : root._replyErr !== "" ? root._replyErr : root._termErr)
    // "exit N <run time>" of the last finished command ("exit 0 302ms"): on a
    // line of its own at the bottom of the output, above the input (not the
    // status row); red when N != 0, else dark gray. "" while it runs.
    property string _exitText: ""
    property bool _exitFailed: false
    property string _askErr: ""        // survives capture ticks (they reset `status`)
    property string _termErr: ""       // "no terminal" etc.; survives capture ticks
    property string _askFifo: ""       // FIFO of the pending askpass; "" = none
    property string _askPrompt: ""     // its placeholder ("Password: (sudo ls)")
    property string _lastSent: ""      // last COMMAND sent (shown in the prompt); "" = not ours
    property string _replyErr: ""      // "command finished, reply not sent"; survives capture ticks

    property bool blockRunning: false  // the shown block has no end marker yet
    property string _blockId: ""       // id of the block shown ("" = raw pane / none)
    property string _exitAckId: ""     // block whose exit status was dismissed by a hide
    property string _staleId: ""       // block id that was current at submit; hidden
    property string _outputHtml: ""
    property string _lastRaw: ""

    // ── history (oldest first; walk index counts back from the newest) ──
    property var history: []

    // ── Ctrl+R: fuzzy search over the history (as the mod+d launcher) ──
    // Each distinct command, ranked like the launcher (Overlay.qml): with a
    // query, Fuzzy.fzf score + a capped frecency boost (<= 24, about 1.5
    // matched chars, so a clearly better match still wins), then the newer;
    // with none, the most frecent first, then the newer. Frecency: each use
    // counts 4 (among the newest 20 commands), 2 (100), 1 (300), else 0.5:
    // the history has no times, so recency is its place from the newest.
    property bool histSearch: true       // the dropdown's default (Ctrl+R: completions)
    // the found history command into the input, to edit, and the dropdown
    // to the completions (Tab, a tap)
    function _pickHistory(row) {
        root.histSearch = false
        combo.setText(row.display)
    }
    readonly property var histFrecency: {
        var h = root.history, n = h.length, fr = Object.create(null), order = []
        for (var i = n - 1; i >= 0; i--) {
            var k = n - 1 - i, line = h[i].trim()   // (older entries kept a trailing space)
            if (line === "") continue
            if (!(line in fr)) { fr[line] = 0; order.push(line) }   // order: newest first
            fr[line] += k < 20 ? 4 : k < 100 ? 2 : k < 300 ? 1 : 0.5
        }
        return { fr: fr, order: order }
    }
    readonly property var histFiltered: {
        if (!root.histSearch) return []
        var q = combo.search, fr = root.histFrecency.fr, order = root.histFrecency.order, out = []
        for (var i = 0; i < order.length; i++) {
            var name = order[i], m = Fuzzy.fzf(name, q)
            if (!m.matched) continue
            out.push({ display: name, description: "", indices: m.indices, f: fr[name], rank: i,
                       score: q ? m.score + Math.min(Math.round(fr[name] * 3), 24) : 0 })
        }
        out.sort(function (a, b) {
            if (q && b.score !== a.score) return b.score - a.score
            if (!q && b.f !== a.f) return b.f - a.f
            return a.rank - b.rank
        })
        return out
    }
    property int _histPos: -1        // -1 = not walking
    property string _draft: ""

    function _pushHistory(line) {
        line = line.trim()   // "x" and "x " (a completion's trailing space) are one command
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
        if (n === 0 || combo.masked) return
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

    // ── input mode (sp052) ──
    // command  nothing runs: the line is a command (history / completions)
    // reply    a command runs: the line answers it. Offers only past replies to
    //          the same command; Enter sends what is typed, Tab / a tap fills in
    // secret   it asks for a password: masked, nothing offered, nothing stored
    // `qs-cmdline.sh state` decides (_paneState); an unfinished block counts as
    // running before the first answer is in.
    property string _paneState: "idle"
    readonly property string inputMode: root._paneState === "secret" ? "secret"
        : (root._paneState === "reply" || root.blockRunning) ? "reply" : "command"
    onInputModeChanged: { root._histPos = -1; combo.setIndex(0); root._syncMask() }

    // Two masked prompts, told apart by askPending and never mixed up:
    //   askpass (ft022)  sudo -A asks over IPC; the answer goes to its FIFO
    //   terminal secret  the running command asks on its tty; the answer goes
    //                    to the pane. A running command otherwise: hide moves
    //                    it to the background, Ctrl+C interrupts it.
    // Askpass wins while it is pending. Text never outlives a mask change.
    readonly property bool askPending: root._askFifo !== ""
    function _syncMask() {
        var m = root.askPending || root.inputMode === "secret"
        if (combo.masked === m) return
        combo.wipe()
        combo.masked = m
    }

    // Asked after a submit, on open, when the capture changed, and on every
    // tick while not idle (a prompt can turn echo off without any output). An
    // idle dialog with unchanged output asks nothing.
    property bool _stateDue: false
    property int _stateGen: 0          // a hide makes an answer on its way stale
    Process {
        id: stateProc
        property int gen: 0
        running: false
        command: ["sh", root.cmdSh, "state"]
        stdout: StdioCollector {
            onStreamFinished: {
                var t = text.trim()
                if (stateProc.gen === root._stateGen && /^(idle|reply|secret)$/.test(t)) root._paneState = t
            }
        }
    }
    function _pollState() {
        if (stateProc.running || root._bgBusy) return
        if (root._paneState === "idle" && !root._stateDue) return
        root._stateDue = false
        stateProc.gen = root._stateGen
        stateProc.running = true
    }

    // ── past replies (Common/ReplyHistory.js), newest last, own file (0600) ──
    readonly property string repliesPath: root.historyPath.replace(/cmdline-history$/, "cmdline-replies")
    property var replies: []
    property string _cmdBlock: ""      // block id of _lastSent; "" = not seen yet
    readonly property string replyKey: ReplyHistory.key(root._lastSent)
    readonly property var replyRows: root.inputMode === "reply"
        ? ReplyHistory.forKey(root.replies, root.replyKey, combo.search, Fuzzy.fzf) : []
    Process {
        running: true
        command: ["cat", root.repliesPath]
        stdout: StdioCollector {
            onStreamFinished: root.replies = ReplyHistory.parse(text).concat(root.replies).slice(-root.historyCap)
        }
    }
    // the content goes in on stdin, never in an argv
    Process {
        id: replyWriter
        property bool again: false
        running: false
        stdinEnabled: true
        command: ["sh", "-c",
            'umask 077; mkdir -p "$(dirname "$1")" && cat > "$1.new" && mv -f "$1.new" "$1"', "sh", root.repliesPath]
        onStarted: { write(ReplyHistory.format(root.replies)); stdinEnabled = false }
        onExited: { stdinEnabled = true; if (again) { again = false; running = true } }
    }
    function _storeReply(key, text) {
        var next = ReplyHistory.add(root.replies, key, text, root.historyCap)
        if (next === root.replies) return
        root.replies = next
        if (replyWriter.running) replyWriter.again = true
        else replyWriter.running = true
    }

    // `qs-cmdline.sh reply`: the text goes in on stdin; the verb prints what
    // the pane was doing when it was delivered, and only "reply" may be stored.
    Component {
        id: replyComp
        Process {
            id: rp
            property string line: ""
            property string key: ""
            property bool hidden: false      // typed at a password prompt
            property int code: -1
            property bool exitDone: false
            property bool outDone: false
            running: true
            stdinEnabled: true
            command: ["timeout", "5", "sh", root.cmdSh, "reply"]   // never holds _afterReply for good
            stdout: StdioCollector { onStreamFinished: { rp.outDone = true; rp._finish() } }
            onStarted: { rp.write(rp.line + "\n") }
            onExited: (c, st) => { rp.code = c; rp.exitDone = true; rp._finish() }
            function _finish() {
                if (!exitDone || !outDone) return
                root._replied(code === 0 ? stdout.text.trim() : "", line, key, hidden)
                line = ""
                rp.destroy()
            }
        }
    }
    // A reply on its way goes to whatever cmdline:0.0 runs when it lands. What
    // ends or swaps that command (Ctrl+C, background, terminal) waits for it:
    // else a password meets the shell's prompt and runs as a command.
    property int _replyBusy: 0
    property var _waiting: []
    function _afterReply(fn) {
        if (root._replyBusy === 0) fn()
        else root._waiting = root._waiting.concat([fn])
    }
    function _replied(state, text, key, hidden) {
        root._replyBusy--
        if (root._replyBusy === 0) {
            var w = root._waiting
            root._waiting = []
            for (var i = 0; i < w.length; i++) w[i]()
        }
        root._stateDue = true
        if (state === "reply" && !hidden) root._storeReply(key, text)
        if (state === "reply" || state === "secret") return
        if (state === "idle") root._paneState = "idle"
        if (!win.visible) return
        root._replyErr = state === "idle" ? "command finished, reply not sent" : "reply not sent"
        // give the text back to edit or run, unless it was a secret
        if (!hidden && !combo.masked && combo.search === "") combo.setText(text)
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
        if (captureProc.running || sessionProc.running || root._bgBusy) return
        captureProc.outDone = false
        captureProc.exitDone = false
        captureProc.running = true
    }

    function _captured(code, text) {
        // a capture taken before a `background` swap shows the old pane
        if (root._bgBusy) return
        if (code !== 0) {
            // keep the last output; one line says why
            root.status = "capture failed (exit " + code + ")"
            return
        }
        root.status = ""
        var raw = text.replace(/\s+$/, "")      // drop the blank pane tail
        if (raw === root._lastRaw) return
        root._lastRaw = raw
        root._stateDue = true
        var r = OutBlock.extract(raw)
        if (r.mode === "block") {
            if (r.id === root._staleId) return      // still the pre-submit command
            root._staleId = ""
            // the first new block after a submit is that command's; any other
            // was typed in an attached terminal: not ours, no replies for it
            if (root._cmdBlock === "" && r.id !== root._blockId) root._cmdBlock = r.id
            else if (root._cmdBlock !== r.id) root._lastSent = ""
            root._blockId = r.id
            root.blockRunning = r.running
            root._exitText = (!r.running && r.exit !== null && r.id !== root._exitAckId)
                ? "exit " + r.exit + (r.ms !== null ? " " + OutBlock.fmtDuration(r.ms) : "") : ""
            root._exitFailed = r.exit !== null && r.exit !== 0
            root._outputHtml = Sgr.toHtml(r.body, DialogTheme.ansi)
        } else {
            root._blockId = ""
            root.blockRunning = false
            root._exitText = ""
            root._outputHtml = Sgr.toHtml(r.body, DialogTheme.ansi)
        }
    }

    Timer {
        interval: 150
        repeat: true
        running: win.visible
        onTriggered: { root._capture(); root._pollState() }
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
                root._stateDue = true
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

    // sp051 task 3: continue in terminal (⤢ button, Ctrl+T)
    Process {
        id: termProc
        running: false
        command: ["sh", root.cmdSh, "terminal"]
        stderr: StdioCollector { id: termErr }
        onExited: (code, st) => {
            if (code === 0) root.hide()
            else root._termErr = (termErr.text.trim().split("\n")[0] || "terminal failed (exit " + code + ")")
        }
    }
    function _continueInTerminal() {
        if (root.askPending || termProc.running) return
        root._termErr = ""
        root._afterReply(function () { termProc.running = true })
    }

    // ── actions ──
    // The output area (and the panel above the input row) stays hidden from
    // open until the first real command is submitted in this opening.
    property bool outputShown: false

    function show() {
        if (win.visible) return
        win._wasActive = false
        root.outputShown = false
        root.status = ""
        root._termErr = ""
        root._histPos = -1
        root.histSearch = true
        root._stateDue = true
        win._fitScreen()
        win._settled = !Kwi3Grid.active || win._knownAreaH() > 0
        if (!win._settled) _settleTimer.restart()
        win.visible = true
        combo.forceFocus()
        root._writeOwner()
        if (!sessionProc.running) sessionProc.running = true
    }

    // `qs-cmdline.sh background` (sp051): moves a still-running command out of
    // cmdline:0.0 into window job-N; a fresh shell takes its place. The job
    // is never signalled; this file still never targets anything but 0.0.
    property bool _bgWaits: false      // wanted, but a reply is on its way
    readonly property bool _bgBusy: bgProc.running || root._bgWaits
    Process {
        id: bgProc
        running: false
        command: ["sh", root.cmdSh, "background"]
        onExited: (code, st) => { if (code !== 0) root.status = "background failed (exit " + code + ")" }
    }

    // hide while askpass is pending counts as Esc: sudo gets an empty answer (= failure).
    // Every hide path (Esc, tap outside, focus loss, toggle) comes here. A
    // command still running when the dialog hides keeps running in the
    // background (sp051), also one asking for a password on its terminal; with
    // askpass pending it is cancelled as before (no job).
    function hide() {
        var bg = root.blockRunning && !root.askPending
        win.visible = false
        root.outputShown = false
        // Hiding dismisses the last command's error status (user 2026-12-12):
        // remember the block so the next capture tick doesn't bring it back.
        root._exitAckId = root._blockId
        root._exitText = ""
        root._askErr = ""
        root._replyErr = ""
        root._paneState = "idle"          // asked again on the next open
        root._stateGen++
        if (bg) {
            root._lastSent = ""
            root._cmdBlock = ""
            root._bgWaits = true
            root._afterReply(function () { root._bgWaits = false; bgProc.running = true })
            // the block now belongs to the job: the dialog starts clean
            root.blockRunning = false
            root._blockId = ""
            root._staleId = ""
            root._lastRaw = ""
            root._outputHtml = ""
        }
        root._answer("")
    }

    function toggle() { if (win.visible) hide(); else show() }

    // Window activation feed (win.onActiveChanged; tests call it directly,
    // since Xvfb without a window manager never marks a window active).
    function _focusChanged(active) {
        if (active) { win._wasActive = true; _blurHide.stop() }
        else if (win._wasActive && win.visible) {
            // just re-placed: the WM handing focus back to a tile after the
            // output change is not the user leaving; ask for focus back
            if (Date.now() - win._replacedAt < 1500) { win.requestActivate(); return }
            _blurHide.restart()
        }
    }
    // Focus loss hides after a beat, not at once (user 2026-12-13): a
    // rotation deactivates the window BEFORE the new screen size arrives
    // (ScreenSize, which re-places the dialog: ReplaceOnScreenChange), so an
    // instant hide closed the dialog on every rotation. Re-activation or a
    // re-place inside the beat cancels it.
    Timer {
        id: _blurHide
        interval: 500
        onTriggered: if (win._wasActive && win.visible) root.hide()
    }

    function submitLine(text) {
        // The askpass answer is a secret: it goes to its FIFO only, never to
        // history, the pane, a log or a status line.
        if (root.askPending) {
            root._answer(text)
            return
        }
        root._askErr = ""
        root._replyErr = ""
        if (root.inputMode !== "command") {
            // an answer to the running command: its output stays visible
            replyComp.createObject(root, { line: text, key: root.replyKey, hidden: combo.masked })
            root._replyBusy++
            if (text !== "") root.outputShown = true
            combo.wipe()
            return
        }
        root._pushHistory(text)
        if (text !== "") {          // an empty line runs nothing: keep the output
            root._lastSent = text
            root._cmdBlock = ""
            root.outputShown = true
            root._staleId = root._blockId
            root._lastRaw = ""
            root._outputHtml = ""
            root._exitText = ""
        }
        sendComp.createObject(root, { line: text })
        root._histPos = -1
        combo.setText("")
        root.histSearch = true      // the next line starts from the history again
    }

    // ── askpass (sp049 task 9, [[ft022]]) ──
    // The secret leaves this process only on the STDIN of a `cat` child:
    // never an argv, env var, log line or file. The writer OPENS first, then
    // checks that the open fd is a FIFO, then writes. A check-then-open
    // (`[ -p "$1" ] && cat > "$1"`) races askpass's timeout `rm -f`: the path
    // vanishes between check and open and `cat >` creates a regular file
    // holding the secret. Opening first closes that window: a vanished path
    // leaves at most an EMPTY regular file (askpass `rm -f`s its ask-<pid>
    // before mkfifo; the writer does not delete it, since that rm could race
    // a new FIFO of the same name), a regular file is refused untouched
    // (O_APPEND, no truncation), and an IPC caller cannot aim the secret at
    // any regular file. `timeout` bounds the open (no reader = it blocks).
    Component {
        id: secretComp
        Process {
            id: wp
            property string secret: ""
            property string fifo: ""
            running: true
            stdinEnabled: true
            command: ["timeout", "3", "sh", "-c",
                'exec 3>>"$1" || exit 1; [ -p /dev/fd/3 ] || exit 1; exec cat >&3',
                "sh", wp.fifo]
            onStarted: {
                wp.write(wp.secret)
                wp.secret = ""
                wp.stdinEnabled = false        // close stdin = EOF to cat
            }
            onExited: (code, st) => {
                wp.secret = ""
                if (code !== 0) root._askErr = "password prompt expired (answer not delivered)"
                wp.destroy()
            }
        }
    }

    // Deliver `text` to the pending askpass (if any), leave masked mode.
    function _answer(text) {
        if (root._askFifo === "") return
        var fifo = root._askFifo
        root._askFifo = ""
        if (text === "") {
            // Cancelled (Esc / tap outside / hide / focus loss): no warning
            // (user 2026-12-12). Hide sudo's failure output and dismiss this
            // command's "exit N"; the next command shows its own as usual.
            root._exitAckId = root._blockId
            root._exitText = ""
            root.outputShown = false
        }
        combo.wipe()
        root._syncMask()                 // stays masked over a terminal prompt
        root._histPos = -1
        secretComp.createObject(root, { fifo: fifo, secret: text })
    }

    function _askpass(prompt, fifo) {
        root._askErr = ""
        root._answer("")                 // a still-pending older request fails
        if (!win.visible) root.show()
        root._askFifo = fifo
        root._askPrompt = prompt + (root._lastSent !== "" ? " (" + root._lastSent + ")" : "")
        combo.wipe()                     // also what was typed at a terminal prompt
        root._syncMask()
        combo.forceFocus()
    }

    function _key(event) {
        var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        if (ctrl && event.key === Qt.Key_T) { root._continueInTerminal(); return true }
        if (ctrl && event.key === Qt.Key_C) {
            if (root.askPending) root._answer("")   // cancel the prompt only
            else root._afterReply(function () { intProc.running = true })
            return true
        }
        // The dropdown shows the history by default (fuzzy, the input is the
        // query); Ctrl+R switches to the completions (carapace) and back.
        // In the history the keys act on the found command, not the query:
        // Enter runs it, Tab puts it in the input and switches to the
        // completions (to edit it); Up/Down move in the list. No hints
        // before the first character: on an empty input (and while walking
        // with Up/Down) the keys walk the history line by line, as before.
        // While a command runs the line is a reply to it (inputMode): Enter
        // sends it as typed, Tab fills in the selected past reply, Up/Down
        // move in the list, Ctrl+R does nothing.
        if (ctrl && event.key === Qt.Key_R) {
            if (!combo.masked && root.inputMode === "command") { root.histSearch = !root.histSearch; combo.setIndex(0) }
            return true
        }
        if (root.inputMode !== "command" && !combo.masked) {
            if (event.key !== Qt.Key_Tab) return false
            var p = combo.filtered[combo.index]
            if (p) root._pickRow(p.row)
            return true
        }
        if (root.histSearch && !combo.masked && combo.search !== "" && root._histPos === -1) {
            var r = combo.filtered[combo.index]
            if (event.key === Qt.Key_Up || event.key === Qt.Key_Down) return false
            if (event.key === Qt.Key_Tab) { if (r) root._pickHistory(r.row); return true }
            if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && r) {
                root.submitLine(r.row.display); return true
            }
            return false
        }
        // masked: no history, no completion keys; Combo types the secret.
        if (combo.masked && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) return true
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
        function askpass(prompt: string, fifo: string): void { root._askpass(prompt, fifo) }
    }

    CarapaceSource {
        id: carapace
        // only a command completes: a reply or a secret spawns nothing
        readonly property bool on: !combo.masked && root.inputMode === "command"
        line: carapace.on ? combo.search : ""
        cursor: carapace.on ? combo.cursorPosition : 0
    }

    // ── X11 shape: only the panel is part of the window ──
    // Bare X11 without a compositor (WSL / xrdp run none on purpose,
    // i3/config.d/wsl.conf) draws the transparent full-screen window below as
    // solid black. qs-shape.py cuts its X bounding shape to panelRect, so the
    // desktop shows through around the panel; it leaves the window alone while
    // a compositor runs. Wayland (phone, tablet) composites: no helper there.
    // A click outside the panel then goes to the window behind it, never to
    // this one: the helper watches for it and prints `outside`.
    readonly property string shapePy:
        Quickshell.env("QS_SHAPE_PY") ?? (Quickshell.env("HOME") + "/.dotfiles/quickshell/qs-shape.py")
    readonly property string _shapeRect: Math.round(panelRect.x) + " " + Math.round(panelRect.y) + " "
        + Math.ceil(panelRect.width) + " " + Math.max(1, Math.ceil(panelRect.height))
    on_ShapeRectChanged: _pushShape()
    function _tapOutside() { if (root.askPending) root._answer(""); else root.hide() }
    function _pushShape() {
        if (shaper.running) shaper.write(root._shapeRect + "\n")
    }
    // Started from onCompleted, not a `running:` binding: a binding may start
    // the process before stdinEnabled is set, and a closed stdin is EOF - the
    // helper exits at once.
    Process {
        id: shaper
        command: ["python3", root.shapePy, "qs-cmdline"]
        stdinEnabled: true
        onStarted: root._pushShape()
        stdout: SplitParser {
            onRead: data => { if (data === "outside" && win.visible) root._tapOutside() }
        }
        onExited: (code, st) => console.warn("qs-cmdline: qs-shape.py exited " + code)
    }
    // also on every show: a helper that died comes back with the next open
    function _startShaper() { if (Qt.platform.pluginName === "xcb" && !shaper.running) shaper.running = true }
    Component.onCompleted: _startShaper()
    Connections {                               // a new map may be a new X window
        target: win
        function onVisibleChanged() { if (win.visible) { root._startShaper(); root._pushShape() } }
    }

    // ── kwi3 on KWin: titlebars out from under the panel ──
    // KWin draws kwi3's titlebars over every window, so kwi3 cuts them round a
    // float - but this window is the whole screen and see-through, so it is
    // told what the panel covers. A kwi3 without overlay.set answers an error.
    on_CoverChanged: Qt.callLater(root._pushCover)
    readonly property string _cover: win.visible && win._settled && Kwi3Client.available ? root._shapeRect : ""
    function _pushCover() {
        if (root._cover === "") return
        var r = root._cover.split(" ").map(Number)
        if (r[2] > 0 && r[3] > 0)
            Kwi3Client.call("overlay.set", { title: win.title,
                rects: [{ x: r[0], y: r[1], width: r[2], height: r[3] }] }, function () {})
    }

    // ── window ──
    // The window spans the whole screen (transparent); the visible panel is
    // drawn inside it. The input row sits on the grid row nearest the screen centre
    // (sp050: thumb reach + room for the keyboard-less layout), the output
    // block grows UP from it, the completion dropdown hangs DOWN from it.
    // A tap outside the panel acts like Esc (phone: no Esc key): it hides the
    // dialog, or with askpass pending cancels that prompt only. Taps on the
    // panel are swallowed by the panel's own MouseArea.
    Window {
        id: win
        visible: false
        title: "qs-cmdline"
        width: win.screen ? win.screen.width : combo.implicitWidth
        height: win.screen ? win.screen.height : 800
        // The window manager may resize the window (tile it), and Qt keeps that
        // size over hide and show: the bindings above only run again when the
        // screen changes. Set them anew on every show().
        function _fitScreen() {
            win.width = Qt.binding(function () { return win.screen ? win.screen.width : combo.implicitWidth })
            win.height = Qt.binding(function () {
                var a = win._knownAreaH()
                return a > 0 ? a : (win.screen ? win.screen.height : 800)
            })
        }
        // On kwi3 the window ends up the work area's height, not the screen's
        // (KWin keeps it off the bar). Asked for the screen, every open drew
        // the input on the screen's centre row and moved it a row when the
        // smaller height arrived. So the height kwi3 gave is remembered, per
        // screen, and asked for next time; until it is known (the first open
        // after a bar start) the content stays hidden while the size settles.
        property real _areaH: 0
        property string _areaKey: ""
        readonly property string _screenKey: win.screen
            ? win.screen.name + ":" + win.screen.width + "x" + win.screen.height : ""
        function _knownAreaH() {
            return Kwi3Grid.active && win._areaKey === win._screenKey ? win._areaH : 0
        }
        property bool _settled: true
        onHeightChanged: {
            if (win.visible && Kwi3Grid.active && win.screen && win.height > 0
                    && win.height < win.screen.height) {
                win._areaH = win.height
                win._areaKey = win._screenKey
                win._settled = true
            }
        }
        Timer { id: _settleTimer; interval: 250; onTriggered: win._settled = true }
        Binding { target: win.contentItem; property: "opacity"; value: win._settled ? 1 : 0 }
        flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
        color: "transparent"

        // Losing focus hides the dialog (user 2026-12-12), like a tap outside.
        // Only after the window was active once per show(): opening must not
        // hide itself before the compositor hands it focus.
        property bool _wasActive: false
        property real _replacedAt: 0             // ms; see _focusChanged
        onActiveChanged: root._focusChanged(win.active)
        ReplaceOnScreenChange {                 // rotation / scale change
            window: win
            // like show(): the old surface's late deactivation must not
            // count as focus loss and hide the remapped dialog
            onReplacing: { _blurHide.stop(); win._wasActive = false; win._replacedAt = Date.now() }
        }

        readonly property int topMargin: 16
        readonly property int statusH: 26
        // on the same grid cell as every other dialog's input (kwi3 places
        // this window exactly on the work area: kwi3/config.js)
        readonly property real inputY: DialogTheme.inputY(win.height)
        // whole lines only (user 2026-12-13: the view never cuts a line)
        readonly property real outputMaxH: root.outLineH > 0
            ? Math.floor(Math.max(0, (win.inputY - win.topMargin) / 2) / root.outLineH) * root.outLineH
            : Math.max(0, Math.floor((win.inputY - win.topMargin) / 2))
        // panel = input (Combo) + two input-row squares at its right: the
        // continue-in-terminal button (⤢) and the Tab button (⇥).
        // Wide panel, centred: 2 characters of the dialog font on each side
        // (user 2026-12-12; replaces "input at the other dialogs' x" and the
        // 960 px cap). Size first (whole grid cells), then centre it.
        // Capped at root.maxCols characters of output text plus its side padding
        // (user 2026-12-15); a narrower screen still gets the full width.
        readonly property int maxPanelW: Math.ceil(root.maxCols * outFm.averageCharacterWidth)
            + 2 * DialogTheme.textLeftMargin
        readonly property int sideMargin: Math.ceil(2 * outFm.averageCharacterWidth)
        readonly property int panelW: DialogTheme.wholeCellsW(Math.min(win.maxPanelW, win.width - 2 * win.sideMargin))
        readonly property int panelX: DialogTheme.panelX(win.width, win.panelW)

        MouseArea {                             // outside the panel = Esc
            anchors.fill: parent
            onClicked: root._tapOutside()
        }

        // the visible panel: output + input + dropdown (+ status line)
        Rectangle {
            id: panelRect
            x: win.panelX
            y: outputArea.y
            width: win.panelW
            height: statusBox.y + statusBox.height - outputArea.y
            color: DialogTheme.bodyBg
            MouseArea { anchors.fill: parent }  // taps on the panel never hide it
        }

        Flickable {
            id: outputArea
            x: win.panelX
            width: win.panelW
            // bottom-aligned: ends at the input row and grows up, capped at
            // half the space above the input (user 2026-12-12: long output
            // must not reach the top edge); longer output scrolls inside.
            visible: root.outputShown
            height: root.outputShown ? Math.min(outText.height + exitLine.height, win.outputMaxH) : 0
            y: win.inputY - height
            clip: true
            contentWidth: width
            contentHeight: outText.height + exitLine.height
            boundsBehavior: Flickable.StopAtBounds
            onContentHeightChanged: contentY = Math.max(0, contentHeight - height)
            onHeightChanged: contentY = Math.max(0, contentHeight - height)
            // A wheel or flick never rests mid-line (user 2026-12-13): once
            // the view settles, snap contentY to a line boundary.
            function snapToLine() {
                var lh = root.outLineH
                if (!(lh > 0)) return
                var maxY = Math.max(0, contentHeight - height)
                var y = Math.round(contentY / lh) * lh
                contentY = Math.min(maxY, Math.max(0, y))
            }
            onMovementEnded: snapToLine()
            onContentYChanged: if (!moving) snapTimer.restart()
            Timer { id: snapTimer; interval: 150; onTriggered: if (!outputArea.moving) outputArea.snapToLine() }

            // A read-only TextEdit, not a Text: same RichText layout, but it
            // answers positionToRectangle() (a RichText Text has no per-line
            // read-out), which the wrap probe below uses. It never takes
            // focus or selects: the Combo keeps the keyboard.
            TextEdit {
                id: outText
                x: DialogTheme.textLeftMargin
                width: outputArea.width - 2 * DialogTheme.textLeftMargin
                text: root._outputHtml
                textFormat: TextEdit.RichText
                wrapMode: TextEdit.Wrap
                readOnly: true
                selectByMouse: false
                activeFocusOnPress: false
                color: DialogTheme.fg
                font.family: DialogTheme.font
                font.pixelSize: DialogTheme.fontSize
                renderType: Text.NativeRendering
            }
            // the last command's "exit N <run time>" under its output, one
            // output line high (the line snap stays on line boundaries)
            Text {
                id: exitLine
                x: outText.x
                y: outText.height
                width: outText.width
                height: root._exitText === "" ? 0 : root.outLineH
                visible: root._exitText !== ""
                text: root._exitText
                textFormat: Text.PlainText
                verticalAlignment: Text.AlignVCenter
                color: root._exitFailed ? "#E8A0A0" : DialogTheme.ansi[8]   // red / dark gray (SGR 90)
                font: outText.font
                renderType: Text.NativeRendering
            }
        }
        FontMetrics { id: outFm; font: outText.font }

        Combo {
            id: combo
            x: win.panelX
            y: win.inputY
            height: combo.implicitHeight
            // The panel already fits the screen (2-character margins,
            // dotfiles-sve8). The ⤢ and ⇥ buttons take one input-row square
            // each at the right, so the TextInput (full Combo width) never
            // runs under them.
            comboWidth: win.panelW - 2 * DialogTheme.inputHeight
            // the dropdown keeps >= 3 rows on a short screen; results shrink
            maxVisibleRows: root.maxRowsFor(win.height)
            submitMode: true
            filterMode: "external"
            // empty input offers nothing (no hints before the first character;
            // completions: else every executable on PATH); the history by
            // default (fuzzy, histFiltered), Ctrl+R: the completions; none
            // while walking the history with Up/Down. Reply mode: the past
            // replies to this command, on an empty input too
            model: root.inputMode !== "command" && !combo.masked ? root.replyRows
                : (combo.masked || combo.search === "") ? [] : root.histSearch ? (root._histPos === -1 ? root.histFiltered : []) : carapace.rows
            // declarative only: an assignment elsewhere would break the
            // binding and freeze it (Ctrl+R then looks dead)
            placeholder: root._askFifo !== "" ? root._askPrompt
                : root.inputMode === "secret" ? "password" + (root._lastSent !== "" ? " (" + root._lastSent + ")" : "")
                : root.inputMode === "reply" ? "reply" : root.histSearch ? "history" : "command"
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
                        // history search: the matched letters highlighted
                        // (Fuzzy.highlight escapes the text); else plain, so
                        // a value like <b>x</b> shows literally
                        text: row.indices !== undefined ? Fuzzy.highlight(row.display, row.indices) : row.display
                        textFormat: row.indices !== undefined ? Text.RichText : Text.PlainText
                        color: DialogTheme.fg
                        font.family: DialogTheme.font
                        font.pixelSize: DialogTheme.fontSize
                        font.bold: isSelected
                        renderType: Text.NativeRendering
                        // The row's index as registered: by onDestruction the
                        // delegate's context is gone, `index` with it.
                        property int _regIdx: -1
                        function _reg() {
                            _regIdx = index
                            root._rowInfo[index] = { text: dispLabel.text, owner: dispLabel,
                                fmt: dispLabel.textFormat === Text.PlainText ? "plain" : "other" }
                        }
                        onTextChanged: _reg()
                        Component.onCompleted: _reg()
                        // only its own entry: a new row may already hold the index
                        Component.onDestruction: {
                            var r = root._rowInfo[_regIdx]
                            if (r && r.owner === dispLabel) delete root._rowInfo[_regIdx]
                        }
                    }
                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: dispLabel.right
                        anchors.leftMargin: DialogTheme.pad * 2
                        anchors.right: parent.right
                        anchors.rightMargin: DialogTheme.textLeftMargin
                        text: row.description
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                        color: DialogTheme.muted
                        font.family: DialogTheme.font
                        font.pixelSize: DialogTheme.fontSize
                        renderType: Text.NativeRendering
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: { combo.setIndex(index); root._pickRow(row) }
                    }
                }
            }

            onSubmit: text => root.submitLine(text)
            onComplete: row => root._complete(row)
            onCancel: () => { if (root.askPending) root._answer(""); else root.hide() }   // Esc with askpass pending cancels the prompt only
        }

        // ⤢ continue in terminal (sp051 task 3): between the input and ⇥,
        // same square; hidden while askpass is pending.
        Rectangle {
            id: termBtn
            width: DialogTheme.inputHeight
            height: DialogTheme.inputHeight
            x: combo.x + combo.width
            y: combo.y
            visible: !root.askPending
            color: DialogTheme.inputBg
            Text {
                anchors.centerIn: parent
                text: "⤢"
                color: DialogTheme.fg
                font.family: DialogTheme.font
                font.pixelSize: DialogTheme.fontSize
                renderType: Text.NativeRendering
            }
            MouseArea { anchors.fill: parent; onClicked: root._continueInTerminal() }
        }

        // Tab button beside the input row's right edge (one input-row square):
        // the same _pickRow(row) path as the Tab key (phone: no Tab key).
        // Hidden while masked.
        Rectangle {
            id: tabBtn
            width: DialogTheme.inputHeight
            height: DialogTheme.inputHeight
            x: termBtn.x + termBtn.width
            y: combo.y
            visible: !combo.masked
            color: DialogTheme.inputBg
            Text {
                anchors.centerIn: parent
                text: "⇥"
                color: DialogTheme.fg
                font.family: DialogTheme.font
                font.pixelSize: DialogTheme.fontSize
                renderType: Text.NativeRendering
            }
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    if (combo.index >= 0 && combo.index < combo.filtered.length)
                        root._pickRow(combo.filtered[combo.index].row)
                }
            }
        }

        Rectangle {
            id: statusBox
            x: win.panelX
            y: combo.y + combo.height
            width: win.panelW
            height: root.statusText === "" ? 0 : win.statusH
            color: "#3B1F1F"
            visible: root.statusText !== ""
            Text {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: DialogTheme.textLeftMargin
                anchors.right: parent.right
                anchors.rightMargin: DialogTheme.textLeftMargin
                text: root.statusText
                elide: Text.ElideRight
                color: "#E8A0A0"
                font.family: DialogTheme.font
                font.pixelSize: DialogTheme.fontSize - 2
                renderType: Text.NativeRendering
            }
        }
    }

    // ── layout probes for tests (window coords; never the typed line) ──
    property var _rowInfo: ({})
    readonly property int inputRowY: Math.round(combo.y)
    readonly property int inputRowH: DialogTheme.inputHeight
    readonly property string focusState: (win.active ? "A" : "a") + (win._wasActive ? "W" : "w")
    readonly property int resultsTop: Math.round(outputArea.y)
    readonly property bool outputVisible: outputArea.visible
    readonly property int panelTop: Math.round(panelRect.y)
    readonly property int resultsBottom: Math.round(outputArea.y + outputArea.height)
    readonly property int dropdownTop: Math.round(combo.y + DialogTheme.inputHeight)
    readonly property int screenH: win.screen ? win.screen.height : win.height
    readonly property int outTextBottom: Math.round(outputArea.y + outText.y + outText.height - outputArea.contentY)
    readonly property bool outAtEnd: outputArea.contentY + outputArea.height >= outputArea.contentHeight - 1
    readonly property string outWrapMode: outText.wrapMode === TextEdit.Wrap ? "Wrap"
        : outText.wrapMode === TextEdit.WrapAnywhere ? "WrapAnywhere" : "other" + outText.wrapMode
    readonly property int termBtnX: Math.round(termBtn.x)
    readonly property int termBtnY: Math.round(termBtn.y)
    readonly property int termBtnW: termBtn.width
    readonly property int termBtnH: termBtn.height
    readonly property bool termBtnVisible: termBtn.visible
    readonly property int tabBtnX: Math.round(tabBtn.x)
    readonly property int tabBtnY: Math.round(tabBtn.y)
    readonly property int tabBtnW: tabBtn.width
    readonly property int tabBtnH: tabBtn.height
    readonly property bool tabBtnVisible: tabBtn.visible
    readonly property int inputRight: Math.round(combo.x + combo.width)
    readonly property int panelRight: win.panelX + win.panelW
    readonly property real charW: outFm.averageCharacterWidth
    // output scroll read-out: "<contentY> <height> <lineH> <x> <y> <w>"
    readonly property string outScroll: [outputArea.contentY, outputArea.height,
        root.outLineH, outputArea.x, outputArea.y, outputArea.width].join(" ")
    readonly property int inputLeft: Math.round(combo.x)
    readonly property int statusTop: Math.round(statusBox.y)
    readonly property int statusH: Math.round(statusBox.height)
    // dropdown row budget for a window of height h: >= 3 rows always
    function maxRowsFor(h) {
        var inY = DialogTheme.inputY(h)
        return Math.max(3, Math.min(DialogTheme.maxRows,
            Math.floor((h - inY - DialogTheme.inputHeight - DialogTheme.pad - win.statusH)
                       / DialogTheme.rowHeight)))
    }
    // Wrap probe from the REAL layout of outText: "<lines> <splits>".
    // lines = distinct line tops holding a word; splits = words whose first
    // and last char sit on different lines although the word is narrower
    // than the text width (i.e. it would have fit on one line).
    function outWordSplits() {
        var t = outText.getText(0, outText.length)
        var re = /\S+/g, m, tops = {}, lines = 0, splits = 0
        while ((m = re.exec(t)) !== null) {
            var y0 = outText.positionToRectangle(m.index).y
            var y1 = outText.positionToRectangle(m.index + m[0].length - 1).y
            if (!tops[y0]) { tops[y0] = true; lines++ }
            if (!tops[y1]) { tops[y1] = true; lines++ }
            if (y0 !== y1 && outFm.advanceWidth(m[0]) <= outText.width) splits++
        }
        return lines + " " + splits
    }
    function rowCount() { return combo.filtered.length }   // rows listed now (tests)
    readonly property string exitLineText: root._exitText   // (tests)
    function rowText(i) { var r = root._rowInfo[i]; return r ? r.text : "" }
    function rowFormat(i) { var r = root._rowInfo[i]; return r ? r.fmt : "" }

    // a row goes into the input, never to the shell (Tab, ⇥, a tap)
    function _pickRow(row) {
        if (root.inputMode !== "command") combo.setText(row.display)
        else if (root.histSearch) root._pickHistory(row)
        else root._complete(row)
    }
    function _complete(row) {
        var r = carapace.apply(row)
        combo.setText(r.line)
    }
}
