import QtQuick
import QtTest
import "config/Common/LongExposure.js" as L
import "config/Common/CameraReadout.js" as R

// sp047 T4: long rungs, countdown and readout (run by test-long-exposure.sh)
TestCase {
    name: "LongExposure"

    function st(over) {
        var s = {long: 0, limit: false, auto: false, front: false, dir: ""}
        for (var k in over) s[k] = over[k]
        return s
    }

    // brighter (e) at the longest normal manual exposure walks the rungs
    function test_rungUpFromLimit() {
        var r = L.up(st({limit: true, dir: "up"}))
        compare(r.kind, "long"); compare(r.ms, 1000)
        compare(L.up(st({long: 1000})).ms, 1300)
        compare(L.up(st({long: 2000})).ms, 2500)
        compare(L.up(st({long: 5000})).ms, 6000)
        compare(L.up(st({long: 30000})).ms, 60000)       // last dial rung -> 1 min
        compare(L.up(st({long: 60000})).kind, "hold")     // top rung: stays
        // not at the limit, or auto: the module's own step
        compare(L.up(st({limit: false})).kind, "step")
        compare(L.up(st({auto: true, limit: true, dir: "up"})).kind, "step")
    }

    // exposureLimit is set at BOTH ends (module clamps both ways): only a
    // limit reached by a brighter step is the top that leads to 1 s
    function test_limitByDarkerIsNotTheTop() {
        compare(L.up(st({limit: true, dir: "down"})).kind, "step")
        compare(L.up(st({limit: true, dir: ""})).kind, "step")      // unknown (auto, ISO, lens)
        compare(L.up(st({limit: true})).kind, "step")
        // a brighter step from the bottom is a normal step that says "up"
        compare(L.up(st({limit: true, dir: "down"})).dir, "up")
        // the next e, now at the top, enters 1 s
        compare(L.up(st({limit: true, dir: "up"})).ms, 1000)
    }

    // every up/down result says which way the overlay moved last
    function test_stepDirection() {
        compare(L.up(st({})).dir, "up")
        compare(L.down(st({})).dir, "down")
        compare(L.up(st({long: 1000})).dir, "up")
        compare(L.down(st({long: 2000})).dir, "up")       // still above the top
        // back from 1 s: the module republishes the top exposure, so the next
        // e goes straight back to 1 s
        var r = L.down(st({long: 1000}))
        compare(r.kind, "normal"); compare(r.dir, "up")
        compare(L.up(st({limit: true, dir: r.dir})).ms, 1000)
        compare(L.up(st({front: true})).dir, "up")
    }

    // darker (Alt+e) walks back; from 1 s it returns to normal manual
    function test_rungDownToNormal() {
        compare(L.down(st({long: 60000})).ms, 30000)
        compare(L.down(st({long: 5000})).ms, 4000)
        compare(L.down(st({long: 1300})).ms, 1000)
        compare(L.down(st({long: 1000})).kind, "normal")
        compare(L.down(st({})).kind, "step")              // not long: module step
    }

    function test_noLongRungsOnFront() {
        compare(L.up(st({front: true, limit: true, dir: "up"})).kind, "step")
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
        compare(L.rungText(1300), "1.3 s")
        compare(L.rungText(3200), "3.2 s")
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

    // adr0042 option B (dotfiles-zeld.6): the overlay holds the keyboard
    // itself only while a long still runs
    function test_holdsKeyboard() {
        var run = {open: true, snapping: true, long: 5000, capturing: true}
        compare(L.holdsKeyboard(run), true)
        function w(over) { var s = {}; for (var k in run) s[k] = run[k]; for (var k2 in over) s[k2] = over[k2]; return s }
        compare(L.holdsKeyboard(w({long: 0})), false)        // normal still: hotkeyd keeps it
        compare(L.holdsKeyboard(w({snapping: false})), false) // done / cancelled / failed
        compare(L.holdsKeyboard(w({capturing: false})), false)// module stopped: never trap keys
        compare(L.holdsKeyboard(w({open: false})), false)
    }

    function test_keyAction() {
        var run = {open: true, snapping: true, long: 60000, capturing: true}
        compare(L.keyAction(run, "space", false), "cancel")
        compare(L.keyAction(run, "Escape", false), "cancel")
        compare(L.keyAction(run, "space", true), "ignore")    // auto-repeat of a held key
        compare(L.keyAction(run, "e", false), "ignore")
        compare(L.keyAction(run, "q", false), "ignore")
        compare(L.keyAction({open: true, snapping: false, long: 60000, capturing: false}, "space", false), "ignore")
        compare(L.keyAction({open: true, snapping: true, long: 0, capturing: true}, "Escape", false), "ignore")
    }

    // zeld.7 F1 (sp046 AC4): close drops the long rung and the exposure direction
    function test_closeClearsLongState() {
        var r = L.onClose({long: 5000, dir: "up"})
        compare(r.long, 0); compare(r.dir, "")
        compare(r.cancel, false)
        compare(L.onClose({long: 60000, dir: "up", snapping: true}).cancel, true)  // long still in flight
        compare(L.onClose({long: 0, dir: "down", snapping: true}).cancel, false)
        compare(L.onClose({long: 0, dir: "down"}).long, 0)
    }

    // zeld.7 F2: the 120 s safety timer is held while a long still runs
    function test_safetyTimerHeldDuringLongStill() {
        compare(L.safetyTimerRuns({open: true, snapping: false, long: 60000}), true)  // preview on a rung
        compare(L.safetyTimerRuns({open: true, snapping: true, long: 60000}), false)  // capturing / saving
        compare(L.safetyTimerRuns({open: true, snapping: true, long: 0}), true)       // normal still: short
        compare(L.safetyTimerRuns({open: true, snapping: false, long: 0}), true)
        compare(L.safetyTimerRuns({open: false, snapping: false, long: 0}), false)
    }

    // zeld.7 F3: the module sets exposureLimit only for a CLAMPED step, so a
    // step that lands exactly on the max leaves it false and the next e
    // (zero movement, clamped) used to be a dead press. A brighter step that
    // follows a brighter step and ends clamped is at the top: enter 1 s now.
    function test_noDeadPressAtTheTop() {
        // the clamped press after an unclamped brighter step
        compare(L.hitTop({dir: "up", limit: false}, true), true)
        // not the top: unclamped, or the previous move was not brighter
        compare(L.hitTop({dir: "up", limit: false}, false), false)
        compare(L.hitTop({dir: "down", limit: false}, true), false)  // darker's limit is the bottom
        compare(L.hitTop({dir: "", limit: false}, true), false)      // unknown: normal step first
        // already at the limit: up() itself enters 1 s, nothing to add
        compare(L.hitTop({dir: "up", limit: true}, true), false)
        // auto / front / long: the step is not a plain manual step
        compare(L.hitTop({dir: "up", limit: false, auto: true}, true), false)
        compare(L.hitTop({dir: "up", limit: false, front: true}, true), false)
        compare(L.hitTop({dir: "up", limit: false, long: 1000}, true), false)
    }

    function test_readoutLongIso() {
        compare(R.exposureText(false, 690000, 2, 400, 5000), "ISO 400 5 s")
        compare(R.exposureText(true, 690000, 2, 400, 1000), "ISO 400 1 s")
    }
    function test_readoutLongAuto() {
        compare(R.exposureText(false, 690000, 2, 0, 60000), "ISO 200 1 min")
        compare(R.exposureText(false, 690000, 2, 0, 2000), "ISO 200 2 s")
    }
    function test_readoutNormal() {
        compare(R.exposureText(false, 10000, 2, 0, 0), "ISO 200 1/100")
        compare(R.exposureText(true, 10000, 2), "ISO 200 1/100")
    }
    function test_lineStatus() {
        compare(R.line("F ∞", "5 s ISO 100", true, "3 s"), "F ∞   5 s ISO 100   3 s")
        compare(R.line("F ∞", "AE", true), "F ∞   AE   capturing…")
    }
}
