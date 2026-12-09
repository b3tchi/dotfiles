import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtMultimedia
import LibCamera 1.0
import "./Common"
import "./Common/CameraReadout.js" as Readout
import "./Common/CameraSwitch.js" as Lens
import "./Common/LongExposure.js" as Long
import "./Camera"

// Phone camera overlay (dotfiles sp041 Task 6, ft019): the back camera's
// live preview in a layer-shell panel that fills the space BETWEEN the bars
// - below the top bar, which covers the cutout row (adr0038), and above the
// bottom bar, which carries the hint strip (ft009) - so the camera layer's
// keys stay readable. hotkeyd owns those keys (ft011: Alt+f enters the
// `camera` layer and drives this over IPC), so the panel takes no keyboard
// focus - except while a long still runs (below).
//
//   quickshell ipc call camera open    show + start streaming
//   quickshell ipc call camera snap    photo -> ~/Pictures/camera/<stamp>.jpg,
//                                      clipboard (image/png), notify, close
//   quickshell ipc call camera close   close, nothing saved
//   quickshell ipc call camera near|far|refocus|auto|brighter|darker|isoUp|isoDown|isoAuto|aeAuto|wbUp|wbDown|wbAuto|stack
//                                      focus / exposure steps (sp045, adr0041):
//                                      no-ops while closed or capturing; the
//                                      overlay never clears the hotkeyd layer
//                                      for them, only close() does
//   quickshell ipc call camera lens|lensFront|lensDefault
//                                      switch camera (sp046): rear <-> rear,
//                                      front <-> last rear, default; shot
//                                      settings carry over (Camera/LensSwitch.qml)
//
// Long exposure (sp047): e past the longest normal manual exposure climbs
// 1 s -> 2 s -> 5 s -> 1 min (cam.longExposure), Alt+e walks back, auto
// clears it. A snap on a rung runs the long still with a countdown from
// cam.longProgress. hotkeyd's snap key already left the camera layer
// (adr0041) and hotkeyd refuses to re-enter it from outside (adr0022), so
// for the still's duration the panel takes Exclusive keyboard focus itself
// (dotfiles-zeld.6, option B) and space or Escape calls cam.cancelCapture();
// the focus goes back to None when the still ends (saved, cancelled,
// failed) or the overlay closes. On kwi3 that works because hotkeyd's
// default layer grabs no bare space / Escape: kwi3keys (a KWin input
// filter ahead of focus delivery) swallows only grabbed chords, so these
// keys reach the focused surface and never hotkeyd. Rung logic, texts and
// the key decision: Common/LongExposure.js.
//
// Every close path hands the keyboard back (`hotkeyd set-layer default`)
// and releases the camera. A failed open shows the error and stays put;
// it is never retried (adr0014). Loaded by shell.qml through a Loader, so
// a host without the LibCamera module only loses this file, not the bar.
Scope {
    id: root

    property bool open: false
    property bool snapping: false

    // Lens state (sp046): the configured list is Session.cameras, the first
    // entry the default. LensSwitch owns the active camera, the switch in
    // flight and its carry-over, and sets cam's focus calibration BEFORE its
    // cameraId (the module restarts on the id at once); none of it is bound.
    LensSwitch {
        id: lensSw
        cam: cam
        cameras: Session.cameras
    }
    readonly property bool switching: lensSw.switching
    Component.onCompleted: lensSw.reset()

    // Same resolution as RegionShot.qml: the session's own hotkeyd.
    readonly property string hotkeyd: Quickshell.env("QS_LAYER_FEED") || (Quickshell.env("HOME") + "/.dotfiles/hotkeyd/hotkeyd")
    readonly property string photoDir: Quickshell.env("HOME") + "/Pictures/camera"

    // Every open starts at a set 1/80 s shutter with the ISO as it was (auto
    // unless set): AE moves only the gain, so the preview never slows to a
    // blurry 1/10 s in the dark (user 2026-12-07). aeAuto (Ctrl+s) hands
    // the shutter back to AE.
    readonly property int startShutterUs: 12500

    function show() {
        if (open) return
        snapping = false
        resetLens()
        // stopped: CameraSource keeps it and applies it once the camera runs
        cam.setExposureTime(startShutterUs)
        open = true
    }

    function resetLens() { lensSw.reset() }

    // The way the overlay last moved the exposure ("up" / "down" / "":
    // unknown), so an exposureLimit hit by darker is not taken for the top
    // (Long.up). Cleared by anything else that changes the exposure.
    property string expDir: ""

    // dotfiles-zeld.6: Exclusive keyboard focus while a long still runs
    readonly property bool holdsKeyboard: Long.holdsKeyboard({
        open: open, snapping: snapping, long: cam.longExposure, capturing: cam.capturing})

    function snap() {
        // `snapping` covers the whole still (capture -> captured), so a
        // second snap while the module is `capturing` is a no-op (sp042) -
        // except on a long still, where it is the cancel
        var act = Long.snapAction({open: open, snapping: snapping, long: cam.longExposure})
        if (act === "cancel") { cam.cancelCapture(); return }
        if (act !== "start") return
        if (cam.error !== "" || cam.size.width === 0) return // nothing streaming
        snapping = true
        cam.capture(photoDir + "/" + Qt.formatDateTime(new Date(), "yyyyMMdd-HHmmss") + ".jpg")
    }

    // A step needs a streaming, idle overlay: closed or `capturing` (the
    // still pauses the pipeline) -> ignored, as snap is.
    readonly property bool stepOk: open && !snapping && !cam.capturing && !switching

    function near()     { if (stepOk && cam.focusAvailable) cam.focusNear() }
    function far()      { if (stepOk && cam.focusAvailable) cam.focusFar() }
    function refocus()  { if (stepOk && cam.focusAvailable) cam.focusReset() }
    function auto()     { if (stepOk) { clearLong(); expDir = ""; cam.autoExposure = !cam.autoExposure } }
    // Long rungs (sp047): state for LongExposure.js
    function longState() {
        return {
            long: cam.longExposure,
            limit: cam.exposureLimit,
            auto: cam.autoExposure,
            front: Long.isFront(Lens.facingOf(cam.cameras, lensSw.activeId)),
            dir: expDir
        }
    }
    function brighter() {
        if (!stepOk) return
        var st = longState()
        var r = Long.up(st)
        expDir = r.dir
        if (r.kind === "long") cam.longExposure = r.ms
        else if (r.kind === "step") {
            cam.brighter()
            // landed on / was clamped at the top: no dead press (zeld.7 F3)
            if (Long.hitTop(st, cam.exposureLimit)) cam.longExposure = Long.RUNGS[0]
        }
    }
    function darker() {
        if (!stepOk) return
        var r = Long.down(longState())
        expDir = r.dir
        if (r.kind === "long") cam.longExposure = r.ms
        else if (r.kind === "normal") cam.longExposure = 0 // module restores the manual exposure
        else cam.darker()
    }
    function clearLong() { if (Long.onAuto(longState()).clear) cam.longExposure = 0 }
    function isoUp()    { if (stepOk) { expDir = ""; cam.isoUp() } }
    function isoDown()  { if (stepOk) { expDir = ""; cam.isoDown() } }
    function isoAuto()  { if (stepOk) { expDir = ""; cam.isoAuto() } }
    // white balance presets (user 2026-11-30); typeof: an older module has none
    function wbUp()     { if (stepOk && typeof cam.wbUp === "function") cam.wbUp() }
    function wbDown()   { if (stepOk && typeof cam.wbDown === "function") cam.wbDown() }
    function wbAuto()   { if (stepOk && typeof cam.wbAuto === "function") cam.wbAuto() }
    // still stacking on / off (t): off by default, unaligned so tripod only
    function stack()    { if (stepOk) cam.stillStack = Readout.stackNext(cam.stillStack) }
    function aeAuto()   { if (stepOk) { clearLong(); expDir = ""; cam.autoExposure = true } }

    // One attempt (adr0014), see LensSwitch.lens().
    function lens(kind) { if (stepOk) { expDir = ""; lensSw.lens(kind) } }
    function lensRear()    { lens("rear") }
    function lensFront()   { lens("front") }
    function lensDefault() { lens("default") }

    // A key the overlay got while holding the keyboard (long still only).
    function onKey(event) {
        var key = event.key === Qt.Key_Space ? "space" : event.key === Qt.Key_Escape ? "Escape" : ""
        if (Long.keyAction({open: open, snapping: snapping, long: cam.longExposure, capturing: cam.capturing},
                           key, event.isAutoRepeat) === "cancel")
            cam.cancelCapture() // captured(path, false) follows: snapping off, focus back
        event.accepted = true
    }

    function close() {
        if (!open) return
        var c = Long.onClose({long: cam.longExposure, dir: expDir, snapping: snapping})
        if (c.cancel) cam.cancelCapture() // cancel, then close
        // the module keeps the rung across stop/start: next open is auto (sp046 AC4)
        if (cam.longExposure > 0) cam.longExposure = c.long
        open = false
        snapping = false
        expDir = c.dir
        resetLens()
        Quickshell.execDetached([hotkeyd, "set-layer", "default"])
        releaseRing()
    }

    // kwi3's focus ring is a KWin-internal window drawn above every
    // layer-shell surface, so the preview cannot cover it. kwi3 hides it in
    // any non-default mode (kwi3/config.js modeFrame '*': 'none'). hotkeyd
    // does NOT tell kwi3 "default" when the camera layer ends (its
    // kwi3HandOffLayers, sp045): the preview is still up for the photo, so
    // this overlay owns kwi3's mode until it closes and sends "default"
    // itself (ft010 mode.set). If the ring comes back anyway while the
    // preview is up (hotkeyd restarted, an older hotkeyd), it is put away
    // again by setting "camera".
    function holdRing() {
        if (!open || !Kwi3Grid.active || !Kwi3Grid.frameEnabled) return
        Kwi3Client.call("mode.set", {name: "camera"}, function () {})
    }
    function releaseRing() {
        if (Kwi3Grid.active)
            Kwi3Client.call("mode.set", {name: "default"}, function () {})
    }
    Connections {
        target: Kwi3Grid
        function onFrameEnabledChanged() { root.holdRing() }
    }

    CameraSource {
        id: cam
        active: root.open
        // focusDefault, focusSlope, then cameraId: set by lensSw.apply()
        // in that order, never bound (sp046)
        videoSink: preview.videoSink
        // the lens's 35 mm equivalent for the still's EXIF (machine file mm)
        focalLength35mm: lensSw.activeCam && lensSw.activeCam.mm > 0 ? Math.round(lensSw.activeCam.mm) : 0
        onCaptured: (path, ok) => {
            // closed while the JPEG was being written: the file exists, but
            // the user cancelled - no clipboard, no notification
            if (!root.open) return
            if (ok) {
                cam.copyToClipboard()
                Quickshell.execDetached(["notify-send", "-a", "camera", "-i", path, "Photo saved + copied", path])
                root.close()
            } else {
                root.snapping = false // error is on screen; snap again or close
            }
        }
    }

    // hotkeyd restarted or died with the preview up (2026-11-24: a deploy
    // restarted it mid-preview; the new daemon starts in default, so the
    // preview stayed with no camera keys to close it). While open, follow
    // hotkeyd's state feed like Bar.qml does; `state-tail` exits when the
    // daemon's socket goes, and then the preview is closed at once instead
    // of waiting for the auto-close below.
    Process {
        id: daemonWatch
        command: [root.hotkeyd, "state-tail"]
        running: root.open
        stdout: SplitParser { onRead: data => {
            try {
                var s = JSON.parse(data)
                root.inCameraLayer = s.layer === "camera"
            } catch (err) {}
        } }
        onExited: { root.inCameraLayer = false; if (root.open) root.close() }
    }

    // hotkeyd's camera layer is up (from daemonWatch's feed). While it is,
    // the panel holds the keyboard too, so a key the layer does not bind is
    // swallowed by keyCatcher instead of falling through to the window below
    // (user 2026-12-07); the layer's own chords still reach hotkeyd, since
    // kwi3keys sees them before any client. BackSpace leaves the layer and so
    // hands the keyboard back with the preview still up, as before.
    property bool inCameraLayer: false
    onOpenChanged: if (!open) inCameraLayer = false

    // Safety net for an involuntary exit: hotkeyd's camera layer has no
    // on-exit close (it would race a snap, sp041 T7), so if hotkeyd dies
    // with the preview up - the session kills it when the screen locks -
    // nothing else would ever close it. A preview left open this long is
    // closed and the camera released.
    Timer {
        interval: 120000
        // held while a long still runs, restarted when it ends (zeld.7 F2)
        running: Long.safetyTimerRuns({open: root.open, snapping: root.snapping, long: cam.longExposure})
        onTriggered: root.close()
    }

    // The bar shows the camera strip for as long as the preview is up,
    // though hotkeyd already left the layer at the snap / quit key (adr0041).
    Binding {
        target: ModeBarTheme
        property: "cameraActive"
        value: root.open
    }

    IpcHandler {
        target: "camera"
        function open(): void { root.show() }
        function snap(): void { root.snap() }
        function close(): void { root.close() }
        function near(): void { root.near() }
        function far(): void { root.far() }
        function refocus(): void { root.refocus() }
        function auto(): void { root.auto() }
        function brighter(): void { root.brighter() }
        function darker(): void { root.darker() }
        function isoUp(): void { root.isoUp() }
        function isoDown(): void { root.isoDown() }
        function isoAuto(): void { root.isoAuto() }
        function wbUp(): void { root.wbUp() }
        function wbDown(): void { root.wbDown() }
        function wbAuto(): void { root.wbAuto() }
        function aeAuto(): void { root.aeAuto() }
        function stack(): void { root.stack() }
        function lens(): void { root.lensRear() }
        function lensFront(): void { root.lensFront() }
        function lensDefault(): void { root.lensDefault() }
    }

    PanelWindow {
        visible: root.open
        color: "black"
        anchors { top: true; bottom: true; left: true; right: true }
        // Normal: laid out inside the other panels' exclusive zones, i.e.
        // between the top bar and the bottom (hint) bar; reserves nothing.
        exclusionMode: ExclusionMode.Normal
        exclusiveZone: 0
        // The top bar's exclusive zone is deliberately smaller than the bar
        // (Bar.qml subtracts its margin band), so the work area starts under
        // the bar's lower edge; kwi3 starts its tiles `reserve` lower. Start
        // where the tiles do: the bar stays whole, the tab row is covered.
        margins.top: Kwi3Grid.active ? Kwi3Grid.reserve : 0
        // Overlay, as RegionShot.qml: KWin stacks a fullscreen window above
        // the Top layer, and the camera layer's keys must never be live
        // behind a hidden preview. Exclusive zones still apply, so the panel
        // stays between the bars.
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "qs-camera"
        // Exclusive while a long still runs, so space / Escape reach
        // keyCatcher (dotfiles-zeld.6), and while hotkeyd's camera layer is
        // up, so unbound keys stop here; None otherwise (after BackSpace).
        WlrLayershell.keyboardFocus: root.holdsKeyboard || root.inCameraLayer
            ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        Item {
            id: keyCatcher
            anchors.fill: parent
            focus: true
            Keys.onPressed: event => root.onKey(event)
        }
        Connections {
            target: root
            function onHoldsKeyboardChanged() { if (root.holdsKeyboard) keyCatcher.forceActiveFocus() }
            function onInCameraLayerChanged() { if (root.inCameraLayer) keyCatcher.forceActiveFocus() }
        }

        VideoOutput {
            id: preview
            anchors.fill: parent
            orientation: cam.rotation
        }

        // us030 AC 3: lens (35 mm equiv.), focus, mode/ISO/shutter - always
        // all three, live AE values in auto (2026-11-29) - bottom-left, bound to the
        // module's properties so it follows a change within a frame. A full
        // still pauses the preview for ~1 s (sp042); "capturing…" shows in
        // the same label, beside the values.
        Rectangle {
            id: readout
            // a long still's countdown; none once the module reports an error
            // (progress that never reaches 1 must not count forever)
            readonly property string countdown: (root.snapping && cam.longExposure > 0 && cam.error === "")
                ? Long.countdownText(cam.longProgress, cam.longExposure) : ""
            // lens, focus, exposure, WB, stack, status; hand-set values white,
            // auto ones grey (user 2026-11-29; WB 2026-11-30)
            readonly property var fields: {
                var lab = Readout.labelText(lensSw.activeCam ? lensSw.activeCam.label : "",
                                            lensSw.activeCam ? lensSw.activeCam.mm : undefined)
                var st = cam.capturing ? (countdown || "capturing…") : ""
                return [
                    lab !== "" ? [{t: lab, set: true}] : [],
                    [{t: Readout.focusText(cam.focusAvailable, cam.focusPosition, cam.focusDefault, cam.focusSlope),
                      set: Readout.focusSet(cam.focusAvailable, cam.focusPosition, cam.focusDefault)}],
                    Readout.exposureParts(cam.autoExposure, cam.exposureTime, cam.analogueGain, cam.iso, cam.longExposure),
                    [{t: Readout.wbText(cam.whiteBalance > 0 ? cam.whiteBalance : cam.colourTemperature),
                      set: cam.whiteBalance > 0}],
                    Readout.stackText(cam.stillStack) !== "" ? [{t: Readout.stackText(cam.stillStack), set: true}] : [],
                    st !== "" ? [{t: st, set: true}] : []
                ]
            }
            readonly property string txt: Readout.plain(fields)
            visible: txt !== ""
            anchors { left: parent.left; bottom: parent.bottom; leftMargin: 16; bottomMargin: 16 }
            // never wider than the preview: the line wraps at the field
            // gaps instead of running off the screen edge (user 2026-11-29)
            readonly property real maxW: parent.width - 32
            width: Math.min(roMetrics.advanceWidth + 32, maxW)
            height: roLabel.implicitHeight + 16
            radius: 8
            color: "#c0000000"
            // TextMetrics is not an Item: it has no parent of its own, and an
            // unqualified `parent` here resolves to the Rectangle's parent
            TextMetrics { id: roMetrics; text: readout.txt; font: roLabel.font }
            Text {
                id: roLabel
                anchors.centerIn: parent
                width: parent.width - 32
                text: Readout.rich(parent.fields)
                textFormat: Text.StyledText
                wrapMode: Text.WordWrap
                color: "white"
                font.family: DialogTheme.font
                font.pixelSize: DialogTheme.fontSize
            }
        }

        Text {
            anchors.centerIn: parent
            width: parent.width * 0.8
            visible: text !== ""
            text: cam.error !== "" ? cam.error : lensSw.switchError
            color: "#ff6b6b"
            font.family: DialogTheme.font
            font.pixelSize: DialogTheme.fontSize
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
        }
    }
}
