import QtQuick
import QtTest
import "config/Common/LongExposure.js" as L
import "config/Common/CameraReadout.js" as R

// sp047 T4: long rungs, countdown and readout (run by test-long-exposure.sh)
TestCase {
    name: "LongExposure"

    function st(over) {
        var s = {long: 0, limit: false, auto: false, front: false}
        for (var k in over) s[k] = over[k]
        return s
    }

    // brighter (e) at the longest normal manual exposure walks the rungs
    function test_rungUpFromLimit() {
        var r = L.up(st({limit: true}))
        compare(r.kind, "long"); compare(r.ms, 1000)
        compare(L.up(st({long: 1000})).ms, 2000)
        compare(L.up(st({long: 2000})).ms, 5000)
        compare(L.up(st({long: 5000})).ms, 60000)
        compare(L.up(st({long: 60000})).kind, "hold")     // top rung: stays
        // not at the limit, or auto: the module's own step
        compare(L.up(st({limit: false})).kind, "step")
        compare(L.up(st({auto: true, limit: true})).kind, "step")
    }

    // darker (Alt+e) walks back; from 1 s it returns to normal manual
    function test_rungDownToNormal() {
        compare(L.down(st({long: 60000})).ms, 5000)
        compare(L.down(st({long: 5000})).ms, 2000)
        compare(L.down(st({long: 2000})).ms, 1000)
        compare(L.down(st({long: 1000})).kind, "normal")
        compare(L.down(st({})).kind, "step")              // not long: module step
    }

    function test_noLongRungsOnFront() {
        compare(L.up(st({front: true, limit: true})).kind, "step")
        compare(L.up(st({front: true, long: 0})).kind, "step")
        compare(L.isFront("front"), true)
        compare(L.isFront("back"), false)
        compare(L.isFront(""), false)
    }

    function test_autoClearsLong() {
        compare(L.onAuto(st({long: 5000})).clear, true)
        compare(L.onAuto(st({long: 0})).clear, false)
    }

    function test_countdownText() {
        compare(L.countdownText(0.4, 5000), "3 s")        // 3 s left
        compare(L.countdownText(0, 5000), "5 s")
        compare(L.countdownText(0.75, 2000), "1 s")
        compare(L.countdownText(0, 60000), "1 min")
        compare(L.countdownText(0.1, 60000), "54 s")
        compare(L.countdownText(1, 5000), "saving")       // frames done, rendering
        compare(L.countdownText(0.4, 0), "")               // no long rung
    }

    function test_rungText() {
        compare(L.rungText(1000), "1 s")
        compare(L.rungText(2000), "2 s")
        compare(L.rungText(5000), "5 s")
        compare(L.rungText(60000), "1 min")
        compare(L.rungText(0), "")
    }

    function test_snapAction() {
        compare(L.snapAction({open: true, snapping: false, long: 5000}), "start")
        compare(L.snapAction({open: true, snapping: true, long: 5000}), "cancel")
        compare(L.snapAction({open: true, snapping: true, long: 0}), "ignore")   // normal still in flight
        compare(L.snapAction({open: true, snapping: false, long: 0}), "start")
        compare(L.snapAction({open: false, snapping: false, long: 0}), "ignore")
    }

    function test_readoutLongIso() {
        compare(R.exposureText(false, 690000, 2, 400, 5000), "5 s ISO 400")
        compare(R.exposureText(true, 690000, 2, 400, 1000), "1 s ISO 400")
    }
    function test_readoutLongAuto() {
        compare(R.exposureText(false, 690000, 2, 0, 60000), "1 min AE gain")
        compare(R.exposureText(false, 690000, 2, 0, 2000), "2 s AE gain")
    }
    function test_readoutNormalUnchanged() {
        compare(R.exposureText(false, 10000, 2, 0, 0), "M 1/100 x2.0")
        compare(R.exposureText(true, 10000, 2), "AE")
    }
    function test_lineStatus() {
        compare(R.line("F ∞", "5 s ISO 100", true, "3 s"), "F ∞   5 s ISO 100   3 s")
        compare(R.line("F ∞", "AE", true), "F ∞   AE   capturing…")
    }
}
