.pragma library

// Last-command output extraction for the Cmdline dialog (dotfiles-nb9s.11,
// sp049, [[ft021]]). Pure function, tested headless by test-cmdline-js.sh.
//
// The pane's nushell writes the command stamps every shell here has
// (nushell/scripts/cmd-anchor.nu, sourced by cmdline/init.nu), dark gray at
// the right of a line:
//     <HH:MM:SS> <id>                start: on the line the command was typed
//                                    on (or a line of its own after it)
//     [exit <n> ]<duration> <id>     end: on the next prompt's first row
// id: 13 base36 chars (pid + unix ms), the same in both. extract() cuts the
// capture down to the lines after the LAST start stamp's line, up to the
// line with the end stamp of the same id (or the end of the capture while
// the command still runs). Everything else - prompt lines, the typed
// command, earlier commands - never reaches the dialog.
//
// With no start stamp at all (a TUI program on the alternate screen, the
// block scrolled out of the capture, a shell without the stamps) mode is
// "raw" and the caller shows the whole pane.

// trailing whitespace and bare SGR sequences carry no content
var TAIL = /(?:\s|\u001b\[[0-9;:]*m)+$/
var SGR = /\u001b\[[0-9;:]*m/g
var START = /(?:^|\s)\d\d:\d\d:\d\d ([0-9a-z]{13})\s*$/
var UNIT_MS = { wk: 604800000, day: 86400000, hr: 3600000, min: 60000, sec: 1000, ms: 1, "\u00b5s": 0.001, us: 0.001, ns: 0.000001 }
var DUR = "((?:\\d+(?:wk|day|hr|min|sec|ms|\u00b5s|us|ns) ?)+)"

function raw(text) {
    return { mode: "raw", id: "", body: text, running: false, exit: null, ms: null }
}

// "1sec 207ms" -> 1207 (whole ms)
function durMs(t) {
    var re = /(\d+)(wk|day|hr|min|sec|ms|\u00b5s|us|ns)/g, m, ms = 0
    while ((m = re.exec(t)) !== null) ms += parseInt(m[1], 10) * UNIT_MS[m[2]]
    return Math.round(ms)
}

// -> { mode: "raw"|"block", id, body (SGR text), running, exit (int|null),
//      ms (int|null: run time of a finished block) }
function extract(text) {
    var lines = String(text).split("\n"), plain = lines.map(function (l) { return l.replace(SGR, "") })
    var s = -1, id = "", m
    for (var i = lines.length - 1; i >= 0; i--)
        if ((m = START.exec(plain[i])) !== null) { s = i; id = m[1]; break }
    if (s < 0) return raw(text)
    var end = new RegExp("(?:^|\\s)(?:exit (-?\\d+) )?" + DUR + " " + id + "\\s*$")
    var e = -1, exit = null, ms = null
    for (var j = s + 1; j < lines.length; j++)
        if ((m = end.exec(plain[j])) !== null) { e = j; exit = m[1] !== undefined ? parseInt(m[1], 10) : 0; ms = durMs(m[2]); break }
    var body = lines.slice(s + 1, e >= 0 ? e : lines.length).join("\n")
    return { mode: "block", id: id, body: body.replace(TAIL, ""), running: e < 0, exit: exit, ms: ms }
}

// run time as nushell writes a duration, to whole ms: "12ms", "1sec 207ms",
// "1min 15sec", "2hr 5min 5sec" (zero units left out; 0 -> "0ms")
function fmtDuration(ms) {
    var units = [["wk", 604800000], ["day", 86400000], ["hr", 3600000], ["min", 60000], ["sec", 1000], ["ms", 1]]
    var out = []
    for (var i = 0; i < units.length; i++) {
        var n = Math.floor(ms / units[i][1])
        ms -= n * units[i][1]
        if (n > 0) out.push(n + units[i][0])
    }
    return out.length ? out.join(" ") : "0ms"
}
