.pragma library

// Command-line tokenizer + completion apply for the cmdline dialog
// (sp049 / ft021). Pure functions: no QML types, no I/O.
//
// Tokenization is POSIX-ish and only looks at the text BEFORE the cursor:
//   - segments split on an unquoted `|` or `;`; only the last one matters
//   - tokens split on unquoted whitespace
//   - '...' and "..." group (quotes are dropped from the token value)
//   - backslash escapes the next char (not inside single quotes)
//   - an unterminated quote is an open token running to the cursor

// context(line, cursor) -> {cmd, args, cur, curStart}
//   cmd      first finished token of the last segment ("" if none yet)
//   args     the finished tokens after cmd
//   cur      the partial token at the cursor, unquoted ("" after a space)
//   curStart index in `line` where that token starts (== cursor if cur "")
function context(line, cursor) {
    var text = String(line).slice(0, cursor)
    var toks = []
    var buf = ""
    var inTok = false
    var tokStart = 0
    var quote = ""
    for (var i = 0; i < text.length; i++) {
        var c = text[i]
        if (quote === "'") {
            if (c === "'") quote = ""
            else buf += c
            continue
        }
        if (quote === '"') {
            if (c === '"') quote = ""
            else if (c === "\\" && i + 1 < text.length) buf += text[++i]
            else buf += c
            continue
        }
        if (c === "|" || c === ";") {
            toks = []; buf = ""; inTok = false
            continue
        }
        if (c === " " || c === "\t" || c === "\n") {
            if (inTok) { toks.push(buf); buf = ""; inTok = false }
            continue
        }
        if (!inTok) { inTok = true; tokStart = i }
        if (c === "'" || c === '"') quote = c
        else if (c === "\\") { if (i + 1 < text.length) buf += text[++i] }
        else buf += c
    }
    return {
        cmd: toks.length ? toks[0] : "",
        args: toks.slice(1),
        cur: inTok ? buf : "",
        curStart: inTok ? tokStart : text.length
    }
}

// quote(value): single-quote when the value holds whitespace or a quote;
// an embedded ' becomes '\''. Anything else is returned verbatim.
function quote(value) {
    if (!/[\s'"]/.test(value)) return value
    return "'" + value.replace(/'/g, "'\\''") + "'"
}

// apply(line, cursor, ctx, value, nospace) -> {line, cursor}
// Replaces line[ctx.curStart:cursor] with the (quoted) value plus a trailing
// space, unless `nospace` (a string of chars) contains the value's last char.
function apply(line, cursor, ctx, value, nospace) {
    var v = String(value)
    var last = v.length ? v[v.length - 1] : ""
    var keep = last !== "" && nospace && String(nospace).indexOf(last) >= 0
    var ins = quote(v) + (keep ? "" : " ")
    var start = ctx.curStart
    return {
        line: line.slice(0, start) + ins + line.slice(cursor),
        cursor: start + ins.length
    }
}
