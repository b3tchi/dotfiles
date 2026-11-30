.pragma library

// Long-exposure rungs, countdown and snap decisions for CameraOverlay.qml
// (sp047 T4, us030). Pure functions, tested headless by
// test-long-exposure.sh. The module (CameraSource, ft019) owns the frames;
// this only decides which rung a key press lands on and what the overlay
// says while a long still runs.

// Long rungs in ms; nothing else is accepted by the module (user decision):
// the classic shutter dial past 1 s (user 2026-11-30), then 1 min.
var RUNGS = [1000, 1300, 1600, 2000, 2500, 3200, 4000, 5000, 6000, 8000,
             10000, 13000, 15000, 20000, 25000, 30000, 60000]

function isFront(facing) { return facing === "front" }

// Brighter (e). st: {long (ms, 0 = off), limit (module exposureLimit),
// auto, front, dir}. -> {kind: "long", ms} | "hold" (top rung) | "step"
// (the module's own brighter()), plus dir: the way this result moved the
// exposure, which the overlay keeps as st.dir for the next key.
// The first long rung comes only from manual exposure that already sits at
// the longest normal frame. The module's exposureLimit is true at BOTH
// ends (it clamps both ways, libcamera-qml controlutil.cpp), so the limit
// only counts as the top when the overlay's last exposure step was
// brighter (dir "up"); "down" or "" (auto, ISO, lens: unknown) is a normal
// step first. The front camera has no long rungs.
function up(st) {
    if (st.front) return {kind: "step", dir: "up"}
    var i = RUNGS.indexOf(st.long)
    if (i >= 0) return i + 1 < RUNGS.length ? {kind: "long", ms: RUNGS[i + 1], dir: "up"} : {kind: "hold", dir: "up"}
    if (!st.auto && st.limit && st.dir === "up") return {kind: "long", ms: RUNGS[0], dir: "up"}
    return {kind: "step", dir: "up"}
}

// Darker (Alt+e). From the first rung back to normal manual exposure
// ("normal": long off, the module returns to the earlier manual exposure,
// the longest normal one, so dir stays "up": the next e is 1 s again).
function down(st) {
    var i = RUNGS.indexOf(st.long)
    if (i < 0) return {kind: "step", dir: "down"}
    return i > 0 ? {kind: "long", ms: RUNGS[i - 1], dir: "up"} : {kind: "normal", dir: "up"}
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

// Snap key / verb (IPC `camera snap`). st: {open, snapping, long}. "start"
// a still, "cancel" the long one in flight (reached only if hotkeyd's camera
// layer was re-entered with $mod+f meanwhile), or "ignore" (closed, or a
// normal still already running).
function snapAction(st) {
    if (!st.open) return "ignore"
    if (!st.snapping) return "start"
    return st.long > 0 ? "cancel" : "ignore"
}

// dotfiles-zeld.6 (option B): the snap key already left hotkeyd's camera
// layer (adr0041) and hotkeyd refuses an external re-entry (adr0022), so
// while a long still runs the overlay takes the keyboard itself
// (layer-shell Exclusive) and gives it back when the still ends.
// st: {open, snapping, long, capturing}. capturing too: should the module
// ever stop without reporting `captured`, the keyboard is not trapped.
function holdsKeyboard(st) {
    return !!(st.open && st.snapping && st.long > 0 && st.capturing)
}

// A key delivered to the overlay while it holds the keyboard. key: "space",
// "Escape" or anything else; repeat: an auto-repeat of a held key. space or
// Escape cancels the long still (us030); every other key is swallowed.
function keyAction(st, key, repeat) {
    if (!holdsKeyboard(st) || repeat) return "ignore"
    return key === "space" || key === "Escape" ? "cancel" : "ignore"
}

// dotfiles-zeld.7 F3. The module sets exposureLimit only when a step was
// CLAMPED (controlutil.cpp atLimit), so a brighter step landing exactly on
// the longest normal exposure leaves it false and the next e is clamped
// with no movement: a dead press. st is the state BEFORE a plain brighter
// step (up() said "step"), limitAfter the module's exposureLimit right after
// it (the module sets it synchronously). A clamped step that follows a
// brighter step is at the top: the overlay enters the first rung at once.
// (A step that was only partly clamped also lands here: the top is reached
// and 1 s follows without a separate press, less than a third of a stop.)
function hitTop(st, limitAfter) {
    return !!(limitAfter && st.dir === "up" && !st.limit && !st.auto && !st.front && !(st.long > 0))
}

// dotfiles-zeld.7 F1 (sp046 AC4): the module keeps its long rung across
// stop/start (m_longMs, on purpose), so the overlay clears it on close, with
// the exposure direction. st: {long, dir, snapping}. cancel: a long still
// in flight is cancelled first.
function onClose(st) {
    return {long: 0, dir: "", cancel: !!(st.snapping && st.long > 0)}
}

// dotfiles-zeld.7 F2: the 120 s safety close must not fire while a long
// still is capturing or saving (a 1 min still outlives it); it restarts
// when the still ends. st: {open, snapping, long}.
function safetyTimerRuns(st) {
    return !!(st.open && !(st.snapping && st.long > 0))
}
