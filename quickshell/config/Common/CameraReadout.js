.pragma library
.import "LongExposure.js" as Long

// Readout text for CameraOverlay.qml (sp045 T6, us030 AC 3). Pure functions,
// tested headless by test-camera-readout.sh.

// Calibration of the phone's focus actuator: metres = CALIB / (pos - far),
// where `far` is the position that focuses at infinity. poc030 gave 18.9;
// re-measured 2026-11-26 (chart at 31.5 cm sharpest at lens 426, far 385,
// a wall picture >1 m sharpest at <=395): 12.9.
var CALIB = 12.9

// `slope` is the camera's own calibration (wide 270); CALIB when omitted.
function metres(pos, far, slope) {
    var d = pos - far
    if (!(d > 0)) return "∞"
    var m = (slope > 0 ? slope : CALIB) / d
    if (m >= 10) return Math.round(m) + " m"
    if (m >= 1) return m.toFixed(1) + " m"
    return (Math.round(m * 100) / 100) + " m"
}

// Always shown (user 2026-11-29): "F fixed" when the lens has no focus
// control, "F -" without a machine default.
function focusText(available, pos, far, slope) {
    if (!available) return "F fixed"
    if (!(far >= 0)) return "F -"
    return "F " + metres(pos, far, slope)
}

// The readout's camera part: "W 24mm" / "UW 14mm" / "F"; the 35 mm
// equivalent focal length from the machine file (mm) when there is one.
function labelText(label, mm) {
    var l = (typeof label === "string") ? label : ""
    if (typeof mm === "number" && mm > 0) return (l !== "" ? l + " " : "") + Math.round(mm) + "mm"
    return l
}

// Normalises the machine file's "camera" object (sp046) to a list of
// {id, label, mm, focusFar, focusSlope, wbRatio}. `cameras` wins; the old
// {id, focusFar} form becomes one entry; nothing usable gives []. Entries
// without an id are dropped, a repeated id keeps its first entry, unknown
// keys are ignored.
function cameras(cam) {
    if (!cam || typeof cam !== "object") return []
    var src = Array.isArray(cam.cameras) ? cam.cameras
            : (typeof cam.id === "string" ? [cam] : [])
    var seen = {}, out = []
    for (var i = 0; i < src.length; i++) {
        var c = src[i]
        if (!c || typeof c.id !== "string" || c.id === "" || seen[c.id]) continue
        seen[c.id] = true
        out.push({
            id: c.id,
            label: labelText(c.label),
            mm: (typeof c.mm === "number" && c.mm > 0) ? c.mm : undefined,
            focusFar: typeof c.focusFar === "number" ? c.focusFar : undefined,
            focusSlope: typeof c.focusSlope === "number" ? c.focusSlope : undefined,
            wbRatio: (Array.isArray(c.wbRatio) && c.wbRatio.length === 2) ? c.wbRatio : undefined
        })
    }
    return out
}

// Shutter as a camera shows it: "1/60", "0.5 s", "2 s"; "-" before the
// first frame's metadata. us in microseconds.
function shutterText(us) {
    if (!(us > 0)) return "-"
    if (us >= 300000) {
        var s = us / 1e6
        return (s >= 10 ? Math.round(s) : Math.round(s * 10) / 10) + " s"
    }
    return "1/" + Math.round(1e6 / us)
}

// ISO shown: the one set (iso > 0), else the live gain x 100 to the nearest
// 10 (no sensor ISO calibration: gain 1 = ISO 100, as lcq::isoStep).
function isoValue(iso, gain) {
    if (iso > 0) return "" + iso
    if (gain > 0) return "" + Math.max(10, Math.round(gain * 10) * 10)
    return "-"
}

// Mode letter, classic dial names: P all auto, Sv ISO set (AE picks the
// time), Tv time set (gain auto), M both set. A long rung is a set time.
function modeText(auto, iso, longMs) {
    var timeSet = !auto || longMs > 0
    if (timeSet) return iso > 0 ? "M" : "Tv"
    return iso > 0 ? "Sv" : "P"
}

// Always mode, ISO and shutter (user 2026-11-29: auto shows the values AE
// chose, from the frame metadata): "P ISO 320 1/60", "M ISO 800 1/30",
// "Tv ISO 640 2 s" on a long rung (sp047). exposureTime in us.
// As parts [{t, set}]: `set` = chosen by hand (drawn white), else picked by
// AE (grey); the mode letter counts as set.
function exposureParts(auto, expUs, gain, iso, longMs) {
    var long = longMs > 0 && Long.rungText(longMs) !== ""
    var timeSet = !auto || long
    return [
        {t: modeText(auto, iso, long ? longMs : 0), set: true},
        {t: "ISO " + isoValue(iso, gain), set: iso > 0},
        {t: long ? Long.rungText(longMs) : shutterText(expUs), set: timeSet}
    ]
}
function exposureText(auto, expUs, gain, iso, longMs) {
    return exposureParts(auto, expUs, gain, iso, longMs).map(function (p) { return p.t }).join(" ")
}

// Focus moved by hand (white) vs at the far default / fixed lens (grey).
function focusSet(available, pos, far) {
    return !!available && far >= 0 && pos !== far
}

// Rich text for the overlay label (Text.StyledText): fields are lists of
// parts [{t, set}]; a field's spaces are no-break (one line), fields are
// apart by a breakable gap. Set parts white, AE-picked parts grey.
var SET_COLOUR = "#ffffff"
var AUTO_COLOUR = "#8c8c8c"
function esc(t) {
    return String(t).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
}
function rich(fields) {
    return fields.filter(function (f) { return f.length > 0 }).map(function (f) {
        return f.map(function (p) {
            return "<font color=\"" + (p.set ? SET_COLOUR : AUTO_COLOUR) + "\">"
                + esc(p.t).replace(/ /g, "&nbsp;") + "</font>"
        }).join("&nbsp;")
    }).join("&nbsp;&nbsp; ")
}
// The same text plain (width measuring); field gaps as three spaces.
function plain(fields) {
    return fields.filter(function (f) { return f.length > 0 }).map(function (f) {
        return field(f.map(function (p) { return p.t }).join(" "))
    }).join("   ")
}

// The one readout label over the picture: focus, exposure and, during a
// still, "capturing…" beside them (user 2026-11-24). Empty parts leave no
// gap; "" hides the label. `status` (a long still's countdown) replaces
// "capturing…" while a still runs.
function line(focus, exposure, capturing, status) {
    return [focus, exposure, capturing ? (status || "capturing…") : ""].filter(function (t) { return t !== "" }).join("   ")
}

// One field kept on one line when the readout wraps: its spaces become
// no-break spaces, so a wrap falls only in the gaps between fields.
function field(t) {
    return (typeof t === "string") ? t.replace(/ /g, "\u00a0") : ""
}
