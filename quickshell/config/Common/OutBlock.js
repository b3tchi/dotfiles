.pragma library

// Last-command output extraction for the Cmdline dialog (dotfiles-nb9s.11,
// sp049, [[ft021]]). Pure function, tested headless by test-cmdline-js.sh.
//
// cmdline/init.nu makes the pane's nushell print two marker lines around every
// command (pre_execution / pre_prompt hooks):
//     <MARK>QSB <id>        before the command's output   (id: [0-9a-z]+;
//                           base36 pid + ms now, unix ns digits in old sessions)
//     <MARK>QSE <id> <exit> <ms>
//                           after it, before the next prompt (same id as QSB);
//                           ms = run time, absent in older sessions
// A block closes only at the QSE with its own id; other QSE lines in the
// output (spoofs) are text. A capture with no id-bearing QSE (old session)
// accepts the legacy id-less "QSE <exit>".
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
var HAS_ID = new RegExp(END + "[0-9a-z]+ -?\\d")

// trailing whitespace and bare SGR sequences carry no content
var TAIL = /(?:\s|\u001b\[[0-9;:]*m)+$/

function raw(text) {
    return { mode: "raw", id: "", body: text, running: false, exit: null, ms: null }
}

// -> { mode: "raw"|"block", id, body (SGR text), running, exit (int|null),
//      ms (int|null: run time of a finished block, when its QSE carries it) }
function extract(text) {
    var b = text.lastIndexOf(BEGIN)
    if (b < 0) return raw(text)
    var idStart = b + BEGIN.length
    var nl = text.indexOf("\n", idStart)
    if (nl < 0)                      // marker line still arriving
        return { mode: "block", id: text.slice(idStart).trim(), body: "", running: true, exit: null, ms: null }
    var id = text.slice(idStart, nl).trim()
    var start = nl + 1
    // A block ends only at the QSE carrying its own id (QSE <id> <exit>).
    // Any other QSE inside the output (forged by the program, or another
    // id) is plain text. Legacy session (init.nu without ids): no
    // id-bearing QSE anywhere in the capture -> id-less "QSE <exit>" ends it.
    var legacy = !HAS_ID.test(text)
    var body, running = true, exit = null, ms = null
    var from = start
    var endAt = -1
    for (;;) {
        var e = text.indexOf(END, from)
        if (e < 0) break
        var tail = text.slice(e + END.length)
        var m = /^([0-9a-z]+) (-?\d+)(?: (\d+)(?=\s|$))?/.exec(tail)
        if (m) {
            if (m[1] === id) {
                endAt = e; running = false; exit = parseInt(m[2], 10)
                if (m[3] !== undefined) ms = parseInt(m[3], 10)
                break
            }
        } else if (legacy) {
            var l = /^-?\d+/.exec(tail)
            if (l) { endAt = e; running = false; exit = parseInt(l[0], 10); break }
        }
        from = e + END.length
    }
    body = endAt >= 0 ? text.slice(start, endAt) : text.slice(start)
    // a half-written marker at the very end is not output
    var p = body.lastIndexOf(MARK)
    if (p >= 0 && body.indexOf("\n", p) < 0) body = body.slice(0, p)
    body = body.split(MARK).join("")      // forged / foreign markers: plain text
    return { mode: "block", id: id, body: body.replace(TAIL, ""), running: running, exit: exit, ms: ms }
}

// run time as nushell writes a duration, to whole ms: "12ms", "1sec 207ms",
// "1min 15sec", "2hr 5min" (zero units left out; 0 -> "0ms")
function fmtDuration(ms) {
    var units = [["day", 86400000], ["hr", 3600000], ["min", 60000], ["sec", 1000], ["ms", 1]]
    var out = []
    for (var i = 0; i < units.length; i++) {
        var n = Math.floor(ms / units[i][1])
        ms -= n * units[i][1]
        if (n > 0) out.push(n + units[i][0])
    }
    return out.length ? out.join(" ") : "0ms"
}
