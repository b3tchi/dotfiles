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

// The classic shutter dial in 1/3 stops (user 2026-11-30), as libcamera-qml's
// lcq::shutterLadderUs: [us, name].
var SHUTTER_DIAL = (function () {
    var den = [8000, 6400, 5000, 4000, 3200, 2500, 2000, 1600, 1250, 1000, 800, 640, 500,
               400, 320, 250, 200, 160, 125, 100, 80, 60, 50, 40, 30, 25, 20, 15, 13, 10, 8, 6, 5, 4]
    var out = den.map(function (d) { return [1e6 / d, "1/" + d] })
    // Sony / Fuji slow end without the 0 (user 2026-11-30): .3" .. .8", 1"
    return out.concat([3, 4, 5, 6, 8].map(function (t) { return [t * 1e5, "." + t + "\""] }), [[1e6, "1\""]])
})()

// Shutter as a camera shows it (user 2026-11-30, Sony / Fuji style): a
// fraction up to 1/4 ("1/60"), tenths of a second without the 0 (.3"),
// seconds as " (2"), minutes as ' ("1'"); the dial's name within 3% of
// a rung (the sensor lands a line off: 1/6400 runs 156 us); "-" before the
// first frame's metadata. us in microseconds.
function shutterText(us) {
    if (!(us > 0)) return "-"
    for (var i = 0; i < SHUTTER_DIAL.length; i++)
        if (Math.abs(us - SHUTTER_DIAL[i][0]) <= SHUTTER_DIAL[i][0] * 0.03) return SHUTTER_DIAL[i][1]
    if (us >= 60e6) return Math.round(us / 60e6 * 10) / 10 + "'"
    if (us >= 0.95e6) return Math.round(us / 1e5) / 10 + "\""
    if (us >= 0.28e6) return "." + Math.round(us / 1e5) + "\""
    return "1/" + Math.round(1e6 / us)
}

// ISO shown: the one set (iso > 0), else the live gain x 100 to the nearest
// 10 (no sensor ISO calibration: gain 1 = ISO 100, as lcq::isoStep).
function isoValue(iso, gain) {
    if (iso > 0) return "" + iso
    if (gain > 0) return "" + Math.max(10, Math.round(gain * 10) * 10)
    return "-"
}

// Always ISO and shutter (user 2026-11-29: auto shows the values AE chose,
// from the frame metadata): "ISO 320 1/60", "ISO 640 2 s" on a long rung
// (sp047). exposureTime in us. As parts [{t, set}]: `set` = chosen by hand
// (drawn white), else picked by AE (grey) - the colour is the mode, no
// P/Sv/Tv/M letter (user 2026-11-29); "ISO" and its value share a colour.
function exposureParts(auto, expUs, gain, iso, longMs) {
    var long = longMs > 0 && Long.rungText(longMs) !== ""
    var timeSet = !auto || long
    return [
        // auto ISO stays AE's with a set shutter (user 2026-11-30, shutter
        // and ISO independent); a long rung pins the gain it entered with
        {t: "ISO " + isoValue(iso, gain), set: iso > 0 || long},
        {t: long ? Long.rungText(longMs) : shutterText(expUs), set: timeSet}
    ]
}
function exposureText(auto, expUs, gain, iso, longMs) {
    return exposureParts(auto, expUs, gain, iso, longMs).map(function (p) { return p.t }).join(" ")
}

// White balance as a camera shows it (user 2026-11-30): AWB's colour
// temperature to 100 K ("5200K"), "AWB" before it reports one. Always
// AWB-picked (no manual WB yet), so drawn grey.
function wbText(kelvin) {
    return kelvin > 0 ? Math.round(kelvin / 100) * 100 + "K" : "AWB"
}

// Still stacking (user 2026-12-08): t toggles between off (1 frame) and
// STACK_ON frames averaged into the still. The frames are summed unaligned,
// so a stack is for a tripod only; the readout shows it while on.
var STACK_ON = 8
function stackNext(n) {
    return n > 1 ? 1 : STACK_ON
}
function stackText(n) {
    return n > 1 ? "stack " + n : ""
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
