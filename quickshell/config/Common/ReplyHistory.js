.pragma library

// Past replies to interactive commands for the Cmdline dialog (sp052,
// [[ft021]]). Pure functions, tested headless by test-cmdline-js.sh; the
// caller owns the file ($XDG_STATE_HOME/quickshell/cmdline-replies).
//
// An entry is { key, reply }, the list is oldest first. key names the command
// the reply was given to, so a reply is only ever offered to the same command.
// File: one "<key>\t<reply>" line per entry (a key never holds a tab).

var WORD = /^[A-Za-z][A-Za-z0-9_-]*$/
var MAX_SUB = 2
// leading NAME=value words; the value may be a secret and is never kept
var ENV = /^(?:[A-Za-z_]\w*=(?:"[^"]*"|'[^']*'|[^\s"'])*\s+)+/

// The command a line runs: program name (no path, no nu `^`, no leading
// `sudo`) + up to two subcommand words, up to the first flag or other
// argument: "sudo /usr/bin/gh pr create -d" -> "gh pr create". Only the part
// before the first | or ; counts; NAME=value words in front are dropped.
// "" = no command (or one not understood: quotes or = in the program name).
function key(line) {
    var l = String(line).trim().replace(ENV, "").replace(/^\^?sudo\s+(?!-)/, "").replace(ENV, "")
    var t = l.split(/[|;]/)[0].trim().split(/\s+/)
    var prog = t[0].replace(/^\^/, "").replace(/^.*\//, "")
    if (prog === "" || /[="']/.test(prog)) return ""
    var out = [prog]
    for (var i = 1; i < t.length && i <= MAX_SUB && WORD.test(t[i]); i++) out.push(t[i])
    return out.join(" ")
}

function parse(text) {
    var out = []
    String(text).split("\n").forEach(function (l) {
        var i = l.indexOf("\t")
        if (i > 0 && i < l.length - 1) out.push({ key: l.slice(0, i), reply: l.slice(i + 1) })
    })
    return out
}

function format(entries) {
    return entries.map(function (e) { return e.key + "\t" + e.reply + "\n" }).join("")
}

// -> a new list with the pair newest (an older copy moves), at most cap long
function add(entries, key, reply, cap) {
    if (key === "" || reply === "" || reply.indexOf("\n") !== -1) return entries
    return entries.filter(function (e) { return e.key !== key || e.reply !== reply })
        .concat([{ key: key, reply: reply }]).slice(-cap)
}

// Dropdown rows of one command's replies, newest first; with a query only the
// matches, best first. fzf: Fuzzy.fzf (a library cannot import the singleton).
function forKey(entries, key, query, fzf) {
    var out = []
    if (key === "") return out
    for (var i = entries.length - 1; i >= 0; i--) {
        if (entries[i].key !== key) continue
        var m = fzf(entries[i].reply, query)
        if (m.matched) out.push({ display: entries[i].reply, description: "", indices: m.indices, score: m.score, rank: out.length })
    }
    out.sort(function (a, b) { return b.score - a.score || a.rank - b.rank })
    return out
}
