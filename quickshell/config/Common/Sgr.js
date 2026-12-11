.pragma library

// ANSI SGR -> Qt RichText for the Cmdline dialog output area (sp049 T4,
// ft021). Pure function, tested headless by test-cmdline-js.sh.
//
// SAFETY RULE (escape-first): the raw terminal text is HTML-escaped
// (&, <, >) BEFORE any markup is produced. The only `<` this module emits
// are its own <span>, </span> and <br>. Command output can therefore never
// inject markup. Never reorder escape() after the sequence pass.

// Same 16 colors as DialogTheme.ansi. A .pragma library cannot import the
// singleton, so callers pass DialogTheme.ansi as `palette`; this copy is the
// fallback and the test pins it equal to DialogTheme.ansi.
var DEFAULT_PALETTE = [
    "#152024", "#dc322f", "#859900", "#b58900",
    "#268bd2", "#d33682", "#2aa198", "#eee8d5",
    "#707880", "#e8604c", "#a2b830", "#d9a520",
    "#4aa3e0", "#e0609e", "#3cc4b8", "#fdf6e3"
]

function escape(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
}

function hex2(n) {
    n = Math.max(0, Math.min(255, n | 0))
    return (n < 16 ? "0" : "") + n.toString(16)
}

function rgb(r, g, b) { return "#" + hex2(r) + hex2(g) + hex2(b) }

// xterm 256-color index -> hex
function color256(n, pal) {
    if (n < 0 || n > 255 || isNaN(n)) return ""
    if (n < 16) return pal[n]
    if (n < 232) {
        var i = n - 16
        var lv = [0, 95, 135, 175, 215, 255]
        return rgb(lv[Math.floor(i / 36)], lv[Math.floor(i / 6) % 6], lv[i % 6])
    }
    var g = 8 + (n - 232) * 10
    return rgb(g, g, g)
}

function styleOf(st) {
    var p = []
    if (st.fg) p.push("color:" + st.fg)
    if (st.bg) p.push("background-color:" + st.bg)
    if (st.bold) p.push("font-weight:bold")
    return p.join(";")
}

// Apply one SGR parameter list to the state.
function applySgr(st, params, pal) {
    var a = params === "" ? [0] : params.split(/[;:]/).map(function (x) {
        return x === "" ? 0 : parseInt(x, 10)
    })
    for (var i = 0; i < a.length; i++) {
        var c = a[i]
        if (c === 0) { st.bold = false; st.fg = ""; st.bg = "" }
        else if (c === 1) st.bold = true
        else if (c === 22) st.bold = false
        else if (c >= 30 && c <= 37) st.fg = pal[c - 30]
        else if (c === 39) st.fg = ""
        else if (c >= 90 && c <= 97) st.fg = pal[c - 90 + 8]
        else if (c >= 40 && c <= 47) st.bg = pal[c - 40]
        else if (c === 49) st.bg = ""
        else if (c >= 100 && c <= 107) st.bg = pal[c - 100 + 8]
        else if (c === 38 || c === 48) {
            var col = ""
            if (a[i + 1] === 5) { col = color256(a[i + 2], pal); i += 2 }
            else if (a[i + 1] === 2) { col = rgb(a[i + 2], a[i + 3], a[i + 4]); i += 4 }
            else i = a.length    // malformed extended color: ignore the rest
            if (col) { if (c === 38) st.fg = col; else st.bg = col }
        }
        // anything else (italic, underline, blink, ...) is ignored
    }
}

// Sequence pass over ALREADY-ESCAPED text. Alternatives, in order:
//  1 CSI  ESC [ params intermediates final   (group 1 params, 2 final)
//  2 OSC  ESC ] ... (BEL | ESC \)
//  3 other two-/three-byte ESC sequence (charset select, ESC c, ...)
var SEQ = /\x1b\[([0-?]*)[ -\/]*([@-~])|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)|\x1b[ -\/]*[0-~]/g
// An incomplete sequence cut off at the end of the text (capture boundary).
var TRUNC = /\x1b(?:\[[0-?]*[ -\/]*|\][^\x07\x1b]*\x1b?|[ -\/]*)$/
// Control bytes that must not reach the renderer (keep \n and \t).
var CTRL = /[\x00-\x08\x0b-\x1f\x7f]/g

function toHtml(text, palette) {
    var pal = (palette && palette.length >= 16) ? palette : DEFAULT_PALETTE
    var src = escape(String(text === undefined || text === null ? "" : text))   // escape FIRST
    src = src.replace(TRUNC, "")
    var st = { bold: false, fg: "", bg: "" }
    var out = ""
    var open = false
    var last = 0
    var m

    function chunk(s) {
        s = s.replace(/\r\n/g, "\n").replace(CTRL, "").replace(/\n/g, "<br>")
        if (s === "") return
        var sty = styleOf(st)
        if (sty && !open) { out += '<span style="' + sty + '">'; open = true }
        out += s
    }
    function close() { if (open) { out += "</span>"; open = false } }

    SEQ.lastIndex = 0
    while ((m = SEQ.exec(src)) !== null) {
        chunk(src.substring(last, m.index))
        last = SEQ.lastIndex
        if (m[2] === "m") {
            var before = styleOf(st)
            applySgr(st, m[1], pal)
            if (styleOf(st) !== before) close()
        }
        // every other sequence: dropped
    }
    chunk(src.substring(last))
    close()
    return out
}
