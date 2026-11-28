.pragma library

// Long-exposure rungs, countdown and snap decisions for CameraOverlay.qml
// (sp047 T4, us030). Pure functions, tested headless by
// test-long-exposure.sh. The module (CameraSource, ft019) owns the frames;
// this only decides which rung a key press lands on and what the overlay
// says while a long still runs.

// Long rungs in ms; nothing else is accepted by the module (user decision).
var RUNGS = [1000, 2000, 5000, 60000]

function isFront(facing) { return facing === "front" }

// Brighter (e). st: {long (ms, 0 = off), limit (module exposureLimit),
// auto, front}. -> {kind: "long", ms} | "hold" (top rung) | "step" (the
// module's own brighter()). The first long rung comes only from manual
// exposure that already sits at the longest normal frame; the front camera
// has no long rungs.
function up(st) {
    if (st.front) return {kind: "step"}
    var i = RUNGS.indexOf(st.long)
    if (i >= 0) return i + 1 < RUNGS.length ? {kind: "long", ms: RUNGS[i + 1]} : {kind: "hold"}
    if (!st.auto && st.limit) return {kind: "long", ms: RUNGS[0]}
    return {kind: "step"}
}

// Darker (Alt+e). From the first rung back to normal manual exposure
// ("normal": long off, the module returns to the earlier manual exposure,
// the longest normal one).
function down(st) {
    var i = RUNGS.indexOf(st.long)
    if (i < 0) return {kind: "step"}
    return i > 0 ? {kind: "long", ms: RUNGS[i - 1]} : {kind: "normal"}
}

// Ctrl+e / auto exposure: long mode is cleared first.
function onAuto(st) { return {clear: st.long > 0} }

function rungText(ms) {
    if (RUNGS.indexOf(ms) < 0) return ""
    return ms >= 60000 ? (ms / 60000) + " min" : (ms / 1000) + " s"
}

// Time left of a long still: progress is the module's longProgress (0..1 in
// 1/N steps), total the rung in ms. "saving" once the frames are in and the
// sum is rendered (about 0.8 s).
function countdownText(progress, totalMs) {
    if (!(totalMs > 0)) return ""
    if (progress >= 1) return "saving"
    var left = Math.ceil((1 - Math.max(0, progress)) * totalMs / 1000 - 1e-9)
    return left >= 60 ? (left / 60) + " min" : left + " s"
}

// Snap key / verb. st: {open, snapping, long}. "start" a still, "cancel" the
// long one in flight (adr0042: the second space reaches the overlay), or
// "ignore" (closed, or a normal still already running).
function snapAction(st) {
    if (!st.open) return "ignore"
    if (!st.snapping) return "start"
    return st.long > 0 ? "cancel" : "ignore"
}
