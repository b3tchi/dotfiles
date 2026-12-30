import Quickshell
import Quickshell.I3
import Quickshell.Io
import Quickshell.Services.SystemTray
import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import "./Common"

PanelWindow {
    id: root

    // ---------------------------------------------------------- notifications ---
    // Read-only consumer of the notif-service daemon's live-state file
    // (sp019 Task 4, dotfiles-c5fd.4). The daemon
    // (quickshell/notif/shell.qml, Task 2) is the ONLY NotificationServer
    // left in this repo — every bar just tails its state file, the same
    // daemonMode source-model already used for qs-stats below. relativeTime
    // moved here from the old per-bar shell.qml host (it belongs wherever
    // the epoch -> "-Ns"/"-Nm"/"HH:MM" text is actually rendered).
    property int notifCount: 0
    property string notifText: ""
    property int notifSeq: 0
    property bool hasCritical: false

    function relativeTime(ms) {
        var s = Math.floor((Date.now() - ms) / 1000)
        if (s < 60) return "-" + s + "s"
        var m = Math.floor(s / 60)
        if (m < 60) return "-" + m + "m"
        var d = new Date(ms)
        return ("0" + d.getHours()).slice(-2) + ":" + ("0" + d.getMinutes()).slice(-2)
    }

    readonly property string notifFile: Quickshell.env("QS_NOTIF_FILE")
        || ((Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/qs-notif.state")
    readonly property string notifFifo: Quickshell.env("QS_NOTIF_FIFO")
        || ((Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/qs-notif.cmd")

    // Fields for the state-file rewrite CURRENTLY being read: the daemon
    // always writes count/critical/seq/last as four separate lines in that
    // fixed order (qs-notif-store.sh's `state` verb), but `-F` delivers
    // them to this Process as four separate reads. Committing notifSeq and
    // notifText together only once the LAST line arrives (always "last",
    // always the final line the store writes) means the seq-bump check
    // right below always sees THIS rewrite's own new text, never the
    // previous one's — count/critical have no such ordering hazard (they
    // gate nothing) and are set immediately, idempotently, per line.
    property int _notifPendingSeq: 0

    // No daemon probe/retry here (unlike qs-stats' daemonMode): an absent
    // state file simply feeds nothing and the bar boots clean — count 0,
    // no ticker, muted-grey bell.
    Process {
        id: notifFeedProc
        running: true
        // -F follows across the daemon's atomic tmp+rename swaps and
        // re-emits the whole (complete-state) file each time; every set
        // below is idempotent, so a mid-swap re-read is harmless.
        command: ["sh", "-c", "exec tail -n +1 -F " + root.notifFile + " 2>/dev/null"]
        stdout: SplitParser {
            onRead: data => {
                var line = data.trim()
                var sp = line.indexOf(" ")
                if (sp < 0) return
                var key = line.substring(0, sp)
                var rest = line.substring(sp + 1)
                if (key === "count") {
                    root.notifCount = parseInt(rest, 10) || 0
                } else if (key === "critical") {
                    root.hasCritical = (rest.trim() === "1")
                } else if (key === "seq") {
                    root._notifPendingSeq = parseInt(rest, 10) || 0
                } else if (key === "last") {
                    // Only the FIRST tab splits epoch from text — a stray
                    // literal tab further into the text stays part of it.
                    var tab = rest.indexOf("\t")
                    if (tab < 0) return
                    var epoch = parseInt(rest.substring(0, tab), 10)
                    var text = rest.substring(tab + 1)
                    var newText = isNaN(epoch) ? text : (root.relativeTime(epoch * 1000) + "  " + text)
                    var seqChanged = root._notifPendingSeq !== root.notifSeq

                    root.notifText = newText
                    root.notifSeq = root._notifPendingSeq

                    // Only a CHANGED seq restarts the ticker — a
                    // dismiss/staterefresh rewrite that keeps the same seq
                    // re-asserts the same properties without a second
                    // animation (seq-gate-no-double-ticker).
                    if (seqChanged && newText !== "") {
                        tickerAnim.stop()
                        root.tickerActive = true
                        tickerStartDelay.restart()
                    }
                }
            }
        }
        onExited: notifFeedRestart.restart()
    }
    Timer { id: notifFeedRestart; interval: 2000; onTriggered: notifFeedProc.running = true }

    // Ticker click and bell click both ask the daemon to drop the newest
    // tracked notification — a one-shot fire-and-forget FIFO write (the
    // volToggleMute pattern further down). `timeout` bounds the open+write
    // so a dead daemon (no FIFO reader) never hangs this Process; the bell
    // count only decrements once the daemon's own state rewrite comes back
    // around through notifFeedProc above, never optimistically here.
    Process {
        id: notifDismiss
        command: ["timeout", "2", "sh", "-c",
            "printf '%s\\n' 'dismiss latest' > \"$1\" 2>/dev/null", "_", root.notifFifo]
    }
    function requestDismiss() { notifDismiss.running = true }

    // WM detection — sway uses same IPC as i3
    readonly property bool isSway: Session.isSway
    readonly property string wmMsg: isSway ? "swaymsg" : "i3-msg"

    // Per-session + per-screen widget density (Session.qml): gates the wide
    // stats block so a narrow xrdp viewport / small monitor stays uncluttered.
    // The bar's screen, by name: the machine file's "screens" key.
    readonly property string screenName: screen ? screen.name : ""
    readonly property string density: Session.densityFor(screenName, screen ? screen.width : 1920,
                                                         screen ? screen.height : 1080)
    readonly property bool showNet:  density === "full"
    readonly property bool netShown: !tickerActive && (netDown || (showNet && netVal !== ""))
    readonly property bool showDisk: density === "full"
    readonly property bool showCpu:  density !== "minimal"
    readonly property bool showRam:  density !== "minimal"

    // Ticker state
    property bool tickerActive: false

    Timer {
        id: tickerStartDelay
        interval: 0
        onTriggered: {
            tickerText.x = tickerArea.width
            tickerAnim.restart()
        }
    }

    // Bar sits at the top on every session type (desktop + phone).
    anchors {
        left: true
        right: true
        top: true
    }

    // X11 inset pill (rounded display corners): PanelWindow margins are a
    // Wayland/layer-shell feature and a NO-OP on X11, so instead the window
    // grows by the inset and the bar is drawn as an inset pill inside it.
    // The bar is anchored at the TOP; the bottom rounded-corner clearance
    // (Razr chin) is a separate strut-reserving panel — see BarChin.qml — so
    // app windows stay clear of the physical bottom corners while the bar
    // lives at the top. Only side/top insets shape the bar itself here.
    // Tunable via env: QS_BAR_INSET_SIDE / QS_BAR_INSET_TOP (bottom clearance
    // via QS_BAR_INSET_BOTTOM is consumed by BarChin). With QS_BAR_INSET_AUTO=1
    // the inset engages only while the viewport is phone-shaped (taller than
    // 2:1) — reactive to screen size, so an xrdp reconnect from a monitor
    // client flattens everything without a restart.
    readonly property bool insetOn: Session.insetActive(screenName,
        screen ? screen.width : 1920, screen ? screen.height : 1080)
    readonly property int insetSide:   insetOn ? Session.insetFor(screenName, "Side") : 0
    readonly property int insetTop:    insetOn ? Session.insetFor(screenName, "Top") : 0
    readonly property bool inset: insetSide > 0 || insetTop > 0

    // A cutout in the top half of the screen (the machine file's "panel":
    // a front camera hole) is hidden in the top bar: the row moves down
    // until it ends level with the hole's bottom (topShift), black above
    // it, so no tile is under the hole and the row keeps the desktop's
    // spacing to the tiles below.
    readonly property var cutouts: Session.cutoutsFor(screenName, screen ? screen.width : 0)
    readonly property var topHole: {
        var sh = screen ? screen.height : 0
        var h = null
        for (var i = 0; i < cutouts.length; i++) {
            var c = cutouts[i]
            if (c.y + c.h / 2 > sh / 2) continue
            if (!h) { h = { x0: c.x, y0: c.y, x1: c.x + c.w, y1: c.y + c.h }; continue }
            h = { x0: Math.min(h.x0, c.x), y0: Math.min(h.y0, c.y),
                  x1: Math.max(h.x1, c.x + c.w), y1: Math.max(h.y1, c.y + c.h) }
        }
        return h
    }
    readonly property int topRowH: Kwi3Grid.active ? Kwi3Grid.rowHeight : barHeight
    readonly property int topShift: topHole
        ? Math.max(0, Math.ceil(topHole.y1) - topRowH - margins.top - insetTop) : 0

    // sp004 Task 13 (kwi3-234.13; ft008 kwi3-grid-feed): under kwi3 the bar's
    // own height, band and exclusive zone come off Kwi3Grid instead of
    // Session's literals — Kwi3Grid.active stays false for every session
    // this spec does not touch (no $KWI3SOCK), so Session's height is still
    // exactly what renders there (AC3).
    readonly property int barHeight: Session.heightFor(screenName)
    implicitHeight: topRowH + insetTop + topShift

    // Phone (sxmo, sway/Wayland): floating pill at the top via real
    // layer-shell margins; desktop (i3/sway): full-width top bar. On X11 use
    // QS_BAR_INSET_* instead.
    //
    // kwi3 (kwi3-55l.17, Jan: "1/2 gap then bar then 1/2 gap"): the bar is
    // the vertical exception to the tile gap rule - half the visible tile
    // gap above it, the bar, the other half below it, then the first
    // titlebar. kwi3 serves the top half as grid.get's `edgeMargin` (the
    // spare pixel of an odd module goes above), and Quickshell's X11
    // PanelWindow places the window that far down (it did for i3kwin/bar,
    // kwi3-12f, and bar-follows-focus-x11-e2e.sh reads the y back off the
    // server). The strut stays exclusiveZone = `reserve` below, measured
    // from the screen edge, so the tiles do not move; the bottom half is
    // simply what is left between the bar and kwi3's own top margin.
    readonly property bool isPhone: Session.isPhone
    // QS_BAR_SPLIT / the machine file's "split" (the phone): the left part - workspace tabs and the mode
    // strip - lives in a second bar at the bottom of the screen (bottomBar
    // below). Its tab row is one titlebar row; above it, like above the top
    // bar, a band of edgeMargin px holds the focused tab's ring.
    readonly property bool split: Session.splitFor(screenName, screen ? screen.width : 0, screen ? screen.height : 0)
    readonly property int bottomRowH: Kwi3Grid.active ? Kwi3Grid.rowHeight : barHeight
    readonly property int bottomBandH: Kwi3Grid.active ? Kwi3Grid.edgeMargin : 0
    // Tiles end above the rounded bottom corners: the bottom bar plus the
    // margin kwi3 keeps above it (edgeMargin) reach up the corner's radius
    // at least - counting the bar alone wasted up to a row. Its row stays
    // right under the tiles, as on the desktop, with black below it down to
    // the screen's edge.
    readonly property int bottomBarH: Math.max(bottomBandH + bottomRowH,
        corner - (Kwi3Grid.active ? Kwi3Grid.edgeMargin : 0))
    readonly property int bottomBelow: bottomBarH - bottomBandH - bottomRowH

    // Rounded screen corners (Session.cornerFor: the radius in logical px,
    // from the panel's physical border-radius at the current scale). A row whose outer edge is `d` px in from the screen's
    // top or bottom edge keeps its ends this far in from the sides, so
    // nothing is drawn under the curve; whole cells on the grid.
    readonly property int corner: Session.cornerFor(screenName, screen ? screen.width : 0)
    function cornerClear(d) {
        if (corner <= 0 || d >= corner) return 0
        var dy = corner - d
        var c = corner - Math.sqrt(corner * corner - dy * dy)
        return onGrid ? Math.ceil(c / cellW - 0.001) * cellW : Math.ceil(c)
    }
    // The top bar's row starts margins.top + insetTop + topShift below the screen's
    // top edge; the bottom bar's row ends bottomBelow above the bottom edge.
    readonly property int topClear: cornerClear(margins.top + insetTop + topShift)
    // A top-bar end that would run into the hole stops short of it.
    function holeClear(fromLeft) {
        if (!topHole || !screen) return 0
        var w = screen.width
        var c = fromLeft ? topHole.x1 : w - topHole.x0
        if ((fromLeft ? topHole.x0 : w - topHole.x1) > w / 2) return 0
        c += onGrid ? cellW : 8
        return onGrid ? Math.ceil(c / cellW - 0.001) * cellW : Math.ceil(c)
    }
    readonly property int bottomClear: cornerClear(bottomBelow)
    // The left part (tabs, mode strip) and the clock's right edge.
    readonly property int leftPad: Math.max(Kwi3Grid.active ? Kwi3Grid.contentLeft : 8,
                                            split ? bottomClear : Math.max(topClear, holeClear(true)))
    // On kwi3 the clock ends where the tiles' columns do: kwi3 fits whole
    // cells between contentLeft and the same margin on the right, and a
    // screen that is not whole cells wide (540 at scale 2: 67.5) leaves the
    // rest at the right. A corner or hole clearance moves it whole cells in.
    readonly property int gridRightPad: {
        if (!Kwi3Grid.active || !onGrid || !screen) return 0
        var l = Kwi3Grid.contentLeft
        return screen.width - (l + Math.floor((screen.width - 2 * l) / cellW) * cellW)
    }
    readonly property int rightPad: {
        var clear = Math.max(topClear, holeClear(false))
        if (gridRightPad > 0)
            return gridRightPad + Math.ceil(Math.max(0, clear - gridRightPad) / cellW) * cellW
        return Math.max(onGrid ? cellW : 8, clear)
    }
    margins {
        top:   isPhone ? 20 : (Kwi3Grid.active ? Kwi3Grid.edgeMargin : 0)
        left:  isPhone ? 40 : 0
        right: isPhone ? 40 : 0
    }

    // The live screen width for dialogs (Common/ScreenSize.qml): this window
    // is compositor-sized across the output, so it follows a scale change
    // that Qt's own screen size misses.
    Binding {
        target: ScreenSize
        property: "width"
        value: root.width + root.margins.left + root.margins.right
        when: root.width > 0
    }

    // kwi3's own reserve already counts its margin band on top of the bar's
    // row (kwi3-at2's `reserve` field) — reusing it here rather than adding
    // the two ourselves keeps this bar and every tile agreeing with the same
    // one number kwi3 serves. -1 is PanelWindow's own "auto" (matches
    // implicitHeight), which is what every non-kwi3 session already got
    // before this property existed.
    //
    // Layer-shell (Wayland - kwi3 on KWin) counts the zone from the anchored
    // edge AFTER the margin, so `reserve` there would reserve the margin
    // twice (24 px for a 16 px reserve with an 8 px band); X11's strut is
    // measured from the screen edge and takes `reserve` as it is.
    exclusiveZone: Kwi3Grid.active
        ? (Qt.platform.pluginName === "wayland"
            ? Math.max(0, Kwi3Grid.reserve - margins.top) : Kwi3Grid.reserve)
          + topShift
        : -1

    readonly property color barColor: "#000000"
    // Black surround: blends into the Razr's bezel/chin so the pill reads as
    // floating on the hardware edge rather than on a colored strip.
    color: inset ? "#000000" : barColor

    readonly property string fontFamily: Kwi3Grid.active ? Kwi3Grid.fontFamily : "Iosevka Nerd Font"
    readonly property int fontSize: Kwi3Grid.active ? Kwi3Grid.fontPixelSize : Session.fontFor(screenName)
    // kwi3-55l.18: was Text.NativeRendering. Jan (3392, real use): "the
    // bar's font looks slightly bigger than the other fonts (kwi3 window
    // titlebars, terminal)". Both sides already share font.family/
    // font.pixelSize verbatim (core/defaults.js FONT_FAMILY/FONT_PIXEL_SIZE,
    // no point/pixel conversion anywhere) and paint the SAME logical
    // contentWidth either way — this was purely a rasterizer choice, and
    // i3kwin/chrome/Decoration.qml's titlebar text sets no renderType at
    // all (QtQuick's own default, Text.QtRendering). Measured (not
    // guessed): rendering the identical string/family/pixelSize/colour/
    // weight pair through a real X11 (xcb) backend and diffing the painted
    // pixels showed NativeRendering paints measurably more ink than
    // QtRendering on Jan's own focused palette (#fdf6e3 on #152024, bold) —
    // see test-bar-font-render.sh. Matching the chrome's implicit default
    // here is what makes the two agree.
    readonly property int nativeRender: Text.QtRendering

    // dotfiles-rlnv: kwi3's character cell (Kwi3Grid.moduleW x moduleH; 0 off
    // kwi3 where Kwi3Grid never activates). cellW > 0 => the right side (stats,
    // VOL/KBL, tray, bell, clock/date) is laid out in whole cells, like the
    // workspace tabs and the mode strip (dotfiles-puoh). 0 => today's pixel
    // sizes. Overridable so test-bar-grid.sh can exercise a grid: Kwi3Grid
    // itself is a real singleton fed by Kwi3Client. trayModel likewise: a
    // headless test has no StatusNotifierWatcher to populate SystemTray.items.
    property int cellW: Kwi3Grid.active ? Kwi3Grid.moduleW : 0
    property int cellH: Kwi3Grid.active ? Kwi3Grid.moduleH : 0
    readonly property bool onGrid: cellW > 0 && cellH > 0
    property var trayModel: SystemTray.items
    // Icons are the titlebar icon's size, moduleH - 2 (1 px margin each side,
    // as the titlebar has vertically), packed at pitch moduleH. Whole-cell
    // rounding is over the WHOLE tray block, not per icon (Jan, 2026-09-30),
    // so neighbours stay close: block = ceil(n * pitch / cellW) * cellW, the
    // spare split to its two ends. Off kwi3: 18 px slots, 14 px icons.
    readonly property int iconSlot: onGrid ? cellH : 18
    readonly property int iconSide: onGrid ? cellH - 2 : 14
    // Counted by the tray Repeater, never trayModel.length: SystemTray.items is
    // an ObjectModel (QAbstractListModel) with no `.length` (dotfiles-rlnv
    // rejection #1), and Repeater.count reads both a model and a JS array.
    readonly property int trayCount: root.tickerActive ? 0 : trayRep.count
    readonly property int trayBlockW: onGrid ? (trayCount > 0 ? Math.ceil(trayCount * iconSlot / cellW) * cellW : 0)
                                             : trayRow.width
    // A content width rounded UP to whole cells (never Kwi3Grid.cells(), which
    // rounds and can clip the last glyph); the content's own width off kwi3.
    function gw(w) { return onGrid ? Math.ceil(w / cellW - 0.001) * cellW : w }
    // A separator (always one " " / one cell now): n whole cells on kwi3, the font's own space off it.
    function gsep(n, w) { return onGrid ? n * cellW : w }

    // rightSide's segments, in Row order, and whether each is on screen
    // (dotfiles-hr1g). Separators are owned BY CONSTRUCTION: each segment has
    // only a LEADING separator, shown iff the segment is shown AND some
    // earlier segment is - never a trailing one. A hidden segment (a Text with
    // visible:false takes no Row space) therefore takes its one separator with
    // it, so two can never sit side by side ("RAM:47  VOL:" at density compact,
    // where HDD is hidden - Jan), and none ever sits at the Row's left edge.
    // The bell is always shown and closes the Row, so nothing trails it.
    readonly property var segShown: [
        netShown,                                       // 0 NET / OFFLINE
        showCpu && !tickerActive && cpuVal !== "?",     // 1 CPU
        showRam && !tickerActive && ramVal !== "?",     // 2 RAM
        showDisk && !tickerActive && diskVal !== "?",   // 3 HDD
        !tickerActive && volVal !== "",                 // 4 VOL
        !tickerActive && batVal !== "",                 // 5 BAT / CHR / CHARGED
        isSway && !tickerActive,                        // 6 KBL
        trayCount > 0,                                  // 7 tray (0 while ticker)
        true                                            // 8 bell
    ]
    function leadSep(i) {
        if (!segShown[i]) return false
        for (var j = 0; j < i; j++) if (segShown[j]) return true
        return false
    }

    // Workspaces sourced directly from i3 IPC (authoritative). Quickshell's
    // I3.workspaces ObjectModel was previously used as the data source, but it
    // does not always track `rename`/`empty`/`init` events fired by wm-state
    // restore — leaving stale entries (e.g. ghost `dotfiles-old`) in the bar
    // until quickshell restarts. Reading get_workspaces directly via i3-msg on
    // every workspace event matches what i3 actually has.
    property var sortedWorkspaces: []

    // Fetch full workspace records from i3 IPC. Re-runs on every workspace
    // event (subscribe stream below) plus a 2s safety-net timer.
    //
    // NOT under kwi3 (kwi3-234.18): the i3 feed - this, wsEventSub and the
    // mode subscription below - runs only while Kwi3Client.configured is
    // false, i.e. on i3/sway. Since sp004 Task 18 a kwi3 display has no i3
    // IPC socket, so every i3-msg these start there fails at once, and
    // wsEventSub's and the mode feed's `onExited: running = true` then
    // respawned i3-msg in a tight loop for the life of the bar (found by
    // sp004 T15 with $I3SOCK unset). `configured` ($KWI3SOCK set), not
    // `available`, because the socket being down - before the first connect,
    // or across a kwi3 restart - is exactly when these would spin. It is a
    // constant for the process's life, so the imperative restarts in
    // onExited below cannot drop a binding the way Overlay's windowSubscriber
    // once did (kwi3-234.14); each still asks the same question it starts on.
    Process {
        id: wsListProc
        running: !Kwi3Client.configured
        command: ["sh", "-c", root.wmMsg + " -t get_workspaces"]
        stdout: SplitParser {
            property string buf: ""
            onRead: data => { wsListProc.stdout.buf += data }
        }
        onExited: {
            try {
                var arr = JSON.parse(wsListProc.stdout.buf)
                arr.sort(function(a, b) { return a.num - b.num })
                var out = []
                for (var i = 0; i < arr.length; i++) {
                    var w = arr[i]
                    out.push({
                        name: w.name,
                        number: w.num,
                        focused: w.focused,
                        active: w.visible,
                        urgent: w.urgent,
                        wsId: w.id
                    })
                }
                root.sortedWorkspaces = out
            } catch (err) {}
            wsListProc.stdout.buf = ""
            if (!Kwi3Client.configured) { wsListTimer.restart() }
        }
    }
    Timer { id: wsListTimer; interval: 2000; onTriggered: wsListProc.running = !Kwi3Client.configured }

    // Refresh on every workspace event (init, focus, empty, urgent, rename, move, restored, reload)
    Process {
        id: wsEventSub
        running: !Kwi3Client.configured
        command: [root.wmMsg, "-t", "subscribe", "-m", '["workspace"]']
        stdout: SplitParser {
            onRead: data => wsListProc.running = true
        }
        onExited: running = !Kwi3Client.configured
    }

    // ---- kwi3 backend (sp004 Task 13, kwi3-234.13; ft008/ft010) -------------
    // Under Kwi3Client.available, workspace.list + events.subscribe replace
    // the i3-msg Processes above as the source of root.sortedWorkspaces.
    // Those Processes do not run at all on a kwi3 session (gated on
    // Kwi3Client.configured since kwi3-234.18, see wsListProc) and run
    // exactly as before on i3/sway (AC3, "the i3/sway path is untouched").
    // Same row shape either way ({name, number, focused, active, urgent,
    // wsId}) so the Repeater below reads one field set from either feed.
    function _kwi3Rows(list) {
        var out = []
        for (var i = 0; i < list.length; i++) {
            var w = list[i]
            out.push({
                name: w.name, number: w.num, focused: !!w.focused,
                active: !!w.visible, urgent: !!w.urgent, wsId: w.id
            })
        }
        out.sort(function (a, b) { return a.number - b.number })
        return out
    }

    function _kwi3Refresh() {
        Kwi3Client.call("workspace.list", undefined, function (err, res) {
            if (err || !res) { return }
            root.sortedWorkspaces = root._kwi3Rows(res)
        })
    }

    Connections {
        target: Kwi3Client
        function onAvailableChanged() {
            if (Kwi3Client.available) { root._kwi3Refresh() }
        }
    }

    Component.onCompleted: {
        // Deltas per ft010 (`workspace.focused/created/destroyed/urgent`):
        // any of them re-lists rather than patching in place, same policy
        // the i3-msg side takes with its own blunter "workspace" event.
        // `workspace.urgent` (kwi3-11m) is the fix for a real gap: before
        // this event existed, a workspace going urgent painted nothing here
        // until the next focus/create/destroy happened to re-list -
        // sometimes never, on a session sitting on one workspace.
        Kwi3Client.on("workspace.focused",   function () { root._kwi3Refresh() })
        Kwi3Client.on("workspace.created",   function () { root._kwi3Refresh() })
        Kwi3Client.on("workspace.destroyed", function () { root._kwi3Refresh() })
        Kwi3Client.on("workspace.urgent",    function () { root._kwi3Refresh() })
        // `workspace.renamed` (kwi3 v0.2.8, kwi3-xdac): a rename fires no
        // focus/create/destroy, so without this the label stayed stale.
        // Kwi3Client subscribes per name, so an older kwi3 that refuses this
        // one name loses nothing else (dotfiles-nxg4, PHASE 8 of the test).
        Kwi3Client.on("workspace.renamed",   function () { root._kwi3Refresh() })
        if (Kwi3Client.available) { root._kwi3Refresh() }
    }

    // ---- kwi3 whole-module tab sizing (kwi3-9ut rule) ------------------------
    // Every workspace tab is a whole number of module cells wide, and each
    // tab gets the cells its OWN label wants (see tabCellPlan below).
    //
    // kwi3-55l.16: kwi3-234.13 originally ported i3kwin/core/solver.js's
    // shareEqualCells here and divided sum(wants) equally among the tabs.
    // That equal-share rule belongs to kwi3's chrome (a tab GROUP's children
    // all share one tile's content width, and the chrome runs solver.js, not
    // this file); the bar has no fixed width to fill, so averaging handed a
    // short numeric workspace ("1") and a longer project name ("asahi") each
    // the MEAN of their wants, eliding the longer one (Jan, 3392). The
    // equal-share helper was removed with that fix - nothing here divides a
    // fixed total any more.

    // Cells one tab's own label wants: its rendered width, PLUS the census
    // badge beside it if one will actually show (kwi3-55l.16 - a real live
    // symptom, not a guess: a project's tab went from "…" elided to
    // showing ONLY its agent-count badge, e.g. a workspace named "asahi"
    // painting as "2", once that project had a live claude agent making
    // wsBadge visible. The delegate's own wsText.width formula already
    // subtracts `wsBadge.implicitWidth + wsLabel.spacing` from what it
    // hands the name - measuring only the raw name here and never
    // reserving that space up front is what let a NAME text collapse to a
    // width of zero the moment a badge appeared, at which point the name
    // paints nothing at all and the badge is the only thing left in the
    // tab), PLUS one module of padding each side (i3kwin/bar/shell.qml's
    // tabWidth(), same idea), capped at 40% of the bar's own width — same
    // cap shell.qml uses, converted to whole cells — so one long workspace
    // name cannot take over the bar (edge case: "a workspace name wider
    // than the bar").
    // The agent badge's text (dotfiles-pokv, Jan: "this ● needs width of 2
    // cells then 1 cell number if needed"): the dot alone for one agent,
    // "●N" - NO space character; the dot's own blank second cell is the gap -
    // for N > 1, nothing at all for none (the badge is hidden then). One
    // function for the delegate's wsBadge and _tabWantCells, so the tab is
    // always sized for exactly what is painted.
    function _badgeText(name) {
        var n = Census.totalFor(name)
        return n > 1 ? ("●" + n) : "●"
    }

    // Width the badge is DRAWN at. On the kwi3 grid: whole cells - the dot is
    // two cells whatever its font's exact advance, then one cell per digit of
    // the count. Off the grid: the natural text.
    function _badgeWidth(name) {
        var n = Census.totalFor(name)
        if (n <= 0) { return 0 }
        if (Kwi3Grid.active) {
            return (2 + (n > 1 ? String(n).length : 0)) * Kwi3Grid.moduleW
        }
        return kwi3TabMetrics.advanceWidth(root._badgeText(name))
    }

    function _tabWantCells(text) {
        var raw = kwi3TabMetrics.advanceWidth(text)
        if (Census.totalFor(text) > 0) {
            raw += root._badgeWidth(text) + 4 // wsLabel.spacing
        }
        // dotfiles-1ewf: label cells + TWO - the tab's own padding cell on
        // each side of its label. See tabGap.
        var want = Math.max(1, Math.ceil(raw / Kwi3Grid.moduleW)) + 2
        var cap = Math.max(1, Math.floor((root.width * 0.4) / Kwi3Grid.moduleW))
        return Math.min(want, cap)
    }

    FontMetrics {
        id: kwi3TabMetrics
        font.family: root.fontFamily
        font.pixelSize: root.fontSize
    }

    // dotfiles-1ewf (Jan, 2026-10-01; supersedes dotfiles-8luk's one-cell
    // spacing): `_name1_=selected2=_name3_` (_ a plain cell, = a highlighted
    // one). Each tab OWNS one padding cell (one space off the grid) on each
    // side of its label: tab = cell + label + cell, tabs abut (leftSide has
    // no padding of its own), so neighbouring labels are always TWO cells
    // apart and the first/last tab's own outer cell is the outer padding.
    // The focused tab's highlight (background + ring window) is EXACTLY its
    // own tab box - no overhang into a neighbour - so both of its padding
    // cells are highlighted and an unfocused tab's are plain. The label row
    // (name + badge) sits between the two padding cells, inside the box.
    // Clicks: a padding cell belongs to its own tab.
    //
    // Off the grid a "space" is measured with a Text of the tab labels' own
    // font (never FontMetrics.advanceWidth(" "), which read half of it here).
    Text {
        id: tabSpaceProbe
        visible: false
        text: " "
        font.family: root.fontFamily
        font.pixelSize: root.fontSize
        renderType: root.nativeRender
    }
    readonly property real tabGap: Kwi3Grid.active ? Kwi3Grid.moduleW
                                                   : tabSpaceProbe.implicitWidth

    // The plan every tab Rectangle below reads its width from: `cells[i]` is
    // one entry per row of root.sortedWorkspaces, in the SAME order —
    // index-aligned (the Repeater's own `index`), not name-keyed.
    //
    // kwi3-55l.16: `cells` IS `wants` — every tab gets exactly what its own
    // label needs (already in whole modules, already padded, already capped
    // at 40% of the bar by _tabWantCells), never less. There is no fixed
    // total to divide among tabs here (unlike the chrome's tab GROUP, where
    // every child shares one tile's content width) — sharing sum(wants)
    // equally among n tabs was the bug (see the section header above):
    // it silently elided any tab whose own want was above the average while
    // handing unused space to every tab below it. `wants` is kept as its own
    // array (not folded into `cells`) purely so a test hook can read what
    // each tab asked for without re-measuring text itself, and so the two
    // stay easy to compare directly. null, not an object with empty arrays,
    // when kwi3 is not the backend, so the pre-existing content-sized width
    // is untouched (AC3); empty arrays for zero workspaces (edge case: "0
    // workspaces reported" — the Repeater then simply has nothing to draw).
    readonly property var tabCellPlan: {
        if (!Kwi3Grid.active) { return null }
        var n = root.sortedWorkspaces.length
        if (n === 0) { return { wants: [], cells: [] } }
        var wants = []
        for (var i = 0; i < n; i++) {
            wants.push(root._tabWantCells(root.sortedWorkspaces[i].name))
        }
        return { wants: wants, cells: wants.slice() }
    }

    // ---- focused-tab / mode-segment highlight, drawn OUTSIDE this window
    // (kwi3-55l.20, extended kwi3-55l.24) ----
    // Jan, 3392 (.20): "bar workspace highlight should be above bar same as
    // is window highlight" / "workspace tab should be only top border" — NOT
    // a full ring (no side/bottom, no radius: a single top line has no
    // corners to round), a top border only, in the half-gap band above the
    // bar (kwi3-55l.17's 11px), spanning the focused tab's width. Mirrors a
    // window's own focus treatment: the titlebar keeps its own focused
    // colour (wsTab's existing "#152024" fill, unchanged) and the RING moves
    // outside the rect it decorates, exactly like core/solver.js draws a
    // tiled window's ring outside the tile rather than inside it.
    //
    // Jan, 3392 (.24): "good highlight and name of workspace looks good one
    // issue it is visible in resize/screenshot all this modes also these
    // modes should have similar highlight of to top". While a hotkeyd
    // mode/layer is up, `leftSide` (the workspace tabs, focusedTabScreenRect
    // included) is INVISIBLE (see `visible: root.currentMode === "default"`
    // above the Repeater) and ModeBar takes its place — but the ring window
    // below used to keep rendering over the now-hidden tab's old position
    // regardless, which is exactly the bug: a highlight floating over
    // nothing while the real content underneath it had moved to ModeBar.
    // `ringScreenRect` picks whichever of the two is the thing actually on
    // screen, and the Window below just follows it — one companion window,
    // never two.
    //
    // Absolute SCREEN coordinates, not an Item's local ones: the strip has
    // to occupy the gap ABOVE this window's own rect, which no Item inside
    // this window could ever paint into — see wsFocusHighlight below, a
    // second, override-redirect top-level window.
    function _ringOrigin() {
        // root.screen.geometry.x/y (QScreen's OWN geometry - its absolute
        // position on the virtual desktop; the attached `Screen` type's
        // virtualX/virtualY are a DIFFERENT, Item-only API and do not exist
        // on a plain Window.screen, which read back as NaN/null here the
        // first time this was measured) anchor this to the right monitor;
        // marginsTop is worked out from the SAME inputs the `margins {
        // top: ... }` group above uses, not read back off root.y/
        // root.margins.top - this PanelWindow positions itself through the
        // anchors/margins/exclusiveZone strut machinery, and on this X11
        // back-end neither of those properties tracks the actual placement
        // (found the hard way - the ring landed at the screen's absolute
        // top, 11px too high, every time this was measured against a real
        // host, margins.top included).
        var screenX = (root.screen && root.screen.geometry) ? root.screen.geometry.x : 0
        var screenY = (root.screen && root.screen.geometry) ? root.screen.geometry.y : 0
        var contentX = root.inset ? (root.insetSide + 10) : 0
        var marginsTop = root.isPhone ? 20 : (Kwi3Grid.active ? Kwi3Grid.edgeMargin : 0)
        if (root.split) {
            // The tabs' row sits bottomBelow above the screen's bottom; its band (the
            // bottom bar's first edgeMargin px) holds the ring.
            // the ShellScreen's own height: it has no `geometry` on X11
            var screenH = root.screen ? root.screen.height : 0
            return { x: screenX + contentX, y: screenY + screenH - root.bottomRowH - root.bottomBelow }
        }
        return { x: screenX + contentX, y: screenY + marginsTop + root.insetTop + root.topShift }
    }

    readonly property var focusedTabScreenRect: {
        if (!Kwi3Grid.active) { return null }
        var plan = root.tabCellPlan
        if (!plan || !plan.cells || plan.cells.length === 0) { return null }
        var idx = -1
        for (var i = 0; i < root.sortedWorkspaces.length; i++) {
            if (root.sortedWorkspaces[i].focused) { idx = i; break }
        }
        if (idx < 0 || idx >= plan.cells.length) { return null }
        var xOff = 0
        for (var j = 0; j < idx; j++) { xOff += plan.cells[j] * Kwi3Grid.moduleW }
        // dotfiles-1ewf: the ring is exactly the tab box (its own padding
        // cells included): tabs abut from contentLeft, so it starts at
        // contentLeft + xOff and is the tab's cells wide.
        // Same offsets leftSide/the content Item itself use to place the
        // first tab (root.inset's pill margin, root.insetTop) — worked out
        // here rather than read back off the Item, so this stays a plain
        // reactive property instead of an imperative mapToGlobal() call that
        // would not re-run when the tab layout changes under it.
        var origin = root._ringOrigin()
        return {
            x: origin.x + root.leftPad + xOff,
            y: origin.y,
            w: plan.cells[idx] * Kwi3Grid.moduleW
        }
    }

    // kwi3-55l.24: the mode segment's own screen rect, same band. Unlike the
    // tab case above, ModeBar (`mb` below) is a single real Item rather than
    // a Repeater of cells with a hand-tracked plan, so its own `x` (anchored,
    // kept in sync by the engine) is read directly rather than re-derived —
    // there is no separate "plan" to duplicate here the way tabCellPlan
    // exists for the workspace tabs.
    //
    // kwi3-55l.27 (Jan, 3392, verbatim): "green line above should have mode
    // to turn orange and display only above first label" — narrowed from
    // ModeBar's WHOLE rendered width (`mb.implicitWidth`, pill + gap + hints,
    // kwi3-55l.24's own span) to just the mode PILL — "the first label" —
    // `mb.pillWidth`, the pill Rectangle's own width exposed by ModeBar
    // itself (never re-measured here, for the same reason `mb.x` isn't).
    readonly property var modeSegmentScreenRect: {
        if (!Kwi3Grid.active) { return null }
        if (root.currentMode === "default" || !mb.visible) { return null }
        var origin = root._ringOrigin()
        return { x: origin.x + mb.x, y: origin.y, w: mb.pillWidth }
    }

    // Whichever of the two is the thing actually rendered where `leftSide`
    // used to be: the workspace tab at rest, the mode segment while a
    // hotkeyd layer/i3 mode is up. Never both — leftSide and ModeBar are
    // already mutually exclusive on `currentMode`, and this just follows.
    readonly property var ringScreenRect: root.currentMode === "default"
        ? root.focusedTabScreenRect : root.modeSegmentScreenRect

    // kwi3-55l.27 (Jan, 3392, verbatim): "in mode green should be hidden and
    // orange line should be at same height as is the green line" — same
    // single companion window (wsFocusHighlight below), same rows, but its
    // FILL now follows which of the two rects above is showing: the
    // workspace ring's own frame colour at rest, the mode pill's own accent
    // (ModeBarTheme.highlight, "the pill's own colour... exactly the colour
    // ModeBar uses for that stripe today" per this task) while a mode/layer
    // is up — never both, and never kwi3's window-focus-ring colour
    // (Kwi3Grid.frameColor / kwi3-55l.25's per-mode frame, a DIFFERENT ring
    // this task must stay independent of, per that task's own note). Read
    // directly off ModeBarTheme rather than duplicated as a literal here —
    // if ModeBar ever varies the accent per mode, this follows it for free.
    readonly property color ringColor: root.currentMode === "default"
        ? Kwi3Grid.frameColor : ModeBarTheme.highlight

    // ------------------------------------------------------- agent census ---
    // Per-project claude-agent counts (ft012 / `agent-census`), rendered as a
    // badge on the workspace tab that carries the same name. Workspace names
    // ARE project names here — tmux-start/i3 name a workspace after the
    // project — so the join is by name and nothing else; a workspace with no
    // matching census row simply gets no badge rather than a fabricated zero.
    //
    // The probe itself lives in the Census singleton (Common/Census.qml), NOT
    // here: shell.qml builds one Bar per screen, so a poller in this file ran
    // the census once per screen — twice on this single-monitor session, which
    // reports an inactive `xroot-0` output alongside the real one.

    // --- Mode tracking ---
    // `currentMode` is derived further down, from the i3 mode plus hotkeyd's
    // layer feed — there is no writable mode property any more.

    // i3 modes only — the ones i3 STILL owns after the sp020 T6 cutover:
    // `resize`, `screenshot`, and the `$mode_system` power menu. `binding` is
    // gone from the subscription because nothing reads it any more: the nav
    // layer left i3 entirely and reports its own state (see the layer feed
    // below).
    property string i3Mode: "default"
    // Not under kwi3 - kwi3 has no i3 binding modes and no i3 socket to ask
    // (see wsListProc for why this is `configured`, not `available`).
    Process {
        command: [root.wmMsg, "-t", "subscribe", "-m", '["mode"]']
        running: !Kwi3Client.configured
        stdout: SplitParser {
            onRead: data => {
                try {
                    var e = JSON.parse(data)
                    if (e.change !== undefined) root.i3Mode = e.change
                } catch(err) {}
            }
        }
        onExited: running = !Kwi3Client.configured
    }

    // --- Layer feed from hotkeyd (sp020 T7, ft011) ---
    //
    // What this replaces: the bar used to RECONSTRUCT the nav layer from side
    // effects of i3 binds. i3 cannot report a held modifier, so the mode bound
    // the raw Ctrl and Alt keycodes to `nop nav-move-on/off` markers purely to
    // make a binding event fire, and this file string-matched those commands,
    // corroborated them against the `mods` of ordinary binds, and ran a 120 ms
    // timer to guess when a release had been missed. Three mechanisms to answer
    // one question the WM could not be asked.
    //
    // Now the daemon owns the keys and simply says what state it is in, one JSON
    // line per change: {"layer":"nav","mod":"move"}. `mod` is "move", "resize"
    // or null. The 120 ms release guard still exists — xrdp's per-character
    // Shift synthesis did not go away — but it lives in the daemon, next to the
    // events it guards, instead of here.
    //
    // The reader is a tiny helper rather than socat (absent on this host) and it
    // EXITS when the socket goes away, per [[adr0014]]: this Process's restart
    // timer is the bounded respawn, so a missing daemon costs one process per
    // interval rather than a fork storm.
    property string daemonLayer: "default"
    property string daemonMod: ""

    // Overridable for the same reason QS_NOTIF_FILE / QS_STATS_FILE are: a
    // harness has to drive the reader in ITS OWN tree, not whatever happens to
    // be checked out at ~/.dotfiles. Without this the suite's layer assertions
    // silently read "default" — not because the bar is wrong, but because the
    // thing it spawned did not exist.
    //
    // QS_LAYER_FEED NAMES AN EXECUTABLE, NOT A SCRIPT (dotfiles-ylmp.16). It
    // used to be a path handed to a hardcoded `python3`; hotkeyd is Go now and
    // the reader is a subcommand of the daemon binary itself
    // (`hotkeyd state-tail`, cmd/hotkeyd/statetail.go — a drop-in for the
    // deleted state-tail.py, same argv contract, same one-line-per-change
    // output, same exit-when-the-socket-goes behaviour).
    //
    // The override therefore substitutes a BINARY and still receives
    // `state-tail` as argv[1], which is what lets quickshell/test-mode-bar.sh
    // point it at a counting shim that execs the real thing. Dropping the
    // interpreter from the command array is the whole point: with `python3`
    // hardcoded, no value of QS_LAYER_FEED could have named a compiled reader.
    readonly property string layerFeedCmd: Quickshell.env("QS_LAYER_FEED")
        || (Quickshell.env("HOME") + "/.dotfiles/hotkeyd/hotkeyd")

    Process {
        id: layerFeed
        command: [root.layerFeedCmd, "state-tail"]
        running: true
        stdout: SplitParser {
            onRead: data => {
                try {
                    var s = JSON.parse(data)
                    root.daemonLayer = s.layer ? String(s.layer) : "default"
                    root.daemonMod = s.mod ? String(s.mod) : ""
                } catch(err) {}
            }
        }
        onExited: {
            // No daemon (or it died): fall back to a plain bar rather than
            // freezing on the last layer we were told about.
            root.daemonLayer = "default"
            root.daemonMod = ""
            layerFeedRetry.restart()
        }
    }
    // Not while the screen is locked: kwi3-phone-session's lock-watch kills
    // hotkeyd on lock, so a retry every second would only respawn a
    // state-tail that exits at once, for as long as the lock is up. Unlock
    // (ScreenLock, D-Bus signal) starts the retries again; they keep going
    // each second until hotkeyd-loop has hotkeyd back.
    Timer { id: layerFeedRetry; interval: 1000; onTriggered: if (!ScreenLock.locked) layerFeed.running = true }
    Connections {
        target: ScreenLock
        function onLockedChanged() {
            if (!ScreenLock.locked && !layerFeed.running) layerFeedRetry.restart()
        }
    }

    // The mode the bar PAINTS: a daemon layer wins when one is active, otherwise
    // whatever i3 mode is up. The two cannot both be meaningful — a chord
    // belongs to exactly one grabber — and if they ever disagree, the daemon's
    // layer is the one whose keys are live under your fingers.
    readonly property string activeMode: daemonLayer !== "default" ? daemonLayer
                                       : ModeBarTheme.cameraActive ? "camera"
                                       : i3Mode

    // SILENT LAYERS READ AS "default" HERE (dotfiles-hwds.44), which is what
    // makes them cost the bar nothing. `currentMode` is not only the ModeBar's
    // input — the workspace strip, the notification ticker and the tray are all
    // gated on it being "default", so a layer that merely rendered an invisible
    // ModeBar would still blank half the bar for the length of the gesture.
    // $mod+w has to behave like $mod+d and $mod+p: open an overlay, leave the
    // bar alone.
    readonly property string currentMode: ModeBarTheme.silent(activeMode)
                                        ? "default" : activeMode
    readonly property bool inNavMode: daemonLayer === "nav"

    // Rendered layer name, straight from the feed. No sticky timer here: the
    // daemon publishes on CHANGE only and already absorbs the stray release, so
    // there is nothing left for the bar to debounce.
    readonly property string navLayerSticky: daemonMod === "move" ? "nav-move"
                                           : daemonMod === "resize" ? "nav-resize"
                                           : "nav"

    // --- System stats ---
    // Two modes:
    //   1. daemonMode (Termux/proot, native Linux with daemon): one machine-wide
    //      qs-stats-daemon rewrites a state file atomically; every session's bar
    //      (local + xrdp concurrently) follows it with `tail -F`. Lines are
    //      `cpu N`, `ram N`, `disk N`, `bat N STATUS`, `net IFACE [SSID]`,
    //      `vol N MUTE`. One fork total, no polling timers.
    //   2. fallback: existing per-widget Process+Timer polling chain.
    // daemonMode is decided at startup by daemonProbe (a few retries so a
    // daemon that's still booting isn't mistaken for absent); the polling
    // chains are gated on !daemonMode to silence them when the daemon is up.
    readonly property string statsFile: "/tmp/qs-stats"
    readonly property string daemonFile: Quickshell.env("QS_STATS_FILE") || "/tmp/qs-stats.state"
    property bool daemonMode: false
    property bool daemonProbed: false
    property int daemonProbeTries: 0
    property string cpuVal:  "?"
    property string ramVal:  "?"
    property string diskVal: "?"
    property string netVal:  ""
    // No default route. netDownState says why (daemon only; the polling
    // fallback just knows "none"): off (wifi button / rfkill), searching
    // (radio on, not associated), connecting (associated, awaiting DHCP),
    // none. An alert like MUTED: shown at every density, since a narrow bar
    // hiding NET is otherwise indistinguishable from being offline.
    property string netDownState: ""
    readonly property bool netDown: netDownState !== ""
    // off/none are OFFLINE (red, no label); searching/connecting are on their
    // way up, so they keep the NET: label and show in yellow.
    readonly property var netDownText: ({ off: "OFFLINE", none: "OFFLINE",
                                          searching: "searching", connecting: "connecting" })
    readonly property bool netPending: netDownState === "searching" || netDownState === "connecting"
    function isNetDownState(v) { return netDownText.hasOwnProperty(v) }
    property string volVal:  ""
    property bool volMuted: false
    property string batVal:  ""
    property string batStatus: ""

    // The state file outlives the daemon (a dead daemon leaves it non-empty),
    // so the probe also asks whether the process is alive. The file's mtime is
    // no liveness signal: the daemon skips rewrites while values are unchanged.
    // No pgrep -> liveness unknown, trust the file as before.
    Process {
        id: daemonProbe
        running: true
        command: ["sh", "-c", "[ -s " + root.daemonFile + " ] && " +
            "{ ! command -v pgrep >/dev/null 2>&1 || pgrep -x qs-stats-daemon >/dev/null 2>&1; } " +
            "&& echo yes || echo no"]
        stdout: SplitParser {
            onRead: data => {
                if (data.trim() === "yes") {
                    root.daemonMode = true
                    root.daemonProbed = true
                } else if (root.daemonProbed) {
                    root.daemonMode = false    // daemon died — polling until it is back
                } else if (root.daemonProbeTries < 5) {
                    root.daemonProbeTries++
                    daemonProbeRetry.restart()
                } else {
                    root.daemonProbed = true   // no daemon — polling fallback
                }
            }
        }
    }
    Timer { id: daemonProbeRetry; interval: 2000; onTriggered: daemonProbe.running = true }
    // Keep probing once decided: a daemon that dies mid-session would else
    // freeze the bar on its last state (clicks act, the widgets never move);
    // one that starts later is picked up again. Skipped while the screen is
    // off (screenOn(): an in-process sysfs read, no fork); the first tick
    // after the screen is back probes again, as late as any 30 s tick.
    Timer { id: daemonWatch; interval: 30000; repeat: true; running: root.daemonProbed; onTriggered: if (root.screenOn()) daemonProbe.running = true }
    // The timers below assign `running`, which breaks the `!daemonMode`
    // bindings — so a mode flip restarts each side explicitly.
    onDaemonModeChanged: {
        feedProc.running = daemonMode
        if (!daemonMode) {
            statsProc.running = true
            netProc.running = true
            volProc.running = true
            batProc.running = true
        }
    }

    // Screen off -> the polling fallback stops. Each poll's timer asks
    // pollGate() before it spawns; while this bar's screen is off the chain
    // is left stopped (the Process's onExited never restarts its timer) and
    // pollResume, an in-process sysfs read with no fork, starts all four
    // again once the screen is back. Screen state: Common/ScreenPower.qml
    // (DRM dpms of this bar's output; outputs without one count as on).
    property bool pollPaused: false
    function screenOn() { return ScreenPower.on(root.screenName) }
    function pollGate() {
        if (root.daemonMode) return false
        if (screenOn()) return true
        root.pollPaused = true
        return false
    }
    Timer {
        id: pollResume
        interval: 2000; repeat: true
        running: root.pollPaused && !root.daemonMode
        onTriggered: {
            if (!root.screenOn()) return
            root.pollPaused = false
            statsProc.running = true
            netProc.running = true
            volProc.running = true
            batProc.running = true
        }
    }

    Process {
        id: feedProc
        running: root.daemonMode
        // -F follows across the daemon's atomic tmp+rename swaps and re-emits
        // the whole (complete-state) file each time; sets below are idempotent
        command: ["sh", "-c", "exec tail -n +1 -F " + root.daemonFile + " 2>/dev/null"]
        stdout: SplitParser {
            onRead: data => {
                var line = data.trim()
                var sp = line.indexOf(" ")
                if (sp < 0) return
                var key = line.substring(0, sp)
                var rest = line.substring(sp + 1)
                if (key === "cpu") {
                    root.cpuVal = rest + "%"
                } else if (key === "ram") {
                    root.ramVal = rest + "%"
                } else if (key === "disk") {
                    root.diskVal = rest + "%"
                } else if (key === "bat") {
                    var bs = rest.indexOf(" ")
                    if (bs < 0) { root.batVal = rest; root.batStatus = "" }
                    else { root.batVal = rest.substring(0, bs); root.batStatus = rest.substring(bs + 1) }
                } else if (key === "net") {
                    root.netDownState = root.isNetDownState(rest) ? rest : ""
                    root.netVal = root.netDown ? "" : rest
                } else if (key === "vol") {
                    var vs = rest.indexOf(" ")
                    if (vs < 0) { root.volVal = rest; root.volMuted = false }
                    else {
                        root.volVal = rest.substring(0, vs)
                        root.volMuted = (rest.substring(vs + 1).trim() === "yes")
                    }
                }
            }
        }
        onExited: { if (root.daemonMode) feedRestart.restart() }
    }
    Timer { id: feedRestart; interval: 2000; onTriggered: feedProc.running = root.daemonMode }

    Process {
        id: statsProc
        running: !root.daemonMode
        command: ["sh", "-c",
            "if [ -f " + root.statsFile + " ]; then cat " + root.statsFile + "; else " +
            "read _ a1 b1 c1 d1 e1 f1 g1 _ < /proc/stat; sleep 1; " +
            "read _ a2 b2 c2 d2 e2 f2 g2 _ < /proc/stat; " +
            "t1=$((a1+b1+c1+d1+e1+f1+g1)); t2=$((a2+b2+c2+d2+e2+f2+g2)); " +
            "dt=$((t2-t1)); di=$((d2-d1)); " +
            "echo $(( dt > 0 ? (dt-di)*100/dt : 0 )); " +
            "awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{printf \"%.0f\\n\", (t-a)/t*100}' /proc/meminfo; " +
            "df / | awk 'NR==2{gsub(/%/,\"\",$5); print $5}'; fi"]
        stdout: SplitParser {
            property int lineNum: 0
            onRead: data => {
                var v = data.trim()
                if (lineNum === 0) root.cpuVal = v + "%"
                else if (lineNum === 1) root.ramVal = v + "%"
                else if (lineNum === 2) root.diskVal = v + "%"
                lineNum++
            }
        }
        onExited: { statsProc.stdout.lineNum = 0; if (!root.daemonMode) statsTimer.restart() }
    }
    Timer { id: statsTimer; interval: 3000; onTriggered: if (root.pollGate()) statsProc.running = true }

    Process {
        id: netProc
        running: !root.daemonMode
        command: ["sh", "-c",
            "iwgetid -r 2>/dev/null && exit; " +
            // NetworkManager-only hosts (postmarketOS): the active wifi
            // connection's name (the SSID unless renamed); -t escapes ':' as '\:'
            "s=$(nmcli -t -f TYPE,STATE,CONNECTION dev 2>/dev/null | sed -n 's/^wifi:connected://p' | sed 's/\\\\//g' | head -n 1); " +
            "[ -n \"$s\" ] && echo \"$s\" && exit; " +
            "ip -brief addr | awk '!/^lo /{if($2==\"UP\"){print $1; f=1; exit}} END{if(!f) print \"none\"}'"]
        stdout: SplitParser {
            onRead: data => {
                var v = data.trim()
                root.netDownState = (v === "none") ? "none" : ""
                root.netVal = root.netDown ? "" : v
            }
        }
        onExited: { if (!root.daemonMode) netTimer.restart() }
    }
    Timer { id: netTimer; interval: 10000; onTriggered: if (root.pollGate()) netProc.running = true }

    Process {
        id: volProc
        running: !root.daemonMode
        command: ["sh", "-c",
            "pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -oP '\\d+(?=%)' | head -1; " +
            "pactl get-sink-mute @DEFAULT_SINK@ 2>/dev/null | grep -oP '(yes|no)'"]
        stdout: SplitParser {
            property int lineNum: 0
            onRead: data => {
                if (lineNum === 0) root.volVal = data.trim()
                else if (lineNum === 1) root.volMuted = (data.trim() === "yes")
                lineNum++
            }
        }
        onExited: { volProc.stdout.lineNum = 0; if (!root.daemonMode) volTimer.restart() }
    }
    Timer { id: volTimer; interval: 5000; onTriggered: if (root.pollGate()) volProc.running = true }

    // Click-driven controls — kept regardless of mode. The daemon will pick
    // up the state change via pactl subscribe and emit a fresh `vol` line.
    Process { id: volToggleMute; command: ["pactl", "set-sink-mute", "@DEFAULT_SINK@", "toggle"]; onExited: { if (!root.daemonMode) volProc.running = true } }
    Process { id: volUp; command: ["sh", "-c", "cur=$(pactl get-sink-volume @DEFAULT_SINK@ | grep -oP '\\d+(?=%)' | head -1); [ \"$cur\" -lt 100 ] && pactl set-sink-volume @DEFAULT_SINK@ +5%"]; onExited: { if (!root.daemonMode) volProc.running = true } }
    Process { id: volDown; command: ["pactl", "set-sink-volume", "@DEFAULT_SINK@", "-5%"]; onExited: { if (!root.daemonMode) volProc.running = true } }

    // The controls layer's live values (ModeBarTheme.controlValues, shown
    // by the controls panel below). Every hwctl step writes the one
    // KEY=VALUE it changed (volume=45%) to $XDG_RUNTIME_DIR/hwctl-changed;
    // while the layer is up the bar watches it (inotify) and shows that
    // value at once - no `hwctl show` run, so a key reads back in the
    // step's own time. A slow `hwctl show` poll still catches what changes
    // outside hwctl (a pactl call, the hardware wifi key).
    readonly property string ctlChangedPath:
        (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/hwctl-changed"
    // bumped by every applied step: a `hwctl show` that was already running
    // when one landed read the state before it, so its line is dropped
    property int ctlSeq: 0
    function ctlApply(line) {
        var v = Object.assign({}, ModeBarTheme.controlValues), f = line.trim().split(" "), n = 0
        for (var i = 0; i < f.length; i++) {
            var eq = f[i].indexOf("=")
            if (eq > 0) { v[f[i].slice(0, eq)] = f[i].slice(eq + 1); n++ }
        }
        if (n > 0) { ModeBarTheme.controlValues = v; root.ctlSeq++ }
    }
    // The panel opens on fresh values: hidden until the layer's first
    // `hwctl show` is in (~0.1 s), or after ctlOpenTimeout if show hangs.
    property bool ctlFresh: false
    onCurrentModeChanged: {
        if (currentMode === "controls") ctlOpenTimeout.restart()
        else { root.ctlFresh = false; ctlOpenTimeout.stop() }
    }
    Timer { id: ctlOpenTimeout; interval: 500; onTriggered: root.ctlFresh = true }
    // FileView watches an existing file only: make sure there is one
    Process {
        running: true
        command: ["sh", "-c", ": >>\"$1\"", "sh", root.ctlChangedPath]
        onExited: ctlChanged.reload()
    }
    FileView {
        id: ctlChanged
        path: root.ctlChangedPath
        watchChanges: true
        blockAllReads: true
        printErrors: false
        // `echo >file` fires twice (truncate, write): the empty read of the
        // first is no pairs, so it changes nothing. Applied with the panel
        // closed too (the volume keys step outside the layer), so it opens
        // closer to right.
        onFileChanged: {
            reload()
            root.ctlApply(text())
        }
    }
    Process {
        id: ctlProc
        property int startSeq: 0
        command: [Quickshell.env("HOME") + "/.local/bin/hwctl", "show"]
        onStarted: startSeq = root.ctlSeq
        stdout: SplitParser {
            // one line of KEY=VALUE pairs
            onRead: data => {
                if (ctlProc.startSeq !== root.ctlSeq) return   // a step landed meanwhile
                var v = {}, f = data.trim().split(" ")
                for (var i = 0; i < f.length; i++) {
                    var eq = f[i].indexOf("=")
                    if (eq > 0) v[f[i].slice(0, eq)] = f[i].slice(eq + 1)
                }
                ModeBarTheme.controlValues = v
                root.ctlFresh = true
            }
        }
    }
    Timer {
        interval: 2000; repeat: true; triggeredOnStart: true
        running: root.currentMode === "controls"
        onTriggered: if (!ctlProc.running) ctlProc.running = true
    }

    Process {
        id: batProc
        running: !root.daemonMode
        command: ["sh", "-c",
            // the first supply of type Battery: BAT0 on laptops,
            // qcom-battmgr-bat on the phone
            "for d in /sys/class/power_supply/*; do " +
            "[ \"$(cat $d/type 2>/dev/null)\" = Battery ] && { cat $d/capacity $d/status; break; }; done"]
        stdout: SplitParser {
            property int lineNum: 0
            onRead: data => {
                if (lineNum === 0) root.batVal = data.trim()
                else if (lineNum === 1) root.batStatus = data.trim()
                lineNum++
            }
        }
        onExited: { batProc.stdout.lineNum = 0; if (!root.daemonMode) batTimer.restart() }
    }
    Timer { id: batTimer; interval: 10000; onTriggered: if (root.pollGate()) batProc.running = true }

    // --- Keyboard layout (sway only — no per-input IPC on i3) ---
    // Track only real keyboards. Virtual keyboards (browsers, foot, etc.)
    // appear and disappear constantly and start with the default layout, so
    // taking the first input from get_inputs or reacting to every input event
    // makes the indicator flicker back to QWT unpredictably.
    property string kbdLayout: "us"

    function _setKbdFromName(name) {
        var s = (name || "").toLowerCase()
        root.kbdLayout = s.indexOf("dvorak") >= 0 ? "dvorak" : "us"
    }

    Process {
        id: kbdQueryProc
        running: root.isSway
        command: ["swaymsg", "-t", "get_inputs"]
        property string buf: ""
        stdout: SplitParser { onRead: data => { kbdQueryProc.buf += data } }
        onExited: {
            try {
                var arr = JSON.parse(kbdQueryProc.buf)
                for (var i = 0; i < arr.length; i++) {
                    var inp = arr[i]
                    if (inp.type === "keyboard" && inp.xkb_active_layout_name) {
                        root._setKbdFromName(inp.xkb_active_layout_name)
                        break
                    }
                }
            } catch(err) {}
            kbdQueryProc.buf = ""
        }
    }

    // Indicator owned by user click. xkb_layout events from sway fire on
    // every Shift press/release under WSLg/RDP — flickers — so we predict
    // locally instead of subscribing to xkb events.
    //
    // Absolute index (not `next`) + type:keyboard (not `*`) — under WSLg,
    // virtual keyboards spawn/despawn on focus changes and start at index 0,
    // so a `next` toggle on `*` would race the new keyboard and revert.
    Process { id: kbdApplyProc }
    function _applyKbdLayout() {
        // Under WSLg, sway's `xkb_switch_layout` flips its internal group
        // but clients don't re-render the keymap — they keep typing the
        // old layout. Replacing xkb_layout/xkb_variant outright forces sway
        // to emit a brand new keymap on wl_keyboard.keymap, which clients
        // do honor. The desired layout goes first so active index 0 (the
        // default on keymap regeneration) is the one we want. Both
        // entries remain `us` so sway-side keybinds keep working.
        //
        // The single-quoted argument is required because swaymsg's command
        // parser treats `,` as a chain separator unless the layout list is
        // double-quoted inside the command string.
        var variant = root.kbdLayout === "dvorak" ? "dvorak," : ",dvorak"
        var cmd =
            "swaymsg 'input type:keyboard xkb_layout \"us,us\"' && " +
            "swaymsg 'input type:keyboard xkb_variant \"" + variant + "\"'"
        kbdApplyProc.command = ["sh", "-c", cmd]
        kbdApplyProc.running = false
        kbdApplyProc.running = true
    }

    // Re-apply the user's chosen layout whenever a new keyboard appears.
    // Without this, focusing a Windows-host window spawns a fresh virtual
    // keyboard at layout 0, which becomes the active input source and
    // silently reverts the layout despite the indicator staying correct.
    Process {
        id: inputEventSub
        running: root.isSway
        command: ["swaymsg", "-t", "subscribe", "-m", '["input"]']
        stdout: SplitParser {
            onRead: data => {
                try {
                    var e = JSON.parse(data)
                    if (e.change === "added" && e.input && e.input.type === "keyboard") {
                        root._applyKbdLayout()
                    }
                } catch(err) {}
            }
        }
        onExited: running = true
    }

    // Window focus also resets layout under WSLg — new windows can pull a
    // fresh wlroots virtual keyboard at group 0 without firing an `input
    // added` event quickshell sees in time. Re-apply on every focus change.
    Process {
        id: windowEventSub
        running: root.isSway
        command: ["swaymsg", "-t", "subscribe", "-m", '["window"]']
        stdout: SplitParser {
            onRead: data => {
                try {
                    var e = JSON.parse(data)
                    if (e.change === "focus" || e.change === "new") {
                        root._applyKbdLayout()
                    }
                } catch(err) {}
            }
        }
        onExited: running = true
    }


    // Inset-pill background (X11 phone mode; invisible when inset is 0)
    Rectangle {
        visible: root.inset
        anchors.fill: parent
        anchors.leftMargin: root.insetSide
        anchors.rightMargin: root.insetSide
        anchors.topMargin: root.insetTop + root.topShift
        // Pill look only when inset from the sides; otherwise a flat top bar.
        radius: root.insetSide > 0 ? 12 : 0
        color: root.barColor
    }

    // --- Layout (using Row, not RowLayout — RowLayout leaks Text.color) ---
    Item {
        id: topContent
        anchors.fill: parent
        anchors.leftMargin: root.inset ? root.insetSide + 10 : 0
        anchors.rightMargin: root.inset ? root.insetSide + 10 : 0
        anchors.topMargin: root.insetTop + root.topShift

        // Left: workspaces + mode
        Row {
            id: leftSide
            objectName: "leftSide"
            parent: root.split && bottomBar.item ? bottomBar.item.content : topContent
            visible: root.currentMode === "default"
            // kwi3-2zj (carried from i3kwin/bar/shell.qml): the first tab
            // starts where the tiles' own titlebars do, or clear of a
            // rounded corner (leftPad).
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom
                      leftMargin: root.leftPad }
            spacing: 0

            Repeater {
                model: root.sortedWorkspaces

                Rectangle {
                    id: wsTab
                    required property var modelData
                    required property int index
                    // objectName purely for test introspection (test-kwi3-
                    // backend.sh PHASE 6), same convention as wsAgentBadge/
                    // notifTickerText below.
                    objectName: "wsTab"
                    // Under kwi3 the tab's width is the plan's, not its
                    // label's, so a label can be wider than its tab (a long
                    // name capped at 40% of the bar by _tabWantCells).
                    // wsText below elides to fit; the clip is the backstop so
                    // nothing - the badge included - ever paints onto the
                    // next tab. Off under i3/sway, where the tab is sized
                    // from its label and nothing can overflow (AC3).
                    // (dotfiles-1ewf: the clip is back - the highlight is
                    // exactly this box again, nothing overhangs it.)
                    clip: root.tabCellPlan !== null
                    // Padding cell + label + padding cell; see root.tabGap.
                    width: (root.tabCellPlan && root.tabCellPlan.cells
                            && index < root.tabCellPlan.cells.length)
                         ? root.tabCellPlan.cells[index] * Kwi3Grid.moduleW
                         : (wsLabel.implicitWidth + 2 * root.tabGap)
                    height: leftSide.height
                    color: "transparent"

                    // Focused tab uses the same highlight as the mod+d launcher
                    // input/selection (#152024, Overlay.qml). Exactly the tab
                    // box, both padding cells included (dotfiles-1ewf). Painted
                    // first, so the label is over it.
                    Rectangle {
                        objectName: "wsTabHighlight"
                        x: 0
                        width: wsTab.width
                        height: parent.height
                        color: modelData.urgent  ? "#cb4b16"
                             : modelData.focused ? "#152024"
                             : "transparent"
                    }

                    // Name + agent badge share one baseline-aligned Row, so the
                    // tab widens by exactly the badge and the name stays put.
                    Row {
                        id: wsLabel
                        objectName: "wsLabelRow"
                        // dotfiles-1ewf: one padding cell in, then centred
                        // (whole pixels, rounded DOWN so it never reaches the
                        // trailing padding cell) in the label cells between
                        // the two padding cells. An explicit x, not
                        // anchors.horizontalCenter, so the off-grid padding is
                        // exactly one space (dotfiles-8luk's finding). Off the
                        // grid the label cells are exactly the label: x is
                        // tabGap.
                        x: root.tabGap + Math.max(0, Math.floor(
                               (wsTab.width - 2 * root.tabGap - width) / 2))
                        anchors.bottom: parent.bottom
                        anchors.bottomMargin: 1
                        spacing: 4

                        Text {
                            id: wsText
                            objectName: "wsTabText"
                            text: modelData.name
                            // kwi3 only: at most the tab's whole-module width
                            // less its two padding cells (the same +2 cells
                            // _tabWantCells adds) and less the agent
                            // badge if it shows, elided at the right. Under
                            // i3/sway this is exactly implicitWidth, i.e. the
                            // Text's own default, so nothing changes there.
                            width: root.tabCellPlan
                                 ? Math.min(implicitWidth, Math.max(0,
                                       wsTab.width - 2 * Kwi3Grid.moduleW
                                       - (wsBadge.visible ? wsBadge.implicitWidth + wsLabel.spacing : 0)))
                                 : implicitWidth
                            elide: root.tabCellPlan ? Text.ElideRight : Text.ElideNone
                            // Focused/urgent tab bright; other project tabs dimmed.
                            color: (modelData.focused || modelData.urgent) ? "#fdf6e3" : "#707880"
                            font.family: root.fontFamily
                            font.pixelSize: root.fontSize
                            font.bold: modelData.focused
                            renderType: root.nativeRender
                        }

                        // Live-agent badge for the project this tab is named
                        // after: a dot, plus a digit ONLY once there is more
                        // than one agent. The dot carries the state (which is
                        // what you scan the bar for) and the digit carries the
                        // count (which you only need when it is not the obvious
                        // one) — a bare "1" on every busy tab is the same
                        // information as the dot, printed twice.
                        //
                        // Hidden at zero rather than rendered as "0": a
                        // permanent 0 on every tab trains the eye to skip the
                        // column the badge exists to draw it to.
                        Item {
                            id: wsBadge
                            objectName: "wsAgentBadge"
                            visible: Census.totalFor(modelData.name) > 0
                            // dotfiles-pokv: drawn width is whole cells on
                            // the kwi3 grid (dot = 2 cells, digits one cell
                            // each), the natural text off it.
                            property string text: root._badgeText(modelData.name)
                            // Where the count's own text starts, in cells
                            // after the dot's two (painted separately so the
                            // digit sits in ITS cell whatever the dot's
                            // advance is).
                            readonly property string countText: text.length > 1 ? text.substring(1) : ""
                            implicitWidth: root._badgeWidth(modelData.name)
                            width: implicitWidth
                            implicitHeight: wsBadgeDot.implicitHeight
                            height: implicitHeight
                            // Colour is the census's own priority (blocked >
                            // working > idle) and ignores focus/urgency, so the
                            // badge means the same thing on every tab.
                            Text {
                                id: wsBadgeDot
                                objectName: "wsAgentBadgeDot"
                                x: 0
                                text: "\u25CF"
                                color: Census.colorFor(modelData.name)
                                font.family: root.fontFamily
                                font.pixelSize: root.fontSize
                                font.bold: true
                                renderType: root.nativeRender
                            }
                            Text {
                                id: wsBadgeCount
                                objectName: "wsAgentBadgeCount"
                                x: Kwi3Grid.active ? 2 * Kwi3Grid.moduleW : wsBadgeDot.implicitWidth
                                visible: wsBadge.countText !== ""
                                text: wsBadge.countText
                                color: Census.colorFor(modelData.name)
                                font.family: root.fontFamily
                                font.pixelSize: root.fontSize
                                font.bold: true
                                renderType: root.nativeRender
                            }
                        }
                    }

                    // kwi3-55l.20 (Jan, 3392: "bar workspace highlight should
                    // be above bar same as is window highlight" / "workspace
                    // tab should be only top border"): the FOCUSED tab's own
                    // top-border ring moved OUTSIDE this window entirely, into
                    // the half-gap band above the bar - see wsFocusHighlight
                    // below, an override-redirect popup no Item inside this
                    // window could paint into. This strip now only marks a
                    // tab that is visible on another output but not focused
                    // here (unrelated to the ring).
                    Rectangle {
                        anchors { top: parent.top; left: parent.left; right: parent.right }
                        height: 2
                        color: (modelData.active && !modelData.focused) ? "#454948" : "transparent"
                    }

                    MouseArea {
                        // objectName: same test-introspection convention as
                        // the Rectangle's own wsTab above — lets PHASE 6
                        // invoke .clicked() directly, through the real
                        // handler, without a synthetic pointer event.
                        objectName: "wsTabClick"
                        anchors.fill: parent
                        onClicked: {
                            if (Kwi3Client.available) {
                                Kwi3Client.call("workspace.focus", { id: modelData.wsId })
                            } else {
                                I3.dispatch("workspace " + modelData.name)
                            }
                        }
                    }
                }
            }
        }

        // Mode-hint strip (name-pill + keyboard hints), extracted to the shared
        // ModeBar (sp018 / ft009). Same anchors + leftMargin as the old inline
        // overlay Row; the host keeps the mode-subscription Process above and
        // just feeds it root.currentMode.
        // "nav-move"/"nav-resize" are REGISTRY KEYS, not states anyone enters:
        // the daemon stays in layer "nav" for the whole gesture and reports the
        // held modifier alongside it. Swapping the string fed to ModeBar is how
        // each modifier's face becomes visible without widening ft009's
        // two-prop api_surface — the registry carries all three rows.
        ModeBar {
            // id (kwi3-55l.24): read directly by modeSegmentScreenRect above
            // (`mb.x`/`mb.implicitWidth`) — the mode-highlight window needs
            // to know exactly where this renders, the same way the tab
            // Repeater's own geometry feeds focusedTabScreenRect.
            id: mb
            parent: root.split && bottomBar.item ? bottomBar.item.content : topContent
            anchors { left: parent.left; top: parent.top; bottom: parent.bottom
                      leftMargin: root.leftPad }
            mode: root.inNavMode ? root.navLayerSticky
                : root.currentMode === "controls" && (root.daemonMod === "reverse" || root.daemonMod === "reverse-shift") ? "controls-reverse"
                : root.currentMode === "camera" && (root.daemonMod === "reverse" || root.daemonMod === "reverse-shift") ? "camera-reverse"
                : root.currentMode
            fontSize: root.fontSize
        }

        // Notification ticker — between workspaces and bell/date
        // dotfiles-1ewf (supersedes dotfiles-52vu's left edge): the ticker is
        // just another item. On the grid it starts ONE plain cell after the
        // last tab's own trailing padding cell (leftMargin = one cell), so
        // last label -> ticker is two cells, focused or not, exactly like
        // label -> label. Right: one cell before rightSide (the bell),
        // unchanged. Off the grid the old 8/4 px margins stay.
        Rectangle {
            id: tickerArea
            objectName: "tickerArea"
            visible: root.currentMode === "default" && root.tickerActive
            anchors { left: root.split ? parent.left : leftSide.right; right: rightSide.left; verticalCenter: parent.verticalCenter; leftMargin: root.onGrid ? root.cellW : 8; rightMargin: root.onGrid ? root.cellW : 4 }
            clip: true
            height: parent.height
            z: -1
            color: "#152024"

            Text {
                id: tickerText
                // objectName purely for test introspection (the ModeBar
                // pillLabel precedent, test-mode-bar.sh) -- lets a harness
                // walk the render tree and read the animation's live x
                // position without widening any public API.
                objectName: "notifTickerText"
                text: root.notifText
                color: "#fdf6e3"
                font.family: root.fontFamily
                font.pixelSize: root.fontSize
                renderType: root.nativeRender
                y: parent.height - height - 1
            }

            MouseArea {
                anchors.fill: parent
                onClicked: {
                    tickerAnim.stop()
                    root.tickerActive = false
                    root.requestDismiss()
                }
            }

            NumberAnimation {
                id: tickerAnim
                target: tickerText
                property: "x"
                from: tickerArea.width
                to: -tickerText.implicitWidth
                duration: Math.max((tickerArea.width + tickerText.implicitWidth) * 12, 3000)
                onFinished: { root.tickerActive = false }
            }
        }

        // Right side: stats + bell + date
        Row {
            id: rightSide
            objectName: "rightSide"
            // Stats/tray/bell hide in a mode; the clock+date (clockDate Row
            // below) stay pinned right, so the mode strip only replaces the
            // left/workspace side. Anchored to clockDate.left so the two
            // right-side blocks never overlap.
            visible: root.currentMode === "default"
            anchors { right: clockDate.left; bottom: parent.bottom; bottomMargin: 1 }
            spacing: 0

            // Stats (hidden during ticker)
            Text { width: root.gw(implicitWidth); visible: root.netShown && (!root.netDown || root.netPending); text: "NET:"; color: "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: root.netShown; text: root.netDown ? root.netDownText[root.netDownState] : root.netVal; color: !root.netDown ? "#fdf6e3" : root.netPending ? "#b58900" : "#cb4b16"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }

            // CPU hidden when daemon couldn't read /proc/stat (proot/Termux on
            // Android — values masked for unprivileged → cpuVal stays "?").
            Text { width: root.gsep(1, implicitWidth); visible: root.leadSep(1); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: root.showCpu && !root.tickerActive && root.cpuVal !== "?"; text: "CPU:"; color: parseInt(root.cpuVal) >= 90 ? "#cb4b16" : "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: root.showCpu && !root.tickerActive && root.cpuVal !== "?"; text: root.cpuVal; color: parseInt(root.cpuVal) >= 90 ? "#cb4b16" : "#fdf6e3"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }

            Text { width: root.gsep(1, implicitWidth); visible: root.leadSep(2); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: root.showRam && !root.tickerActive && root.ramVal !== "?"; text: "RAM:"; color: "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: root.showRam && !root.tickerActive && root.ramVal !== "?"; text: root.ramVal; color: "#fdf6e3"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }

            Text { width: root.gsep(1, implicitWidth); visible: root.leadSep(3); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: root.showDisk && !root.tickerActive && root.diskVal !== "?"; text: "HDD:"; color: parseInt(root.diskVal) >= 90 ? "#cb4b16" : "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: root.showDisk && !root.tickerActive && root.diskVal !== "?"; text: root.diskVal; color: parseInt(root.diskVal) >= 90 ? "#cb4b16" : "#fdf6e3"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }

            Text { width: root.gsep(1, implicitWidth); visible: root.leadSep(4); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Item {
                objectName: "volSeg"
                visible: !root.tickerActive && root.volVal !== ""
                width: volLabel.width + volValue.width
                height: parent.height
                Text { id: volLabel; objectName: "volLabel"; width: root.gw(implicitWidth); text: (root.volMuted || root.volVal === "0") ? "" : "VOL:"; color: "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender; anchors.verticalCenter: parent.verticalCenter }
                Text { id: volValue; objectName: "volValue"; width: root.gw(implicitWidth); anchors.left: volLabel.right; text: (root.volMuted || root.volVal === "0") ? "MUTED" : root.volVal + "%"; color: (root.volMuted || root.volVal === "0") ? "#cb4b16" : "#fdf6e3"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender; anchors.verticalCenter: parent.verticalCenter }
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    onClicked: volToggleMute.running = true
                    onWheel: wheel => { if (wheel.angleDelta.y > 0) volUp.running = true; else volDown.running = true }
                }
            }

            Text { width: root.gsep(1, implicitWidth); visible: root.leadSep(5); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: !root.tickerActive && root.batVal !== "" && root.batVal !== "100"; text: (root.batStatus === "Charging" ? "CHR:" : "BAT:"); color: "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: !root.tickerActive && root.batVal !== "" && root.batVal !== "100"; text: root.batVal + "%"; color: root.batStatus === "Discharging" && parseInt(root.batVal) <= 20 ? "#cb4b16" : "#fdf6e3"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text { width: root.gw(implicitWidth); visible: !root.tickerActive && root.batVal === "100"; text: "CHARGED"; color: "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender }

            // Keyboard layout indicator (sway only). Click cycles us↔dvorak.
            Text { width: root.gsep(1, implicitWidth); visible: root.leadSep(6); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Item {
                objectName: "kbdSeg"
                visible: root.isSway && !root.tickerActive
                width: visible ? kbdLabel.width + kbdValue.width : 0
                height: parent.height
                Text { id: kbdLabel; objectName: "kbdLabel"; width: root.gw(implicitWidth); text: "KBL:"; color: "#707880"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender; anchors.verticalCenter: parent.verticalCenter }
                Text { id: kbdValue; objectName: "kbdValue"; width: root.gw(implicitWidth); anchors.left: kbdLabel.right; text: root.kbdLayout === "dvorak" ? "DVK" : "QWT"; color: "#fdf6e3"; font.family: root.fontFamily; font.pixelSize: root.fontSize; renderType: root.nativeRender; anchors.verticalCenter: parent.verticalCenter }
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        root.kbdLayout = root.kbdLayout === "dvorak" ? "us" : "dvorak"
                        root._applyKbdLayout()
                    }
                }
            }

            // The tray's leading separator (objectName kept: tests read it).
            Text {
                objectName: "traySep"
                visible: root.leadSep(7)
                text: " "
                width: root.gsep(1, implicitWidth)
                font.pixelSize: root.fontSize
                renderType: root.nativeRender
            }

            // System tray (StatusNotifierItem / SNI). Legacy XEmbed apps
            // (nm-applet, pamac-tray) will not appear without an XEmbed→SNI
            // bridge like xembedsniproxy. Modern apps (Firefox, Telegram,
            // Element, Steam, KeePassXC, …) show up automatically.
            Item {
              id: trayBlock
              objectName: "trayBlock"
              width: root.trayBlockW
              height: parent.height
              Row {
                id: trayRow
                objectName: "trayRow"
                height: parent.height
                // spare cells split to the two ends: floor to the left
                x: root.onGrid ? Math.floor((root.trayBlockW - root.trayCount * root.iconSlot) / 2) : 0
                Repeater {
                id: trayRep
                model: root.trayModel
                delegate: Item {
                    objectName: "traySlot"
                    required property var modelData
                    visible: !root.tickerActive
                    width: visible ? root.iconSlot : 0
                    height: trayRow.height
                    Image {
                        objectName: "trayIcon"
                        anchors.centerIn: parent
                        width: root.iconSide; height: root.iconSide
                        sourceSize: Qt.size(root.iconSide, root.iconSide)
                        source: modelData.icon
                        smooth: false
                    }
                    MouseArea {
                        anchors.fill: parent
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                        onClicked: mouse => {
                            if (mouse.button === Qt.LeftButton) modelData.activate(0, 0)
                            else if (mouse.button === Qt.MiddleButton) modelData.secondaryActivate(0, 0)
                        }
                    }
                }
            }
              }
            }

            // The bell's leading separator.
            Text { width: root.gsep(1, implicitWidth); visible: root.leadSep(8); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }

            // Bell — always visible, click to replay ticker
            Item {
                objectName: "bellSlot"
                // kwi3: its own segment - the icon (moduleH - 2, at pitch
                // moduleH) plus the count, the whole segment rounded UP to
                // cells; no "+ 4" (the icon's own 1 px margin is the gap).
                width: root.onGrid ? Math.ceil((root.iconSlot + (root.notifCount > 0 ? bellCount.implicitWidth : 0)) / root.cellW) * root.cellW
                                   : bellIcon.width + (root.notifCount > 0 ? bellCount.implicitWidth + 4 : 0)
                height: parent.height
                Image {
                    id: bellIcon
                    objectName: "bellIcon"
                    width: root.iconSide; height: root.iconSide
                    x: root.onGrid ? (root.iconSlot - root.iconSide) / 2 : 0
                    anchors.verticalCenter: parent.verticalCenter
                    sourceSize: Qt.size(root.iconSide, root.iconSide)
                    source: "data:image/svg+xml," + encodeURIComponent(
                        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="' + (root.hasCritical ? '#cb4b16' : root.notifCount > 0 ? '#fdf6e3' : '#707880') + '">' +
                        '<path d="M12 2C10.9 2 10 2.9 10 4V4.3C7.7 5.1 6 7.3 6 10V16L4 18V19H20V18L18 16V10C18 7.3 16.3 5.1 14 4.3V4C14 2.9 13.1 2 12 2ZM10 20C10 21.1 10.9 22 12 22S14 21.1 14 20H10Z"/>' +
                        '</svg>')
                }
                Text { id: bellCount; objectName: "bellCount"; visible: root.notifCount > 0; x: root.onGrid ? root.iconSlot : bellIcon.width; anchors.verticalCenter: parent.verticalCenter; text: root.notifCount; color: root.hasCritical ? "#cb4b16" : "#fdf6e3"; font.family: root.fontFamily; font.pixelSize: root.fontSize; font.bold: true; renderType: root.nativeRender }
                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (root.tickerActive && root.notifCount === 0) {
                            tickerAnim.stop()
                            root.tickerActive = false
                        } else {
                            root.requestDismiss()
                        }
                    }
                }
            }

        }

        // Clock + date — always visible, kept on the right even while a mode
        // strip is shown. Split out of rightSide so the mode gate only hides
        // the stats/tray/bell, never the time.
        Row {
            id: clockDate
            objectName: "clockDate"
            anchors { right: parent.right; bottom: parent.bottom; bottomMargin: 1
                      rightMargin: root.rightPad }
            spacing: 0

            Text { width: root.gsep(1, implicitWidth); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }

            // Time — sync to second/minute boundary so updates aren't delayed
            Text {
                id: clockText
                width: root.gw(implicitWidth)
                property bool showSeconds: false
                text: Qt.formatDateTime(new Date(), showSeconds ? "HH:mm:ss" : "HH:mm")
                color: "#707880"
                font.family: root.fontFamily
                font.pixelSize: root.fontSize
                renderType: root.nativeRender
                function refresh() { text = Qt.formatDateTime(new Date(), showSeconds ? "HH:mm:ss" : "HH:mm") }
                Timer {
                    id: clockTimer
                    running: true; repeat: true
                    interval: clockText.showSeconds ? 1000 : 1000
                    onTriggered: {
                        clockText.refresh()
                        if (!clockText.showSeconds) {
                            var ms = 60000 - (Date.now() % 60000)
                            interval = ms < 1000 ? ms + 60000 : ms
                        }
                    }
                }
                MouseArea { anchors.fill: parent; onClicked: { parent.showSeconds = !parent.showSeconds; parent.refresh(); clockTimer.interval = 1000; clockTimer.restart() } }
            }
            Text { width: root.gsep(1, implicitWidth); text: " "; font.pixelSize: root.fontSize; renderType: root.nativeRender }
            Text {
                width: root.gw(implicitWidth)
                text: Qt.formatDateTime(new Date(), "yyyy-MM-dd")
                color: "#fdf6e3"
                font.family: root.fontFamily
                font.pixelSize: root.fontSize
                renderType: root.nativeRender
                Timer { interval: 60000; running: true; repeat: true; onTriggered: parent.text = Qt.formatDateTime(new Date(), "yyyy-MM-dd") }
            }
        }
    }

    // The bottom bar (QS_BAR_SPLIT). leftSide and mb reparent into its
    // `content` when it exists. Its exclusive zone is its whole height, so
    // windows tile above it.
    Loader {
        id: bottomBar
        active: root.split
        sourceComponent: PanelWindow {
            property alias content: bottomContent
            screen: root.screen
            anchors { left: true; right: true; bottom: true }
            implicitHeight: root.bottomBarH
            exclusiveZone: implicitHeight
            color: root.barColor
            Item {
                id: bottomContent
                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                anchors.bottomMargin: root.bottomBelow
                height: root.bottomRowH
            }
        }
    }

    WhichKey {
        layer: root.daemonLayer
        mod: root.daemonMod
        command: root.layerFeedCmd
        screenW: root.width
        // Qt's screen size goes stale after a scale change (ScreenSize.qml),
        // its proportions do not
        screenH: root.screen && root.screen.width > 0
            ? Math.round(root.screen.height * root.width / root.screen.width) : 0
    }

    // The controls panel: while the controls layer is up, a list like the
    // $mod+Tab switcher's - one control per row, its key highlighted in the
    // word, its current value beside it. Laid out as a river: the words
    // right-aligned and the values left-aligned on either side of one
    // gutter. hotkeyd owns the keys, so the window takes no focus; a tap
    // on a row picks that control for the volume keys (hwctl select), and
    // the picked row carries ↓↑ right after its value. A plain top-level window titled qs-controls, like the
    // switcher's qs-switcher: kwi3's config.js floats it and centres it on
    // the tile grid, and on kwi3 its size is whole cells, so it sits on the
    // grid like every other dialog.
    Window {
        id: controlsPanel
        // column widths: the longest word, and the longest value a control
        // can show ("inverted", with the picked row's ↓↑), so the gutter does
        // not move as values change
        readonly property int labelW: {
            var rows = ModeBarTheme.controlRows || [], w = 0
            for (var i = 0; i < rows.length; i++)
                w = Math.max(w, ctlLabelFm.advanceWidth(rows[i].text))
            return cells(w)
        }
        readonly property int valueW: cells(ctlValueFm.advanceWidth("inverted ↓↑"))
        // on kwi3 every column is whole cells, so each one
        // starts and ends on the module grid
        readonly property int cellW: Kwi3Grid.active ? Kwi3Grid.moduleW : 0
        function cells(w) { return cellW > 0 ? Math.ceil(w / cellW) * cellW : Math.ceil(w) }
        readonly property int gap: DialogTheme.textLeftMargin
        // the space around the list: two cells at the sides, one row above
        // and below on kwi3
        readonly property int border: 2 * DialogTheme.textLeftMargin
        readonly property int borderV: Kwi3Grid.active ? Kwi3Grid.moduleH : border
        readonly property int contentW: labelW + gap + valueW + 2 * border
        FontMetrics { id: ctlLabelFm; font.family: DialogTheme.font; font.pixelSize: DialogTheme.fontSize }
        FontMetrics { id: ctlValueFm; font.family: DialogTheme.font; font.pixelSize: DialogTheme.fontSize; font.bold: true }
        transientParent: null
        // opens once the first `hwctl show` is in (ctlFresh), not with the
        // values left from the last time and a redraw ~0.1 s later
        visible: root.currentMode === "controls" && root.ctlFresh
        title: "qs-controls"
        flags: Qt.FramelessWindowHint | Qt.WindowStaysOnTopHint | Qt.WindowDoesNotAcceptFocus
        width: Kwi3Grid.active ? Math.ceil(contentW / Kwi3Grid.moduleW) * Kwi3Grid.moduleW : contentW
        height: (ModeBarTheme.controlRows || []).length * DialogTheme.rowHeight + 2 * borderV
        color: DialogTheme.bodyBg
        Column {
            anchors { fill: parent; topMargin: controlsPanel.borderV }
            Repeater {
                model: ModeBarTheme.controlRows
                Item {
                    id: ctlRow
                    required property var modelData
                    readonly property bool picked: modelData.control === ModeBarTheme.controlSelected
                    // a control that is off (wifi=off, auto-lock=off, volume 0%, ...) reads dimmed;
                    // so does volume while muted (mute=on), since nothing plays
                    readonly property bool off: modelData.value === "off"
                        || (modelData.control === "volume"
                            && (modelData.value === "0%" || ModeBarTheme.controlValues.mute === "on"))
                    width: controlsPanel.width
                    height: DialogTheme.rowHeight
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            // show at once; the next `hwctl show` poll agrees
                            var v = Object.assign({}, ModeBarTheme.controlValues)
                            v.selected = ctlRow.modelData.control
                            ModeBarTheme.controlValues = v
                            Quickshell.execDetached([Quickshell.env("HOME") + "/.local/bin/hwctl",
                                "select", ctlRow.modelData.control])
                        }
                    }
                    Row {
                        property var modelData: ctlRow.modelData
                        x: controlsPanel.border
                        height: DialogTheme.rowHeight
                        spacing: controlsPanel.gap
                        Text {
                            width: controlsPanel.labelW
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignRight
                            // the key is the highlighted letter of the word, as in the mode strip
                            text: {
                                var t = modelData.text, i = t.indexOf(modelData.key)
                                return i < 0 ? t : t.slice(0, i) + "<b><font color=\"" + ModeBarTheme.highlight
                                    + "\">" + modelData.key + "</font></b>" + t.slice(i + 1)
                            }
                            textFormat: Text.StyledText
                            color: ctlRow.off ? DialogTheme.muted : DialogTheme.fg
                            font.family: DialogTheme.font
                            font.pixelSize: DialogTheme.fontSize
                            renderType: Text.NativeRendering
                        }
                        Row {
                            width: controlsPanel.valueW
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: ctlValueFm.advanceWidth(" ")
                            Text {
                                text: modelData.value
                                color: ctlRow.off ? DialogTheme.muted : DialogTheme.fg
                                font.family: DialogTheme.font
                                font.pixelSize: DialogTheme.fontSize
                                font.bold: true
                                renderType: Text.NativeRendering
                            }
                            // the picked row: ↓↑ right after the value, an arrow
                            // highlighted while it can step and muted at the end
                            // of its range: volume 0..100 %, brightness 10..100 %
                            // (hwctl's limits); the rest wrap or toggle, so never.
                            // Pulled together: a monospace cell leaves a gap
                            // around each thin arrow.
                            Text {
                                visible: ctlRow.picked
                                text: {
                                    var c = modelData.control, n = parseInt(modelData.value)
                                    var lo = c === "volume" ? 0 : c === "brightness" ? 10 : NaN
                                    var paint = (s, on) => "<font color=\"" + (on ? ModeBarTheme.highlight : DialogTheme.muted) + "\">" + s + "</font>"
                                    return paint("↓", !(n <= lo)) + paint("↑", !(n >= 100 && !isNaN(lo)))
                                }
                                textFormat: Text.StyledText
                                font.family: DialogTheme.font
                                font.pixelSize: DialogTheme.fontSize
                                font.bold: true
                                font.letterSpacing: -0.4 * ctlValueFm.advanceWidth("↓")
                                renderType: Text.NativeRendering
                            }
                        }
                    }
                }
            }
        }
    }

    // kwi3-55l.20 (extended kwi3-55l.24): the focused-tab / mode-segment ring
    // itself. A DIRECT child of this PanelWindow (a second top-level window,
    // not an Item in the tree above) because it must occupy the gap ABOVE
    // this window's own rect. Qt.BypassWindowManagerHint makes the X11 QPA
    // back-end create it override_redirect - invisible to kwi3's tiling
    // entirely (adapters/x11 wm.cpp/window.cpp treat override_redirect as
    // untouchable, the same guarantee kwi3's own chrome relies on) - so it
    // never gets a titlebar, never steals focus and is never a con a runner
    // rule or the default new-window policy has to know about. Only
    // instantiated under kwi3 (Loader gated on Kwi3Grid.active): a plain
    // i3/sway session creates no extra window at all.
    //
    // ONE companion window, not two (kwi3-55l.24's own preference over a
    // second override-redirect popup): `rect` follows `ringScreenRect`,
    // which already picked the workspace tab or the mode segment above, so
    // this Window neither knows nor cares which one it is currently over.
    //
    // Wayland (kwi3 on KWin, the phone's krdp-kwin session) has no
    // override_redirect: BypassWindowManagerHint is ignored and a plain
    // Window cannot place itself, so KWin hands it to kwi3 as an ordinary
    // toplevel and it gets TILED. There the ring is a layer-shell surface
    // instead - overlay layer, no exclusive zone, no focus, click-through -
    // placed by margins from the output's top-left.
    Loader {
        active: Kwi3Grid.active
        sourceComponent: Qt.platform.pluginName === "wayland" ? wsFocusLayer : wsFocusX11
    }
    Component {
        id: wsFocusLayer
        PanelWindow {
            readonly property var rect: root.ringScreenRect
            readonly property int thickness: Kwi3Grid.frameThickness
            // Layer-shell margins count from the output's own top-left, while
            // ringScreenRect is in global coords: off by the output's origin on
            // any monitor but the first.
            readonly property var origin: (root.screen && root.screen.geometry) ? root.screen.geometry : ({ x: 0, y: 0 })
            screen: root.screen
            visible: (root.currentMode === "default" ? Kwi3Grid.frameEnabled : true)
                     && rect !== null && thickness > 0
            // Split bar: the ring sits right BELOW the bottom bar's tab row -
            // the top bar's mirror, on the row's screen-edge side (Jan,
            // 2026-11-21: "if workspace bar is on the bottom then highlight
            // row should be on the bottom") - placed from the screen's
            // bottom edge (exclusive zone -1: the bottom bar's own zone must
            // not push it up again).
            anchors { top: !root.split; bottom: root.split; left: true }
            margins {
                left: rect ? rect.x - origin.x : 0
                top: rect && !root.split ? Math.max(0, rect.y - thickness - origin.y) : 0
                bottom: root.split ? Math.max(0, root.bottomBelow - thickness) : 0
            }
            implicitWidth: rect ? Math.max(1, rect.w) : 1
            implicitHeight: Math.max(1, thickness)
            aboveWindows: true
            // -1 on the top bar too, never 0: a zero zone is still MOVED
            // out of other surfaces' exclusive zones, so the top bar's own
            // zone pushed the strip down onto the tab's bottom edge (an
            // underline, where X11 draws it above the tab). -1 is "do not
            // move me": the margins above count from the screen edge.
            exclusiveZone: -1
            focusable: false
            mask: Region {}
            color: "transparent"
            Rectangle {
                anchors.fill: parent
                color: root.ringColor
            }
        }
    }
    Component {
        id: wsFocusX11
        Window {
            id: wsFocusHighlight
            readonly property var rect: root.ringScreenRect
            readonly property int thickness: Kwi3Grid.frameThickness
            // Off entirely when the window ring itself is off
            // (focusFrame: false) or there is nothing to mark (no focused
            // tab at rest, no visible mode segment while a layer is up) -
            // "unfocused tabs have none" generalised to "none at all
            // fires none".
            //
            // kwi3-55l.30: frameEnabled gates the AT-REST (workspace)
            // ring only. grid.get's frame.enabled is now EFFECTIVE - false
            // while kwi3's modeFrame hides the window ring for the current
            // mode (Jan's config.js: '*': 'none' for system/switcher/...)
            // - and the stripe over the mode pill is the pill's own
            // accent, independent of the window ring (kwi3-55l.27), so a
            // mode that hides the window ring must not also take the
            // pill's highlight away.
            visible: (root.currentMode === "default" ? Kwi3Grid.frameEnabled : true)
                     && rect !== null && thickness > 0
            x: rect ? rect.x : 0
            // split: below the bottom tab row, or on its last pixels where the
            // row ends at the screen's edge (wsFocusLayer's margins.bottom)
            y: rect ? (root.split ? rect.y + root.bottomRowH - Math.max(0, thickness - root.bottomBelow)
                                  : rect.y - thickness) : 0
            width: rect ? Math.max(1, rect.w) : 1
            height: Math.max(1, thickness)
            flags: Qt.FramelessWindowHint | Qt.BypassWindowManagerHint
            title: "kwi3-bar-focus-ring"
            color: "transparent"

            // An opaque fill Rectangle, not this Window's own `color`:
            // Overlay.qml's own note applies here too - a Window's
            // `color` is not always honoured as the opaque clear colour
            // under X11/FramelessWindowHint, which would leave this
            // strip showing through to whatever the compositor-less
            // "transparent" actually renders as. Square ends (no
            // radius): a single top line has no corners to round.
            //
            // kwi3-55l.27: root.ringColor, not Kwi3Grid.frameColor
            // directly - the workspace ring's own green at rest, the
            // mode pill's own accent while a mode is up (see
            // ringColor's own comment above for why it is not
            // Kwi3Grid.frameColor unconditionally).
            Rectangle {
                anchors.fill: parent
                color: root.ringColor
            }
        }
    }
}
