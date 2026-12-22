import Quickshell
import Quickshell.Io
import QtQuick
import QtQuick.Controls
import QtQuick.Window
import "./Common"

Scope {
    id: root

    // WM detection
    readonly property bool isSway: Quickshell.env("SWAYSOCK") !== null
    readonly property string wmMsg: isSway ? "swaymsg" : "i3-msg"

    // ── Shared ──
    // All four dialogs (launcher, switcher, projects, clip) now render through
    // Combo (Common/Combo.qml) and source every geometry/color constant from
    // DialogTheme. No dialog carries its own font/color literals any more.

    property string mode: "" // "launcher", "switcher", "switcher-search", or "projects"

    Process {
        id: execProc
        running: false
    }

    function hide() {
        overlay.visible = false
        mode = ""
    }

    // ── Launcher state ──
    // The launcher is a Combo (Common/Combo.qml) over the flat list of $PATH
    // executable basenames. Combo owns the search text, the fuzzy filtering
    // (via Common/Fuzzy.qml), the selection index, and the keyboard contract;
    // this scope only feeds the model and handles confirm (exec) / cancel.

    property var launcherAllApps: []
    // Scan-time noise filter: bash builtin/keyword twins (below), `*.sh`
    // helper scripts and `*-config` build-flag helpers (aalib-config, ...).
    function _launcherVisible(name) {
        if (root._shellBuiltins[name]) return false
        if (/\.sh$/.test(name) || /-config$/.test(name)) return false
        return true
    }
    // Bash builtins + reserved words (`compgen -b; compgen -k`). Some have a
    // standalone $PATH twin (/usr/bin/[, echo, kill, test, true, ...) that is
    // useless from a GUI launcher, so the scan drops them by name.
    readonly property var _shellBuiltins: (function() {
        var names = (". : [ [[ ]] { } ! alias bg bind break builtin caller cd command " +
            "compgen complete compopt continue coproc declare dirs disown echo enable " +
            "eval exec exit export false fc fg getopts hash help history jobs kill let " +
            "local logout mapfile popd printf pushd pwd read readarray readonly return " +
            "set shift shopt source suspend test time times trap true type typeset " +
            "ulimit umask unalias unset wait if then else elif fi case esac for select " +
            "while until do done in function").split(" ")
        var set = {}
        for (var i = 0; i < names.length; i++) set[names[i]] = true
        return set
    })()
    property var _appBuffer: []

    // ── Launcher history (frecency) ──
    // Append-only TSV log `<epoch>\t<bin>` under $XDG_STATE_HOME; one line
    // per launch, trimmed to the newest 2000 lines on write. Read on every
    // launcherShow into launcherFrecency {bin: weight}: each launch counts
    // 4 (<1h), 2 (<1d), 1 (<1w), 0.5 (<30d), 0.25 (older) — zoxide-style.
    readonly property string _histSh:
        "f=\"${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/launcher-history.tsv\"; "
    property var launcherFrecency: ({})
    property var _histBuffer: []

    Process {
        id: historyReader
        running: true
        command: ["sh", "-c", root._histSh + "[ -r \"$f\" ] && tail -n 2000 \"$f\""]
        stdout: SplitParser {
            onRead: data => root._histBuffer.push(data)
        }
        onExited: {
            var now = Date.now() / 1000
            var fr = {}
            for (var i = 0; i < root._histBuffer.length; i++) {
                var parts = root._histBuffer[i].split("\t")
                if (parts.length < 2) continue
                var ts = parseInt(parts[0], 10)
                var name = parts[1].trim()
                if (!name || isNaN(ts)) continue
                var age = now - ts
                var w = age < 3600 ? 4 : age < 86400 ? 2 : age < 604800 ? 1
                      : age < 2592000 ? 0.5 : 0.25
                fr[name] = (fr[name] || 0) + w
            }
            root.launcherFrecency = fr
            root._histBuffer = []
        }
    }

    // ── Desktop apps (ranking boost) ──
    // Bin basenames named by a visible .desktop entry's Exec= (NoDisplay/
    // Hidden=true skipped) across $XDG_DATA_HOME + $XDG_DATA_DIRS. One grep
    // per dir; the JS side groups by file and takes each file's FIRST Exec.
    property var launcherDesktopApps: ({})
    property var _desktopBuffer: []

    Process {
        id: desktopScanner
        running: true
        command: ["sh", "-c",
            "IFS=:; for d in \"${XDG_DATA_HOME:-$HOME/.local/share}\" " +
            "${XDG_DATA_DIRS:-/usr/local/share:/usr/share}; do " +
            "grep -H -E '^(Exec|NoDisplay|Hidden)=' \"$d\"/applications/*.desktop 2>/dev/null; done"]
        stdout: SplitParser {
            onRead: data => root._desktopBuffer.push(data)
        }
        onExited: {
            var files = {}
            for (var i = 0; i < root._desktopBuffer.length; i++) {
                var line = root._desktopBuffer[i]
                var cut = line.indexOf(".desktop:")
                if (cut < 0) continue
                var file = line.slice(0, cut)
                var kv = line.slice(cut + 9)
                var e = files[file] || (files[file] = { exec: "", hidden: false })
                if (/^(NoDisplay|Hidden)=true/.test(kv)) e.hidden = true
                else if (kv.indexOf("Exec=") === 0 && !e.exec) e.exec = kv.slice(5)
            }
            var apps = {}
            for (var f in files) {
                if (files[f].hidden) continue
                var bin = root._execBin(files[f].exec)
                if (bin) apps[bin] = true
            }
            root.launcherDesktopApps = apps
            root._desktopBuffer = []
        }
    }

    // Exec= line -> bin basename: skip `env` and VAR=val prefixes, strip
    // quotes, drop the dir. `env FOO=1 "/opt/x/foo" %U` -> "foo".
    function _execBin(exec) {
        var toks = (exec || "").trim().split(/\s+/)
        for (var i = 0; i < toks.length; i++) {
            var t = toks[i].replace(/^["']|["']$/g, "")
            if (!t || t === "env" || /^[A-Za-z_][A-Za-z0-9_]*=/.test(t)) continue
            return t.replace(/.*\//, "")
        }
        return ""
    }

    // fzf-style ranking + frecency. Empty query: most frecent first, then
    // alphabetical. With a query: Fuzzy.fzf score + a capped frecency boost
    // (<= 24, i.e. ~1.5 matched chars, so a clearly better match still wins),
    // ties broken by shorter name (fzf --tiebreak=length), then alphabetical.
    // Desktop apps (launcherDesktopApps) get +10 with a query; with no query
    // they sort right after the frecent ones.
    readonly property string launcherSearch: launcherCombo.search
    property var launcherFiltered: {
        var q = launcherSearch
        var fr = launcherFrecency
        var apps = launcherDesktopApps
        var out = []
        for (var i = 0; i < launcherAllApps.length; i++) {
            var name = launcherAllApps[i]
            var m = Fuzzy.fzf(name, q)
            if (!m.matched) continue
            var f = fr[name] || 0
            var app = apps[name] ? 1 : 0
            out.push({ name: name, indices: m.indices, f: f, app: app,
                       score: q ? m.score + Math.min(Math.round(f * 3), 24) + app * 10 : 0 })
        }
        out.sort(function(a, b) {
            if (q) {
                if (b.score !== a.score) return b.score - a.score
                if (b.f !== a.f) return b.f - a.f
                if (a.name.length !== b.name.length) return a.name.length - b.name.length
            } else {
                if (b.f !== a.f) return b.f - a.f
                if (b.app !== a.app) return b.app - a.app
            }
            return a.name.localeCompare(b.name)
        })
        return out
    }

    Process {
        id: pathScanner
        running: true
        // find -L follows symlinks so rotz-linked bins in ~/.local/bin (which
        // are symlinks) appear; -type f on the RESOLVED target keeps broken
        // symlinks out (their target does not stat, so they never match -type
        // f, and find's warning is swallowed by 2>/dev/null). Without -L the
        // symlink itself is type 'l', so every symlinked bin is invisible — the
        // drift the overlay/shell.qml copy carried and config/Overlay.qml did
        // not.
        command: ["sh", "-c",
            "echo $PATH | tr ':' '\\n' | xargs -I{} find -L {} -maxdepth 1 -executable -type f 2>/dev/null | sed 's|.*/||' | sort -u"]
        stdout: SplitParser {
            onRead: data => {
                var trimmed = data.trim()
                if (trimmed !== "") root._appBuffer.push(trimmed)
            }
        }
        onExited: {
            var kept = []
            for (var i = 0; i < root._appBuffer.length; i++)
                if (root._launcherVisible(root._appBuffer[i])) kept.push(root._appBuffer[i])
            root.launcherAllApps = kept
            root._appBuffer = []
        }
    }

    function launcherShow() {
        mode = "launcher"
        overlay.width = DialogTheme.width
        overlay.visible = true
        Qt.callLater(function() { launcherCombo.forceFocus() })
        // Rescan $PATH executables so newly installed bins appear without quickshell restart.
        if (!pathScanner.running) {
            root._appBuffer = []
            pathScanner.running = true
        }
        if (!desktopScanner.running) {
            root._desktopBuffer = []
            desktopScanner.running = true
        }
        if (!historyReader.running) {
            root._histBuffer = []
            historyReader.running = true
        }
    }

    // Confirm handler — receives the selected ROW OBJECT from Combo, which for
    // the launcher is the bin-name string itself (adr0010: never a position).
    function launcherLaunch(name) {
        if (name) {
            // Record the launch (frecency log, trimmed to 2000 lines), then
            // detach the bin. Name passed as $1, never spliced into the script.
            execProc.command = ["sh", "-c",
                root._histSh +
                "mkdir -p \"${f%/*}\" && printf '%s\\t%s\\n' \"$(date +%s)\" \"$1\" >> \"$f\"; " +
                "[ \"$(wc -l < \"$f\")\" -gt 2500 ] && tail -n 2000 \"$f\" > \"$f.tmp\" && mv \"$f.tmp\" \"$f\"; " +
                "setsid -f \"$1\" >/dev/null 2>&1 </dev/null",
                "sh", name]
            execProc.running = true
            // optimistic in-memory bump so a quick reopen already reflects it
            var fr = Object.assign({}, root.launcherFrecency)
            fr[name] = (fr[name] || 0) + 4
            root.launcherFrecency = fr
        }
        hide()
    }

    // ── Switcher state ──
    // The switcher is a Combo in filterMode "external": Combo passes the model
    // through untouched, so this scope keeps ownership of the DUAL-FIELD
    // (name OR ws) best-of-two scoring below — a caller-side concern that Fuzzy
    // deliberately does not formalize (sp017 known-limitation). The Combo
    // delegate reads the caller-produced nameIndices/wsIndices off each row and
    // highlights via Fuzzy.highlight. `switcherWindows` is the MRU-ordered scan
    // result; `switcherFiltered` is what the Combo renders.

    property var switcherWindows: []
    // Live search text is the Combo's own input (bound, not written here).
    readonly property string switcherSearch: switcherCombo.search

    property var switcherFiltered: {
        if (switcherSearch === "") return switcherWindows
        var result = []
        for (var i = 0; i < switcherWindows.length; i++) {
            var w = switcherWindows[i]
            var nameMatch = Fuzzy.match(w.name, switcherSearch)
            var wsMatch = Fuzzy.match(w.ws, switcherSearch)
            var best = nameMatch.score >= wsMatch.score ? nameMatch : wsMatch
            if (nameMatch.matched || wsMatch.matched)
                result.push({
                    id: w.id, name: w.name, focused: w.focused,
                    urgent: w.urgent, cls: w.cls, ws: w.ws,
                    score: best.score,
                    nameIndices: nameMatch.matched ? nameMatch.indices : [],
                    wsIndices: wsMatch.matched ? wsMatch.indices : []
                })
        }
        result.sort(function(a, b) { return b.score - a.score })
        return result
    }

    // MRU focus history — list of i3 (or kwi3) container ids, most-recent
    // first. Maintained by windowSubscriber from live i3 window::focus
    // events, or by _kwi3Subscribe() below from Kwi3Client's window.focused/
    // window.removed notifications (sp004 Task 14, kwi3-234.14; ft010) —
    // same shape either way, so switcherWindows' MRU sort (below) does not
    // care which backend fed it.
    property var focusHistory: []

    // kwi3-tkg: every `if (Kwi3Client.available) {...} else {...}` fallback
    // below used `available` alone to pick between the kwi3 RPC path and the
    // wmMsg (i3-msg/swaymsg) path — so a kwi3 session mid-reconnect
    // (Kwi3Client.configured stays true the whole session; `available` drops
    // for the gap between a disconnect and the next successful connect, see
    // Kwi3Client.qml's own header) fell straight through to the wmMsg path
    // instead of dropping the action. Since sp004 Task 18 a kwi3 display
    // publishes no i3 IPC socket, so that fallback is USUALLY a harmless
    // failure — but it is still the wrong backend, addressed by a con id or
    // workspace name that belongs to this world, not whatever (if anything)
    // wmMsg happens to find. `configured`, not `available`, is what every
    // wmMsg fallback here must be gated on (the same rule Bar.qml's own i3
    // fallbacks already follow, kwi3-234.18): reached only when this IS a
    // kwi3 session (so the kwi3 branch cannot be used) and it is NOT
    // currently connected — i.e. exactly the reconnect gap.
    readonly property bool _kwi3Gap: Kwi3Client.configured && !Kwi3Client.available

    // ── kwi3 backend (sp004 Task 14) ──
    // Under Kwi3Client.available the switcher is fed by tree.get + the
    // window.focused/window.removed events instead of `i3-msg -t get_tree` /
    // `subscribe`, and Enter sends window.focus {id} instead of shelling out
    // to `[con_id=N] focus`. Subscribed once, for the process's whole life —
    // the same "subscribe once, never unsubscribe" contract Kwi3Grid follows
    // (Kwi3Grid.qml's own header) — so a reconnect after kwi3 restarts needs
    // nothing from this scope either (Kwi3Client re-subscribes on its own).
    property bool _kwi3Subscribed: false

    function _kwi3Subscribe() {
        if (root._kwi3Subscribed) return
        root._kwi3Subscribed = true
        Kwi3Client.on("window.focused", function (p) {
            if (!p || typeof p.id !== "number") return
            var h = root.focusHistory.slice()
            var idx = h.indexOf(p.id)
            if (idx >= 0) h.splice(idx, 1)
            h.unshift(p.id)
            if (h.length > 50) h.length = 50
            root.focusHistory = h
        })
        Kwi3Client.on("window.removed", function (p) {
            if (!p || typeof p.id !== "number") return
            var h2 = root.focusHistory.slice()
            var idx2 = h2.indexOf(p.id)
            if (idx2 >= 0) {
                h2.splice(idx2, 1)
                root.focusHistory = h2
            }
            // Edge case (sp004 T14): a window closed while the switcher is
            // open must refresh the list, not leave a stale row whose
            // Enter can only ever answer -32001.
            if (root.mode === "switcher" || root.mode === "switcher-search") {
                root._kwi3ScanWindows()
            }
        })
    }

    Connections {
        target: Kwi3Client
        function onAvailableChanged() {
            if (Kwi3Client.available) {
                // kwi3-55l.14: `available` flips true on every (re)connect,
                // including the one after an X11 kwi3 restart — and a
                // restart resets core/tree.js's module-scope `var conId = 0`
                // (kwi3-55l.13), while THIS quickshell process (and this
                // Overlay) lives on across it (Kwi3Client reconnects with
                // backoff; see its own file header). Any con id cached from
                // the previous generation collides with the new one's
                // 1..N — so every id cache this scope keeps gets dropped
                // right here, unconditionally: harmless on the very first
                // connect (both are already empty then), and the only
                // choke point every reconnect passes through.
                //
                // focusHistory: the MRU list itself — a stale entry would
                // otherwise rank a same-numbered NEW window by an OLD
                // window's recency.
                //
                // switcherWindows: the switcher's own last-scanned row
                // list. This one has teeth beyond the rendered UI: `confirm`
                // (switcherCommit() -> Combo.confirmCurrent()) reads
                // whatever this array holds with no regard for whether the
                // overlay is even visible — hotkeyd sends it on a held-$mod
                // release the instant it happens to land, restart or not
                // (Overlay.qml's own IpcHandler{target:"switcher"} above).
                // Left uncleared, a confirm arriving after a restart could
                // send window.focus for a row that predates it, now
                // resolved against a DIFFERENT window that happens to hold
                // that id in the new generation.
                root.focusHistory = []
                root.switcherWindows = []
                // A switcher (or its search variant) left open across the
                // boundary is built entirely from the old generation's ids
                // and the scan that fed it is gone — closing it is the
                // simple half of the fix (no core epoch/generation needed):
                // the next switcherShow() re-scans the NEW world from
                // scratch. The launcher and projects modes never carry a
                // con id (name-addressed), so they are left alone.
                if (root.mode === "switcher" || root.mode === "switcher-search") {
                    root.hide()
                }
                root._kwi3Subscribe()
            }
        }
    }

    Component.onCompleted: {
        if (Kwi3Client.available) root._kwi3Subscribe()
    }

    // The kwi3 tree walk mirrors the i3 walk below field for field — kwi3's
    // tree.get (core/ipc.js jsonCon) is deliberately the i3 GET_TREE shape
    // (id/type/name/window/nodes/floating_nodes), so the only real
    // difference is the transport that hands it over.
    // Quickshell's own windows never belong in the switcher: the bare
    // "quickshell" title and every qs-* dialog (launcher, switcher, projects,
    // cmdline, clip, notif, ...; dotfiles-384r) - the same qs- prefix rule
    // FocusDim/FocusBorder use.
    function _ownWindow(name) {
        return name === "quickshell" || String(name).indexOf("qs-") === 0
    }

    function _kwi3WalkWindows(tree) {
        var wins = []
        function walk(node, wsName) {
            if (node.type === "workspace") wsName = node.name || wsName
            var isWindow = (node.type === "con" || node.type === "floating_con") &&
                           node.window && node.name
            if (isWindow && !root._ownWindow(node.name)) {
                wins.push({
                    id: node.id,
                    name: node.name,
                    focused: node.focused,
                    urgent: node.urgent || false,
                    cls: (node.window_properties || {})["class"] || "",
                    ws: wsName || ""
                })
            }
            var children = (node.nodes || []).concat(node.floating_nodes || [])
            for (var i = 0; i < children.length; i++) walk(children[i], wsName)
        }
        walk(tree)
        return wins
    }

    // Same MRU sort the i3 windowScanner.onExited uses below — focused
    // always first, then focusHistory rank, then unseen (9999) — kept as one
    // function so the two backends can never drift apart on ordering.
    function _kwi3SortByMru(wins) {
        var rank = {}
        for (var r = 0; r < root.focusHistory.length; r++) rank[root.focusHistory[r]] = r
        wins.sort(function (a, b) {
            if (a.focused) return -1
            if (b.focused) return 1
            var ra = rank[a.id] !== undefined ? rank[a.id] : 9999
            var rb = rank[b.id] !== undefined ? rank[b.id] : 9999
            return ra - rb
        })
        return wins
    }

    function _kwi3ScanWindows() {
        Kwi3Client.call("tree.get", undefined, function (err, tree) {
            root.switcherWindows = (err || !tree) ? [] : root._kwi3SortByMru(root._kwi3WalkWindows(tree))
            overlay.visible = true
            switcherCombo.forceFocus()
            switcherCombo.setIndex(1)
        })
    }

    Process {
        id: windowSubscriber
        // kwi3-234.14 bug (found running the KWI3 PHASE against a stub
        // i3-msg that exits immediately): the ORIGINAL i3/sway
        // `onExited: running = true` below is an IMPERATIVE assignment,
        // and QML permanently drops a property's declarative BINDING the
        // first time it is imperatively assigned — so under kwi3 the very
        // first exit of this process (racing Kwi3Client's own connect, and
        // a stub or a real i3-msg -t subscribe that is not actually i3 will
        // often exit right away) silently and PERMANENTLY turned
        // `running: !Kwi3Client.available` into a plain `running = true`
        // for the rest of the process's life: a tight, unbounded respawn
        // loop that starved the QML event loop and kept every Overlay
        // window (switcher/launcher/projects) from ever mapping, with no
        // error anywhere to point at it. onExited must ask the SAME
        // question the binding does, every time, so the i3/sway restart
        // contract (always true there, since Kwi3Client.available never
        // is) is unchanged and the kwi3 contract (never true once
        // available) actually holds.
        //
        // kwi3-234.18: gated on `configured` ($KWI3SOCK set), no longer on
        // `available`. Since sp004 Task 18 a kwi3 display has no i3 IPC
        // socket, so while Kwi3Client is merely disconnected - before its
        // first connect, across a kwi3 restart - this i3-msg fails at once
        // and the rebinding onExited below respawned it in a tight loop for
        // as long as the socket was down. `configured` is constant for the
        // process's life, so the i3/sway contract is unchanged (always
        // running there) and under kwi3 it never runs at all.
        running: !Kwi3Client.configured
        command: [root.wmMsg, "-t", "subscribe", "-m", '["window"]']
        stdout: SplitParser {
            onRead: data => {
                try {
                    var e = JSON.parse(data)
                    if (!e.change || !e.container) return
                    var id = e.container.id
                    if (e.change === "focus") {
                        var h = root.focusHistory.slice()
                        var idx = h.indexOf(id)
                        if (idx >= 0) h.splice(idx, 1)
                        h.unshift(id)
                        if (h.length > 50) h.length = 50
                        root.focusHistory = h
                    } else if (e.change === "close") {
                        var h2 = root.focusHistory.slice()
                        var idx2 = h2.indexOf(id)
                        if (idx2 >= 0) {
                            h2.splice(idx2, 1)
                            root.focusHistory = h2
                        }
                    }
                } catch(err) {}
            }
        }
        // Re-establishing the BINDING (Qt.binding), not assigning a plain
        // `true`, is what keeps this reactive on every exit rather than
        // only the first: a plain `running = true` would re-evaluate once,
        // matching i3/sway's original behaviour that one time, but never
        // again once QML has dropped the declarative binding for good -
        // exactly the kwi3-234.14 bug this replaces (see the property's own
        // comment above).
        // Test: quickshell/test-overlay-respawn.sh (headless Xvfb; splices
        // this line and `running:` above into a fixture - keep each on ONE
        // line, the test refuses to run if it cannot find them).
        onExited: running = Qt.binding(function () { return !Kwi3Client.configured })
    }

    // Window scanner — collects JSON then parses
    property string _scanBuffer: ""

    Process {
        id: windowScanner
        running: false
        command: ["sh", "-c", root.wmMsg + " -t get_tree"]
        stdout: SplitParser {
            onRead: data => { root._scanBuffer += data }
        }
        onExited: {
            try {
                var tree = JSON.parse(root._scanBuffer)
                var wins = []
                function walk(node, wsName) {
                    if (node.type === "workspace") wsName = node.name || wsName
                    // i3 / Xwayland clients carry an X11 window id in `window`;
                    // sway's native Wayland clients leave it null and expose
                    // `app_id` instead. Accept either so the switcher works on
                    // both compositors.
                    var isWindow = (node.type === "con" || node.type === "floating_con") &&
                                   (node.window || node.app_id) && node.name
                    if (isWindow && !root._ownWindow(node.name)) {
                        wins.push({
                            id: node.id,
                            name: node.name,
                            focused: node.focused,
                            urgent: node.urgent || false,
                            cls: node.app_id || (node.window_properties || {})["class"] || "",
                            ws: wsName || ""
                        })
                    }
                    var children = (node.nodes || []).concat(node.floating_nodes || [])
                    for (var i = 0; i < children.length; i++) walk(children[i], wsName)
                }
                walk(tree)
                // Sort by MRU: currently focused always first, then focusHistory
                // order, then any windows we haven't seen focused yet (rank 9999).
                var rank = {}
                for (var r = 0; r < root.focusHistory.length; r++)
                    rank[root.focusHistory[r]] = r
                wins.sort(function(a, b) {
                    if (a.focused) return -1
                    if (b.focused) return 1
                    var ra = rank[a.id] !== undefined ? rank[a.id] : 9999
                    var rb = rank[b.id] !== undefined ? rank[b.id] : 9999
                    return ra - rb
                })
                root.switcherWindows = wins
                // Now show, then drive the Combo selection. forceFocus() clears
                // any stale filter + focuses the control (input hidden in plain
                // mode -> its FocusScope); setIndex(1) AFTER it pre-selects the
                // previous MRU window (classic alt-tab toggle) — Combo clamps to
                // 0 when there are 0/1 windows.
                overlay.visible = true
                switcherCombo.forceFocus()
                switcherCombo.setIndex(1)
            } catch(e) {}
            root._scanBuffer = ""
        }
    }

    Process {
        id: focusProc
        running: false
    }

    // ── The X11 switcher gesture lives in hotkeyd ──
    // What used to be here: a `keyMonitor` Process wrapping qs-keymon.py, a
    // python-xlib helper that selected XI2 RAW key events on the root window
    // and streamed every Super/Alt/Tab/W/Shift/Space edge back over stdout,
    // plus the modHeld/shiftHeld flags it drove. It existed because i3 fires a
    // bindsym on PRESS only and cannot report modifier state, so nothing in i3
    // could see the $mod RELEASE that commits the switcher.
    //
    // hotkeyd expresses that gesture directly now, as a layer whose lifetime is
    // the held modifier's, and drives this overlay over the same IPC verbs
    // qs-overlay.sh already exposed (switcher / -prev / -search / -confirm /
    // -cancel). One event mechanism instead of two — a raw listener that saw
    // EVERY keystroke on the session is gone with it (sp020, dotfiles-hwds.40).
    //
    // Also deleted with it, and deliberately not carried over: the helper's
    // mouse btnpress/btnrelease lines. No consumer ever read them — the handler
    // here dropped them through every branch.
    //
    // The SWAY path below (Keys.onReleased in switcherHost) is untouched: under
    // Wayland the compositor delivers the release to the focused surface, and
    // hotkeyd is X11-only.

    // 640, but never past the screen's right edge (16 px short): kwi3 puts
    // the switcher's left edge where a DialogTheme.width dialog's is
    // (kwi3/config.js dialogInputPoint), so on a narrow screen (phone, 540)
    // the full 640 would run off the right side. The screen width is
    // ScreenSize.width (live through scale changes, dotfiles-xaz3); Qt's
    // screen size only before the bar has published one.
    readonly property int switcherWidth: {
        var sw = ScreenSize.width > 0 ? ScreenSize.width
               : (overlay.screen ? overlay.screen.width : 0)
        if (!(sw > 0)) return 640
        return DialogTheme.wholeCellsW(Math.min(640,
            sw - DialogTheme.panelX(sw, DialogTheme.width) - 16))
    }

    function switcherShow() {
        _scanBuffer = ""
        mode = "switcher"
        // 640 is the switcher's documented caller-side width (sp017: wider than
        // the DialogTheme.width dialogs because it shows name + workspace),
        // capped to the screen by switcherWidth.
        overlay.width = root.switcherWidth
        if (Kwi3Client.available) {
            root._kwi3ScanWindows()
        } else if (root._kwi3Gap) {
            // kwi3-tkg: mid-reconnect — a kwi3 session has no i3 socket, so
            // a wmMsg get_tree here would only fail; drop the scan and leave
            // whatever this scope was already showing alone rather than
            // shelling out to the wrong backend.
            console.log("[Overlay] switcherShow: dropped scan (Kwi3Client reconnecting)")
        } else {
            windowScanner.running = true
        }
        // overlay.visible + Combo preselect set in windowScanner.onExited,
        // or (kwi3) at the end of _kwi3ScanWindows() above.
    }

    function switcherSearchMode() {
        mode = "switcher-search"
        // Re-enable + focus the Combo input. forceFocus() clears the text (also
        // swallowing the Space keypress that triggered search on X11, which
        // arrives after the focus) and resets the index to 0. Deferred so the
        // inputVisible binding has flipped before we focus the TextInput.
        Qt.callLater(function() { switcherCombo.forceFocus() })
    }

    function switcherNext() {
        if (!overlay.visible) overlay.visible = true
        switcherCombo.next()   // wraps at both ends (sp017 T4 alt-tab cycle)
    }

    function switcherPrev() {
        if (!overlay.visible) overlay.visible = true
        switcherCombo.prev()   // wraps at both ends
    }

    // confirm handler — receives the SELECTED filtered ROW OBJECT from Combo
    // (adr0010: the focused con id is the selected row's, never a positional
    // index against the unfiltered list).
    function switcherFocus(win) {
        if (win) {
            if (Kwi3Client.available) {
                // Edge case (sp004 T14): the row may name a window that
                // closed a moment ago (it raced the refresh) — window.focus
                // answers -32001 for an id that no longer exists, and that
                // is ignored here exactly like any other reply this scope
                // does not need.
                Kwi3Client.call("window.focus", { id: win.id }, function () {})
            } else if (root._kwi3Gap) {
                // kwi3-tkg: mid-reconnect (configured && !available) — a
                // kwi3 session has no i3 socket, so wmMsg here would address
                // whatever (if anything) it found instead of the row's own
                // window. Drop the confirm rather than run it against the
                // wrong backend.
                console.log("[Overlay] switcherFocus: dropped confirm (Kwi3Client reconnecting)")
            } else {
                focusProc.command = [root.wmMsg, "[con_id=" + win.id + "]", "focus"]
                focusProc.running = true
            }
        }
        hide()
    }

    // Commit the current selection. All commit paths land here — the sway mod
    // release (Keys.onReleased) and IPC confirm, which on X11 is what hotkeyd
    // sends when the held $mod comes up. Routes through
    // Combo.confirmCurrent() so the SELECTED filtered row's con id is focused;
    // the zero-window floor (empty filtered) is a no-op focus, just a hide.
    function switcherCommit() {
        if (switcherCombo.filtered.length > 0)
            switcherCombo.confirmCurrent()   // -> switcherFocus(row): focus + hide
        else
            hide()
    }

    // ── Projects state ──
    // A Combo over the project registry (projects.yaml × current workspaces).
    // Enter switches to the project's workspace (confirm); Shift+Enter creates
    // the next indexed workspace, renaming the bare one first (confirmAlt →
    // projectsNew). Combo owns filter/index/keys; this scope feeds the model
    // (projectsAll, from projectsScanner) and the two confirm actions.

    property var projectsAll: []      // [{name, workspaces: ["dotfiles", "dotfiles_1"]}]
    property var _projectsBuffer: ""

    // ── kwi3 backend (sp004 Task 14) ──
    // Same registry (~/.config/project/projects.yaml), but the WORKSPACE
    // half comes from workspace.list instead of `i3-msg -t get_workspaces`
    // baked into the same shell one-liner. `_kwi3Workspaces` is kept so
    // projectsNew() can look a bare workspace's id up for workspace.rename
    // (rpc's rename takes {id, name}; the registry only ever has names).
    property var _kwi3ProjectNames: []
    property var _kwi3Workspaces: []

    Process {
        id: kwi3ProjectsRegistryScanner
        running: false
        command: ["sh", "-c",
            "grep -E '^  [a-zA-Z]' ~/.config/project/projects.yaml 2>/dev/null | sed 's/^ *//;s/:.*//'"]
        stdout: SplitParser {
            onRead: data => {
                var t = data.trim()
                if (t !== "") root._kwi3ProjectNames.push(t)
            }
        }
        onExited: {
            var names = root._kwi3ProjectNames
            root._kwi3ProjectNames = []
            root._kwi3FetchWorkspacesForProjects(names)
        }
    }

    function _kwi3FetchWorkspacesForProjects(names) {
        Kwi3Client.call("workspace.list", undefined, function (err, list) {
            list = (!err && list) ? list : []
            root._kwi3Workspaces = list
            var wsNames = list.map(function (w) { return w.name })
            var focusedRow = list.filter(function (w) { return w.focused })
            var focused = focusedRow.length ? focusedRow[0].name : ""

            var projects = []
            for (var i = 0; i < names.length; i++) {
                var p = names[i]
                var re = new RegExp("^" + p.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "(_[0-9]+)?$")
                var matched = wsNames.filter(function (n) { return re.test(n) })
                projects.push({ name: p, workspaces: matched })
            }

            var focusedProject = ""
            for (var j = 0; j < projects.length && !focusedProject; j++) {
                var pr = projects[j]
                if (focused === pr.name) { focusedProject = pr.name; break }
                for (var k = 0; k < pr.workspaces.length; k++) {
                    if (pr.workspaces[k] === focused) { focusedProject = pr.name; break }
                }
            }
            root.projectsAll = projects.filter(function (pr) { return pr.name !== focusedProject })
            overlay.visible = true
            Qt.callLater(function () { projectsCombo.forceFocus() })
        })
    }

    // Scans projects.yaml + current workspaces, outputs JSON
    Process {
        id: projectsScanner
        running: false
        command: ["sh", "-c",
            "PROJECTS=$(grep -E '^  [a-zA-Z]' ~/.config/project/projects.yaml 2>/dev/null | sed 's/^ *//;s/:.*//' | tr '\\n' ' '); " +
            "WS_JSON=$(" + root.wmMsg + " -t get_workspaces 2>/dev/null || echo '[]'); " +
            "FOCUSED=$(echo \"$WS_JSON\" | sed 's/},{/}\\n{/g' | grep '\"focused\":true' | sed 's/.*\"name\":\"\\([^\"]*\\)\".*/\\1/'); " +
            "WS_NAMES=$(echo \"$WS_JSON\" | sed 's/},{/}\\n{/g' | sed -n 's/.*\"name\":\"\\([^\"]*\\)\".*/\\1/p'); " +
            "printf '{\"projects\":['; SEP=''; " +
            "for p in $PROJECTS; do " +
            "  MATCHED=$(echo \"$WS_NAMES\" | grep -E \"^${p}$|^${p}_[0-9]+$\" | sed 's/.*/\"&\"/' | tr '\\n' ',' | sed 's/,$//'); " +
            "  printf '%s{\"name\":\"%s\",\"workspaces\":[%s]}' \"$SEP\" \"$p\" \"$MATCHED\"; SEP=','; " +
            "done; " +
            "printf '],\"focused\":\"%s\"}' \"$FOCUSED\""
        ]
        stdout: SplitParser {
            onRead: data => { root._projectsBuffer += data }
        }
        onExited: {
            try {
                var data = JSON.parse(root._projectsBuffer)
                // Determine focused project to filter out
                var focused = data.focused || ""
                var focusedProject = ""
                for (var i = 0; i < data.projects.length; i++) {
                    var p = data.projects[i]
                    if (focused === p.name) { focusedProject = p.name; break }
                    for (var j = 0; j < p.workspaces.length; j++) {
                        if (p.workspaces[j] === focused) { focusedProject = p.name; break }
                    }
                    if (focusedProject) break
                }
                // Filter out current project
                var filtered = []
                for (var k = 0; k < data.projects.length; k++) {
                    if (data.projects[k].name !== focusedProject)
                        filtered.push(data.projects[k])
                }
                root.projectsAll = filtered
            } catch(e) {
                root.projectsAll = []
            }
            root._projectsBuffer = ""
            overlay.visible = true
            Qt.callLater(function() { projectsCombo.forceFocus() })
        }
    }

    Process {
        id: projectsWmProc
        running: false
    }

    function projectsShow() {
        _projectsBuffer = ""
        mode = "projects"
        overlay.width = DialogTheme.width
        if (Kwi3Client.available) {
            kwi3ProjectsRegistryScanner.running = true
        } else if (root._kwi3Gap) {
            // kwi3-tkg: mid-reconnect — see switcherShow()'s own comment.
            console.log("[Overlay] projectsShow: dropped scan (Kwi3Client reconnecting)")
        } else {
            projectsScanner.running = true
        }
    }

    // kwi3-55l.16: every kwi3-path workspace.focus/rename call below used to
    // pass `function () {}` as its callback — cb(err, result), so a real RPC
    // ERROR (a stale con id after a race with a destroy, a rejected param
    // shape, anything rpc.js itself refuses) was silently swallowed with no
    // trace anywhere: Kwi3Client itself only logs the special "not
    // connected" case, and the caller here discarded everything else. Enter
    // would still look like it worked (the picker closes either way - see
    // hide() below) while nothing happened on kwi3. This helper is the one
    // place that now gets told.
    function _kwi3LogFailure(tag, method, params) {
        return function (err) {
            if (err) {
                console.warn("[Overlay] " + tag + ": " + method + " " +
                    JSON.stringify(params) + " failed: " + JSON.stringify(err))
            }
        }
    }

    // Confirm handler — receives the selected project ROW OBJECT from Combo.
    function projectsSwitch(p) {
        if (p) {
            var wsName = p.workspaces.length > 0 ? p.workspaces[0] : p.name
            if (Kwi3Client.available) {
                Kwi3Client.call("workspace.focus", { name: wsName },
                    root._kwi3LogFailure("projectsSwitch", "workspace.focus", { name: wsName }))
            } else if (root._kwi3Gap) {
                // kwi3-tkg: mid-reconnect — see switcherFocus()'s own
                // comment. Drop rather than run `wmMsg workspace <name>`
                // against whatever (if anything) it finds.
                console.log("[Overlay] projectsSwitch: dropped (Kwi3Client reconnecting)")
            } else {
                projectsWmProc.command = [root.wmMsg, "workspace", wsName]
                projectsWmProc.running = true
            }
        }
        hide()
    }

    // Alt-confirm handler (Shift+Enter) — receives the selected project ROW.
    function projectsNew(p) {
        if (p) {
            if (Kwi3Client.available) {
                root._kwi3ProjectsNew(p)
            } else if (root._kwi3Gap) {
                // kwi3-tkg: mid-reconnect — see switcherFocus()'s own
                // comment. Drop rather than run the rename/create wmMsg
                // chain against whatever (if anything) it finds.
                console.log("[Overlay] projectsNew: dropped (Kwi3Client reconnecting)")
            } else {
                if (p.workspaces.length === 0) {
                    projectsWmProc.command = [root.wmMsg, "workspace", p.name]
                } else {
                    // Rename bare name to _1 if needed, then create next index
                    var cmds = []
                    var hasBare = false
                    var maxIdx = 0
                    for (var i = 0; i < p.workspaces.length; i++) {
                        if (p.workspaces[i] === p.name) hasBare = true
                        var m = p.workspaces[i].match(new RegExp("^" + p.name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + "_(\\d+)$"))
                        if (m) { var n = parseInt(m[1]); if (n > maxIdx) maxIdx = n }
                    }
                    if (hasBare) {
                        cmds.push(root.wmMsg + " rename workspace \\\"" + p.name + "\\\" to \\\"" + p.name + "_1\\\"")

                        if (maxIdx < 1) maxIdx = 1
                    }
                    var next = maxIdx + 1
                    cmds.push(root.wmMsg + " workspace " + p.name + "_" + next)
                    projectsWmProc.command = ["sh", "-c", cmds.join(" && ")]
                }
                projectsWmProc.running = true
            }
        }
        hide()
    }

    // kwi3 path: JSON params need no shell quoting (sp004 T14 edge case — the
    // \\\" escaping the i3-msg branch above still carries is gone here), and
    // the rename is awaited before the create/focus step fires, so the two
    // RPC calls always reach the wire in that order — never fired in
    // parallel and left to race.
    function _kwi3ProjectsNew(p) {
        if (p.workspaces.length === 0) {
            Kwi3Client.call("workspace.focus", { name: p.name },
                root._kwi3LogFailure("projectsNew", "workspace.focus", { name: p.name }))
            return
        }
        var hasBare = false
        var maxIdx = 0
        var re = new RegExp("^" + p.name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "_(\\d+)$")
        for (var i = 0; i < p.workspaces.length; i++) {
            if (p.workspaces[i] === p.name) hasBare = true
            var m = p.workspaces[i].match(re)
            if (m) { var n = parseInt(m[1]); if (n > maxIdx) maxIdx = n }
        }
        function focusNext() {
            var params = { name: p.name + "_" + (maxIdx + 1) }
            Kwi3Client.call("workspace.focus", params,
                root._kwi3LogFailure("projectsNew", "workspace.focus", params))
        }
        if (hasBare) {
            if (maxIdx < 1) maxIdx = 1   // the rename below claims _1
            var bareRows = root._kwi3Workspaces.filter(function (w) { return w.name === p.name })
            if (bareRows.length > 0) {
                var renameParams = { id: bareRows[0].id, name: p.name + "_1" }
                Kwi3Client.call("workspace.rename", renameParams, function (err) {
                    // Logged, not fatal to the chain: focusNext() still runs
                    // on a failed rename, exactly as it always has - only
                    // the silence around the failure is what changed here.
                    root._kwi3LogFailure("projectsNew", "workspace.rename", renameParams)(err)
                    focusNext()
                })
                return
            }
        }
        focusNext()
    }

    // ── IPC ──

    IpcHandler {
        target: "launcher"
        function toggle() {
            if (overlay.visible && root.mode === "launcher") root.hide()
            else root.launcherShow()
        }
    }

    IpcHandler {
        target: "switcher"
        function toggle() {
            if (overlay.visible && root.mode === "switcher") root.hide()
            else root.switcherShow()
        }
        function next() {
            if (root.mode === "switcher") {
                root.switcherNext()
            } else {
                root.switcherShow()
            }
        }
        function prev() {
            if (root.mode === "switcher") {
                root.switcherPrev()
            } else {
                root.switcherShow()
            }
        }
        function confirm() {
            root.switcherCommit()
        }
        function cancel() {
            root.hide()
        }
        function search() {
            // Sway path: Alt+Space is captured by the Windows host on WSLg
            // before sway sees it, so we expose a separate IPC entry that
            // a different bindsym (e.g. $mod+slash) can invoke to drop into
            // switcher-search.
            if (root.mode === "switcher" || root.mode === "switcher-search") {
                root.switcherSearchMode()
            } else {
                root.switcherShow()
                root.switcherSearchMode()
            }
        }
    }

    IpcHandler {
        target: "projects"
        function toggle() {
            if (overlay.visible && root.mode === "projects") root.hide()
            else root.projectsShow()
        }
    }

    // ── Single window ──

    Window {
        id: overlay
        visible: false
        width: DialogTheme.width
        height: sizer.windowHeight
        flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint
        color: Qt.platform.pluginName === "wayland" ? "transparent" : DialogTheme.bodyBg  // see FixedTopHeight
        title: (root.mode === "switcher" || root.mode === "switcher-search") ? "qs-switcher"
               : root.mode === "projects" ? "qs-projects" : "qs-launcher"

        // Explicit opaque background. Qt.Window has a `color` property but on
        // quickshell under X11 with FramelessWindowHint it isn't always honored
        // as the opaque clear color, leaving the ListView topMargin/bottomMargin
        // as transparent strips above/below the rows. A full-fill Rectangle is
        // cheap and removes the ambiguity.
        Rectangle {
            width: parent.width
            height: Math.min(parent.height, sizer.content)
            color: DialogTheme.bodyBg
            z: -1
        }

        onActiveChanged: {
            if (!active && visible && (root.mode === "launcher" || root.mode === "projects")) root.hide()
        }

        FixedTopHeight {                            // the input row never moves
            id: sizer
            window: overlay
            content: {
                if (root.mode === "launcher")
                    return launcherCombo.implicitHeight
                if (root.mode === "switcher" || root.mode === "switcher-search")
                    return switcherCombo.implicitHeight
                if (root.mode === "projects")
                    return projectsCombo.implicitHeight
                return 100
            }
            // plain switcher: no input row, its list only ever shrinks
            reserve: root.mode === "switcher" ? 0
                : DialogTheme.inputHeight + DialogTheme.maxRows * DialogTheme.rowHeight + DialogTheme.pad
            onClickedOutside: root.hide()
        }

        ReplaceOnScreenChange {                     // rotation / scale change
            window: overlay
            onReplacing: if (root.mode === "switcher" || root.mode === "switcher-search")
                overlay.width = root.switcherWidth
        }

        // ── Launcher UI (Combo) ──
        Combo {
            id: launcherCombo
            anchors.fill: parent
            visible: root.mode === "launcher"
            filterMode: "external"          // caller ranks; see launcherFiltered
            model: root.launcherFiltered
            textOf: (function(r) { return r.name })
            placeholder: "run"

            onConfirm: (row) => root.launcherLaunch(row.name)
            onCancel: () => root.hide()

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
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: DialogTheme.textLeftMargin
                        text: Fuzzy.highlight(row.name, row.indices)
                        textFormat: Text.RichText
                        color: DialogTheme.fg
                        font.family: DialogTheme.font
                        font.pixelSize: DialogTheme.fontSize
                        font.bold: isSelected
                        renderType: Text.NativeRendering
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.launcherLaunch(row.name)
                    }
                }
            }
        }

        // ── Switcher UI (Combo, filterMode "external") ──
        // The Combo owns the input bar, the row list frame, the index, and the
        // Enter/Esc/arrow contract; this scope keeps the dual-field (name OR ws)
        // scoring caller-side (switcherFiltered) and feeds it as the Combo model.
        // Plain mode: no input bar, floor of one row, no visible-row cap. Search
        // mode: input re-enabled, capped at DialogTheme.maxRows like the other
        // dialogs. The wrapping Item carries the two switcher-only key paths the
        // Combo does not model — the sway modifier-release commit and (sway)
        // Space-to-search — which bubble up from the focused Combo when unhandled.
        Item {
            id: switcherHost
            anchors.fill: parent
            visible: root.mode === "switcher" || root.mode === "switcher-search"

            // Space while the modifier is held drops into search. On X11 the
            // hotkeyd switcher layer grabs $mod+space and sends the `search`
            // IPC verb; this covers the sway/Qt-focused path, and on X11 it
            // also catches a bare Space once the layer has handed off. Guarded
            // to plain mode so Space types normally once searching.
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Space && root.mode === "switcher") {
                    root.switcherSearchMode()
                    event.accepted = true
                }
            }
            // Sway path: releasing the modifier (Alt, the sway $mod) while the
            // switcher is up commits the selection. On X11 hotkeyd owns that
            // edge and sends `confirm` over IPC; under Wayland the compositor
            // delivers the release to the focused surface, so it bubbles here.
            Keys.onReleased: event => {
                if (!root.isSway) return
                if (event.key === Qt.Key_Alt || event.key === Qt.Key_AltGr ||
                    event.key === Qt.Key_Meta ||
                    event.key === Qt.Key_Super_L || event.key === Qt.Key_Super_R) {
                    if (root.mode === "switcher" && overlay.visible)
                        root.switcherCommit()
                    event.accepted = true
                }
            }

            Combo {
                id: switcherCombo
                anchors.fill: parent
                filterMode: "external"          // caller pre-scores; see switcherFiltered
                comboWidth: root.switcherWidth  // documented caller-side switcher width
                model: root.switcherFiltered
                textOf: (function(r) { return r.name })
                placeholder: "search windows"
                inputVisible: root.mode === "switcher-search"
                minVisibleRows: root.mode === "switcher-search" ? 0 : 1
                maxVisibleRows: root.mode === "switcher-search" ? DialogTheme.maxRows : -1

                onConfirm: (row) => root.switcherFocus(row)
                onCancel: () => root.hide()

                delegate: Component {
                    Rectangle {
                        anchors.fill: parent
                        color: isSelected ? DialogTheme.inputBg : "transparent"

                        Rectangle {
                            visible: isSelected
                            width: 4; height: parent.height
                            color: row.urgent ? DialogTheme.urgent : DialogTheme.accent
                        }

                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: DialogTheme.textLeftMargin
                            anchors.right: wsText.left
                            anchors.rightMargin: 8
                            // Caller-side highlight off the dual-field indices
                            // (external mode: Combo's matchIndices is empty).
                            text: (root.mode === "switcher-search" && row.nameIndices && row.nameIndices.length > 0)
                                  ? Fuzzy.highlight(row.name, row.nameIndices) : row.name
                            textFormat: root.mode === "switcher-search" ? Text.RichText : Text.PlainText
                            color: row.focused ? DialogTheme.muted : DialogTheme.fg
                            font.family: DialogTheme.font
                            font.pixelSize: DialogTheme.fontSize
                            font.bold: isSelected
                            renderType: Text.NativeRendering
                            elide: Text.ElideRight
                        }

                        Text {
                            id: wsText
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.right: parent.right
                            anchors.rightMargin: 8
                            text: (root.mode === "switcher-search" && row.wsIndices && row.wsIndices.length > 0)
                                  ? Fuzzy.highlight(row.ws, row.wsIndices) : row.ws
                            textFormat: root.mode === "switcher-search" ? Text.RichText : Text.PlainText
                            color: DialogTheme.muted
                            font.family: DialogTheme.font
                            font.pixelSize: DialogTheme.fontSize
                            renderType: Text.NativeRendering
                        }

                        MouseArea {
                            anchors.fill: parent
                            // adr0010: focus the clicked ROW's con id directly.
                            onClicked: root.switcherFocus(row)
                        }
                    }
                }
            }
        }

        // ── Projects UI (Combo) ──
        Combo {
            id: projectsCombo
            anchors.fill: parent
            visible: root.mode === "projects"
            model: root.projectsAll
            altConfirmEnabled: true               // Shift+Enter → projectsNew
            placeholder: "project"

            onConfirm: (row) => root.projectsSwitch(row)
            onConfirmAlt: (row) => root.projectsNew(row)
            onCancel: () => root.hide()

            delegate: Component {
                Rectangle {
                    anchors.fill: parent
                    color: isSelected ? DialogTheme.inputBg : "transparent"

                    Rectangle {
                        visible: isSelected
                        width: 4; height: parent.height
                        color: DialogTheme.accent
                    }

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        anchors.left: parent.left
                        anchors.leftMargin: DialogTheme.textLeftMargin
                        anchors.right: parent.right
                        anchors.rightMargin: 8
                        spacing: 8

                        Text {
                            text: Fuzzy.highlight(row.name, matchIndices)
                            textFormat: Text.RichText
                            color: DialogTheme.fg
                            font.family: DialogTheme.font
                            font.pixelSize: DialogTheme.fontSize
                            font.bold: isSelected
                            renderType: Text.NativeRendering
                        }

                        Text {
                            text: row.workspaces.length > 0 ? "[" + row.workspaces.join(", ") + "]" : ""
                            color: DialogTheme.muted
                            font.family: DialogTheme.font
                            font.pixelSize: DialogTheme.fontSize
                            renderType: Text.NativeRendering
                            elide: Text.ElideRight
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: root.projectsSwitch(row)
                    }
                }
            }
        }
    }
}
