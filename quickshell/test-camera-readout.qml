import QtQuick
import QtTest
import "config/Common/CameraReadout.js" as R

// sp045 T6: readout formatting for CameraOverlay (run by test-camera-readout.sh)
TestCase {
    name: "CameraReadout"
    function test_focus() {
        compare(R.focusText(false, 385, 385), "F fixed")     // always shown, fixed-focus lens
        compare(R.focusText(true, 400, -1), "F -")            // no machine default
        compare(R.focusText(true, 385, 385), "F ∞")           // pos == far
        compare(R.focusText(true, 380, 385), "F ∞")           // beyond far, still infinity
        compare(R.focusText(true, 385 + 12.9, 385), "F 1.0 m")
        compare(R.focusText(true, 385 + 12.9 / 0.25, 385), "F 0.25 m")
        compare(R.focusText(true, 385 + 12.9 / 12, 385), "F 12 m")
        // 2026-11-26 recalibration: chart at 31.5 cm sharpest at lens 426
        compare(R.focusText(true, 426, 385), "F 0.31 m")
    }
    function test_exposure() {
        // auto: the values AE chose, live from the metadata (2026-11-29)
        compare(R.exposureText(true, 10000, 2), "P ISO 200 1/100")
        compare(R.exposureText(true, 16667, 3.23, 0), "P ISO 320 1/60")  // gain to nearest 10
        compare(R.exposureText(true, 0, 0, 0), "P ISO - -")             // no metadata yet
        compare(R.exposureText(true, 10000, 8, 800), "Sv ISO 800 1/100") // fixed ISO, AE time
        compare(R.exposureText(false, 10000, 2), "Tv ISO 200 1/100")    // set time, auto gain
        compare(R.exposureText(false, 33333, 1.5), "Tv ISO 150 1/30")
        compare(R.exposureText(false, 16667, 8, 800), "M ISO 800 1/60")
        compare(R.exposureText(false, 0, 8, 800), "M ISO 800 -")        // no time reported yet
    }
    function test_exposureLong() {
        compare(R.exposureText(false, 1000000, 4, 400, 1000), "M ISO 400 1 s")
        compare(R.exposureText(true, 33333, 6.4, 0, 2000), "Tv ISO 640 2 s")
    }
    function test_shutter() {
        compare(R.shutterText(1000), "1/1000")
        compare(R.shutterText(250000), "1/4")
        compare(R.shutterText(500000), "0.5 s")
        compare(R.shutterText(2000000), "2 s")
        compare(R.shutterText(0), "-")
    }
    function test_field() {
        compare(R.field("P ISO 320 1/60"), "P\u00a0ISO\u00a0320\u00a01/60")
        compare(R.field(undefined), "")
    }
    function test_line() {
        compare(R.line("F ∞", "AE", false), "F ∞   AE")
        compare(R.line("F ∞", "AE", true), "F ∞   AE   capturing…")  // a still sits beside the values
        compare(R.line("", "AE", false), "AE")                       // no focus control: no gap
        compare(R.line("", "", true), "capturing…")
        compare(R.line("", "", false), "")                           // hides the label
    }
    function test_metresWideSlope() {
        compare(R.metres(520, 250, 270), "1.0 m")             // slope 270: 270/270 m
        compare(R.focusText(true, 520, 250, 270), "F 1.0 m")
    }
    function test_metresUltrawideDefault() {
        compare(R.metres(385 + 12.9, 385), "1.0 m")           // slope omitted: 12.9
        compare(R.metres(426, 385), "0.31 m")
        compare(R.metres(385, 385, 270), "\u221e")
    }
    function test_labelShown() {
        compare(R.labelText("W"), "W")
        compare(R.labelText("UW"), "UW")
        compare(R.labelText("F"), "F")
        compare(R.labelText("W", 24), "W 24mm")               // 35 mm equivalent
        compare(R.labelText("UW", 14.4), "UW 14mm")
        compare(R.labelText("", 24), "24mm")
        compare(R.labelText("F", 0), "F")                     // no usable mm
    }
    function test_labelEmpty() {
        compare(R.labelText(""), "")
        compare(R.labelText(undefined), "")
        compare(R.labelText(null), "")
    }
    function test_camerasNew() {
        var l = R.cameras({ cameras: [
            { id: "a", label: "W", mm: 24, focusFar: 250, focusSlope: 270, wbRatio: [1.55, 1.04], junk: 1 },
            { id: "b", label: "UW", focusFar: 385 },
            { id: "a", label: "dup" },
            { label: "noid" },
            { id: "f", label: "F" } ] })
        compare(l.length, 3)                                  // duplicate id: first wins; no id dropped
        compare(l[0].label, "W")
        compare(l[0].mm, 24)
        compare(l[1].mm, undefined)
        compare(l[0].focusSlope, 270)
        compare(l[0].wbRatio[0], 1.55)
        compare(l[0].junk, undefined)                         // unknown keys ignored
        compare(l[1].focusSlope, undefined)                   // ladder default
        compare(R.focusText(true, 400, l[2].focusFar, l[2].focusSlope), "F -")
    }
    function test_camerasOldFormat() {
        var l = R.cameras({ id: "/x/camera@10", focusFar: 1024 })
        compare(l.length, 1)
        compare(l[0].id, "/x/camera@10")
        compare(l[0].focusFar, 1024)
    }
    function test_camerasEmpty() {
        compare(R.cameras(undefined).length, 0)
        compare(R.cameras({}).length, 0)
        compare(R.cameras({ cameras: [] }).length, 0)
        compare(R.cameras({ cameras: "x" }).length, 0)
    }
}
