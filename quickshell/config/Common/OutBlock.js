.pragma library

// Last-command output extraction for the Cmdline dialog (dotfiles-nb9s.11,
// sp049, [[ft021]]). Pure function, tested headless by test-cmdline-js.sh.
//
// cmdline/init.nu makes the pane's nushell print two marker lines around every
// command (pre_execution / pre_prompt hooks):
//     <MARK>QSB <id>        before the command's output   (id: unix ns)
//     <MARK>QSE <exit>      after it, before the next prompt
// MARK is U+F8FF (private use): tmux capture-pane strips control characters
// such as \u001e, but keeps this one. extract() cuts the capture down to the
// text between the LAST QSB line and the QSE that follows it (or the end of
// the capture while the command still runs). Everything before it - prompt
// lines, the echoed command line, earlier commands - never reaches the dialog.
//
// With no QSB marker at all (init.nu not sourced yet, a TUI program on the
// alternate screen, or the block scrolled out of the capture) mode is "raw"
// and the caller shows the whole pane.
//
// Marker detection is a substring search (not line-anchored) because the
// capture may carry an SGR reset before the marker and a command that prints
// no trailing newline puts QSE on its own output's line.

var MARK = ""
var BEGIN = MARK + "QSB "
var END = MARK + "QSE "

// trailing whitespace and bare SGR sequences carry no content
var TAIL = /(?:\s|\u001b\[[0-9;:]*m)+$/

function raw(text) {
    return { mode: "raw", id: "", body: text, running: false, exit: null }
}

// -> { mode: "raw"|"block", id, body (SGR text), running, exit (int|null) }
function extract(text) {
    var b = text.lastIndexOf(BEGIN)
    if (b < 0) return raw(text)
    var idStart = b + BEGIN.length
    var nl = text.indexOf("\n", idStart)
    if (nl < 0)                      // marker line still arriving
        return { mode: "block", id: text.slice(idStart).trim(), body: "", running: true, exit: null }
    var id = text.slice(idStart, nl).trim()
    var start = nl + 1
    var e = text.indexOf(END, start)
    var body, running, exit = null
    if (e >= 0) {
        body = text.slice(start, e)
        running = false
        var m = /^-?\d+/.exec(text.slice(e + END.length))
        exit = m ? parseInt(m[0], 10) : null
        if (exit === null) running = true     // "QSE " cut off mid-write
    } else {
        body = text.slice(start)
        running = true
    }
    // a half-written marker at the very end is not output
    var p = body.lastIndexOf(MARK)
    if (p >= 0 && body.indexOf("\n", p) < 0) body = body.slice(0, p)
    return { mode: "block", id: id, body: body.replace(TAIL, ""), running: running, exit: exit }
}
