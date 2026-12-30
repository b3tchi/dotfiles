// Package main hosts the hotkeyd daemon binary. This file is the Go
// transcription of hotkeyd/binds.py's declarative bind table (sp021 Task 6,
// bd dotfiles-ylmp.5) — same chords, same actions, same layers, expressed in
// the internal/bind package's types instead of binds.py's dataclasses.
//
// Kept a straight port rather than a redesign: every group below carries a
// short comment naming the binds.py group it came from, so a diff against
// binds.py stays legible group by group. The rationale prose that lives
// alongside each group in binds.py (why this chord and not that one, what
// broke before, what was measured on which display) is NOT duplicated here —
// binds.py remains the source of truth for that history for the duration of
// the parallel-run window; TestGoldenDumpParity is what keeps this table
// from silently drifting away from it.
//
// us020 (per-display $mod qualifiers, bind.Bind.DisplayMod) has not shipped
// in binds.py as of this port (status: draft) — see docs/notes/us020.md — so
// no DisplayMod-qualified entries appear below. The two motivating cases
// named in that story ($mod+w and a native-only Alt+Tab) are correspondingly
// ABSENT from binds.py itself right now and so are absent here too; adding
// them is a Python change first, a Go change (and a DisplayMod field) second.
//
// # A malformed entry fails go build, not go test
//
// binds.py's Bind is a Python dataclass: `chord: str` is a type HINT, never
// enforced at construction, so `Bind(42, 'kill')` or `Bind('$mod+q', 5)`
// builds a Bind object just fine and is only caught later, at runtime, by
// validate() walking the table. bind.Bind is a real Go struct, so the same
// mistakes are a compiler error before any binary exists — no runtime check
// needed for these at all. For instance, this does NOT compile:
//
//	// cannot use 42 (untyped int constant) as string value in struct literal
//	bind.Bind{Chord: 42, Actions: []bind.Action{bind.Command("focus left")}}
//
//	// cannot use "focus left" (untyped string constant) as bind.Action value
//	// in array or slice literal: bind.Command("focus left") is needed
//	bind.Bind{Chord: "$mod+q", Actions: []bind.Action{"focus left"}}
//
//	// missing field Layer in struct literal of type bind.EnterLayer
//	// (only when using keyed-and-unkeyed mixed literals; EnterLayer{} alone
//	// compiles with Layer=="" and is instead caught by Validate's R13 —
//	// "enters a layer which does not exist" — since "" is never a real
//	// layer name. The FIELD TYPE is what the compiler enforces; whether a
//	// non-empty string names a REAL layer is necessarily a runtime check on
//	// both sides, because it depends on the rest of the table.)
//	bind.EnterLayer{NotAField: "nav"}
//
// bind.Validate (internal/bind, bd dotfiles-ylmp.4) is what still runs at
// test time in this package (TestValidatorOverRealTable_BothModResolutions)
// — it catches exactly the class of problem no compiler can: duplicate
// chords, the reserved panic chord, a layer with no exit_keys, and so on.
package main

import (
	"fmt"
	"sort"

	"hotkeyd/internal/bind"
)

// ---------------------------------------------------------------------------
// shared constants — verbatim from binds.py's WS_SWITCH / NAV_STEP /
// QS_OVERLAY and the quickshell script paths named inline in its table.
// ---------------------------------------------------------------------------

const (
	wsSwitch  = "~/.local/bin/ws-switch.nu"
	navStep   = "5 px or 5 ppt"
	qsOverlay = "~/.dotfiles/quickshell/qs-overlay.sh"

	qsScreenshot = "~/.dotfiles/quickshell/qs-screenshot.sh"
	qsNotif      = "~/.dotfiles/quickshell/qs-notif.sh"
	qsClip       = "~/.dotfiles/quickshell/qs-clip.sh"
)

// cmdAction and runAction wrap the single-action-slice shape every Bind.Actions
// needs, mirroring binds.py's actions_of() collapsing "one action or many"
// into always-a-list on the Go side (see bind.Action's doc).
func cmdAction(s string) []bind.Action { return []bind.Action{bind.Command(s)} }
func runAction(s string) []bind.Action { return []bind.Action{bind.Run{Cmd: s}} }

// ---------------------------------------------------------------------------
// direction tables — Go twin of binds.py's _DIRS / _ARROWS. Shared by the
// nav layer, the standalone resize layer, and the global directional group
// so the four ways "left" gets spelled cannot drift apart from each other,
// same argument binds.py makes for keeping one source table.
// ---------------------------------------------------------------------------

type dirEntry struct {
	key    string // letter keysym: h, j, k, l
	focus  string // "focus"/"move" direction word
	resize string // "resize" verb, e.g. "shrink width"
}

// Order matches binds.py's _DIRS dict literal (h, j, k, l).
var dirs = []dirEntry{
	{"h", "left", "shrink width"},
	{"j", "down", "grow height"},
	{"k", "up", "shrink height"},
	{"l", "right", "grow width"},
}

type arrowEntry struct {
	arrow string // X keysym name: Left, Down, Up, Right
	dir   string // the letter key it mirrors
}

// Order matches binds.py's _ARROWS dict literal (Left, Down, Up, Right).
var arrows = []arrowEntry{
	{"Left", "h"},
	{"Down", "j"},
	{"Up", "k"},
	{"Right", "l"},
}

// arrowsForDir returns every arrow keysym that mirrors letter key dirKey —
// binds.py's `[a for a, d in _ARROWS.items() if d == key]`.
func arrowsForDir(dirKey string) []string {
	var out []string
	for _, a := range arrows {
		if a.dir == dirKey {
			out = append(out, a.arrow)
		}
	}
	return out
}

// dirByKey looks up a dirEntry by its letter key, for the resize layer's
// arrow pass (binds.py indexes `_DIRS[key][1]` there).
func dirByKey(key string) dirEntry {
	for _, d := range dirs {
		if d.key == key {
			return d
		}
	}
	panic("cmd/hotkeyd: no dirEntry for key " + key) // unreachable: arrows only ever names dirs' own keys
}

// navBinds is binds.py's _nav_binds(kind): the nav layer's own bare-keysym
// table, one call per sublayer kind ("focus" is the layer's own binds,
// "move" and "resize" are its Mod sublayers).
func navBinds(kind string) []bind.Bind {
	var out []bind.Bind
	for _, d := range dirs {
		keys := append([]string{d.key}, arrowsForDir(d.key)...)
		for _, k := range keys {
			switch kind {
			case "focus":
				out = append(out, bind.Bind{Chord: k, Actions: cmdAction("focus " + d.focus)})
			case "move":
				out = append(out, bind.Bind{Chord: k, Actions: cmdAction("move " + d.focus)})
			default: // "resize"
				out = append(out, bind.Bind{Chord: k, Actions: cmdAction(fmt.Sprintf("resize %s %s", d.resize, navStep))})
			}
		}
	}
	return out
}

// controlsBinds is the controls layer's table: one hwctl step per letter,
// dir "+" or "-". Holding b keeps stepping brightness; everything else is one
// step per press.
func controlsBinds(dir string) []bind.Bind {
	var out []bind.Bind
	for _, c := range []struct{ key, control string }{
		{"v", "volume"},
		// m: mute, a toggle; the same pactl mute the bar's volume tap
		// flips, so either undoes the other
		{"m", "mute"},
		{"b", "brightness"}, {"r", "rotation"},
		// f: the session's font size, as the output scale (hwctl toggles
		// 1.5/2, both keep the kwi3 module grid whole device pixels)
		{"f", "scale"},
		// o, k, s step the idle chain's delays: screen (o)ff, auto-loc(k),
		// auto-(s)uspend; the rest are toggles, which + and - both flip
		{"a", "autorotate"}, {"o", "screenoff"}, {"k", "autolock"},
		{"s", "autosuspend"}, {"w", "wifi"}, {"t", "bluetooth"},
		{"n", "nfc"}, {"g", "gps"},
		// l: the flash LED as a torchlight (the panel's torch(l)ight)
		{"l", "torch"},
	} {
		out = append(out, bind.Bind{
			Chord:   c.key,
			Actions: runAction("$HOME/.local/bin/hwctl " + c.control + " " + dir),
			Repeat:  c.control == "brightness",
		})
	}
	// The volume keys step the picked control inside the layer (volume until a
	// tap picks another), in their own direction whatever dir is (volKeyBinds).
	return append(out, volKeyBinds(false)...)
}

// cameraSnap / cameraClose / cameraStep drive quickshell's CameraOverlay
// (sp041) through qs-overlay.sh. Terminal keys (snap, close) run their verb
// and hand the keyboard back at once; step keys (near/far, refocus, auto,
// brighter/darker) run their verb and STAY in the layer, and may Repeat
// (adr0041). The camera layer has NO OnExit on purpose: leaving the layer
// from a terminal key would dispatch it in the same instant, and a close
// racing the snap killed the photo. (Ending the layer from the overlay
// instead is refused: a chord-entered layer outranks external set-layer
// requests, adr0022.) An involuntary exit - hotkeyd killed when the screen
// locks - is covered by the overlay's own auto-close. User decision
// 2026-11-22; step keys per [[adr0041]].
func cameraSnap() []bind.Action {
	return []bind.Action{bind.Run{Cmd: qsOverlay + " camera-snap"}, bind.ExitLayer{}}
}

func cameraClose() []bind.Action {
	return []bind.Action{bind.Run{Cmd: qsOverlay + " camera-close"}, bind.ExitLayer{}}
}

func cameraStep(verb string) []bind.Action {
	return runAction(qsOverlay + " camera-" + verb)
}

// cameraStepBinds is the camera layer's step keys, one scheme for all three
// (user 2026-11-26; focus moved n -> f 2026-11-30): f focus, e exposure,
// i ISO, w white balance; the bare key steps up
// (nearer / brighter / higher ISO), held Alt or Shift steps down (dir "-"),
// held Ctrl resets (dir "0": far focus, auto exposure, auto ISO); l switches
// the lens (rear / front / default). Steps repeat when held; resets and the
// lens switch do not.
func cameraStepBinds(dir string) []bind.Bind {
	verbs := map[string][5]string{
		"+": {"near", "brighter", "iso-up", "lens", "wb-up"},
		"-": {"far", "darker", "iso-down", "lens-front", "wb-down"},
		"0": {"refocus", "ae-auto", "iso-auto", "lens-default", "wb-auto"},
	}[dir]
	rep := dir != "0"
	return []bind.Bind{
		{Chord: "f", Actions: cameraStep(verbs[0]), Repeat: rep},
		{Chord: "s", Actions: cameraStep(verbs[1]), Repeat: rep},
		{Chord: "i", Actions: cameraStep(verbs[2]), Repeat: rep},
		// l switches the lens (sp046): rear / front / default. Never repeats:
		// every switch re-opens the camera pipeline.
		{Chord: "l", Actions: cameraStep(verbs[3])},
		// w white balance presets (user 2026-11-30): warmer K up, Alt down,
		// Ctrl AWB; steps a preset each press, no repeat
		{Chord: "w", Actions: cameraStep(verbs[4])},
	}
}

// enterControls opens the controls layer with volume picked again, so the
// volume keys start on volume whatever a tap picked last time.
var enterControls = []bind.Action{
	bind.Run{Cmd: "$HOME/.local/bin/hwctl select volume"},
	bind.EnterLayer{Layer: "controls"},
}

// volKeyBinds: the hardware volume keys. enter (the global table): they only
// open the controls layer, a second way in beside $mod+c for a tablet's side
// buttons, and step nothing. Inside the layer (enter false) they step the
// control picked by a tap on its row in the panel (hwctl select), volume
// until one is; held keeps stepping (hwctl takes one step per press for a
// control that would flap).
func volKeyBinds(enter bool) []bind.Bind {
	var out []bind.Bind
	for _, k := range []struct{ key, dir string }{
		{"XF86AudioRaiseVolume", "+"}, {"XF86AudioLowerVolume", "-"},
	} {
		acts := runAction("$HOME/.local/bin/hwctl selected " + k.dir)
		if enter {
			acts = enterControls
		}
		out = append(out, bind.Bind{Chord: k.key, Actions: acts, Repeat: !enter})
	}
	return out
}

// resizeLayerBinds is binds.py's _resize_layer_binds(): the standalone
// resize mode's table. NOT navBinds("resize") — see binds.py's comment on
// why the coarse/fine (5px letters / 10px arrows) split is carried
// separately here.
func resizeLayerBinds() []bind.Bind {
	var out []bind.Bind
	for _, d := range dirs {
		out = append(out, bind.Bind{Chord: d.key, Actions: cmdAction(fmt.Sprintf("resize %s 5 px or 5 ppt", d.resize))})
	}
	for _, a := range arrows {
		out = append(out, bind.Bind{
			Chord:   a.arrow,
			Actions: cmdAction(fmt.Sprintf("resize %s 10 px or 10 ppt", dirByKey(a.dir).resize)),
		})
	}
	return out
}

// workspaceBinds is binds.py's _workspace_binds(): the 8-wide switch /
// move-container / move-and-follow group, indexed by display position via
// ws-switch.nu rather than by i3 workspace name.
func workspaceBinds() []bind.Bind {
	var out []bind.Bind
	for n := 1; n <= 8; n++ {
		out = append(out,
			bind.Bind{Chord: fmt.Sprintf("$mod+%d", n), Actions: runAction(fmt.Sprintf("%s %d", wsSwitch, n))},
			bind.Bind{Chord: fmt.Sprintf("$mod+Ctrl+%d", n), Actions: runAction(fmt.Sprintf("%s %d move", wsSwitch, n))},
			bind.Bind{Chord: fmt.Sprintf("$mod+Shift+%d", n), Actions: runAction(fmt.Sprintf("%s %d follow", wsSwitch, n))},
		)
	}
	return out
}

// directionalBinds is binds.py's _directional_binds(): the global
// $mod+hjkl/arrows focus group and its $mod+Shift move counterpart, built
// from the SAME dirs/arrows tables the nav layer uses.
func directionalBinds() []bind.Bind {
	var out []bind.Bind
	for _, d := range dirs {
		keys := append([]string{d.key}, arrowsForDir(d.key)...)
		for _, k := range keys {
			out = append(out,
				bind.Bind{Chord: "$mod+" + k, Actions: cmdAction("focus " + d.focus)},
				bind.Bind{Chord: "$mod+Shift+" + k, Actions: cmdAction("move " + d.focus)},
			)
		}
	}
	return out
}

// ---------------------------------------------------------------------------
// Layers — Go twin of binds.py's LAYERS dict. Four layers: nav (with move /
// resize Mod sublayers), the standalone resize mode, the one-shot system
// mode, and the hold-modifier alt-tab switcher.
// ---------------------------------------------------------------------------

// init removes the chords a host build does not bind (hostDroppedLayerBinds,
// host_<name>.go) from the shared layers, before anything reads Layers.
func init() {
	for name, drop := range hostDroppedLayerBinds {
		lay, ok := Layers[name]
		if !ok {
			continue
		}
		kept := make([]bind.Bind, 0, len(lay.Binds))
		for _, b := range lay.Binds {
			if _, gone := drop[b.Chord]; !gone {
				kept = append(kept, b)
			}
		}
		lay.Binds = kept
		Layers[name] = lay
	}
}

var Layers = map[string]bind.Layer{
	// was i3 `mode "nav"` (dotfiles-5u6m). Bare keys focus, held Ctrl moves,
	// held Alt resizes.
	"nav": {
		Binds: navBinds("focus"),
		Mods: map[string]bind.Mod{
			"move":   {Modifier: "Ctrl", Binds: navBinds("move")},
			"resize": {Modifier: "Mod1", Binds: navBinds("resize")},
		},
		ExitKeys: []string{"q", "Escape", "Return"},
	},

	// was i3 `mode "resize"` (dotfiles-hwds.48). Entered by $mod+r,
	// persistent, left with q / Escape / Return.
	"resize": {
		Binds:    resizeLayerBinds(),
		ExitKeys: []string{"q", "Escape", "Return"},
	},

	// was i3 `mode "$mode_system"` (dotfiles-hwds.38). Entered by $mod+0;
	// one key, one action, back to default (ONE-SHOT).
	"system": {
		Binds: []bind.Bind{
			{Chord: "l", Actions: runAction("i3exit lock")},
			{Chord: "e", Actions: runAction("i3exit logout")},
			{Chord: "u", Actions: runAction("i3exit switch_user")},
			{Chord: "s", Actions: runAction("i3exit suspend")},
			{Chord: "h", Actions: runAction("i3exit hibernate")},
			{Chord: "r", Actions: runAction("i3exit reboot")},
			{Chord: "p", Actions: runAction("i3exit shutdown")},
		},
		ExitKeys: []string{"q", "Escape", "Return"},
		OneShot:  true,
	},

	// Device controls (entered by $mod+c): a letter steps one
	// control up, held Alt or Shift steps it down, or flips a toggle (auto-rotate,
	// radios, GPS); persistent like nav, left with q / Escape / Return.
	// hwctl does the work.
	"controls": {
		Binds: controlsBinds("+"),
		Mods: map[string]bind.Mod{
			"reverse":       {Modifier: "Mod1", Binds: controlsBinds("-")},
			"reverse-shift": {Modifier: "Shift", Binds: controlsBinds("-")},
		},
		ExitKeys: []string{"q", "Escape", "Return"},
	},

	// was quickshell/qs-keymon.py + four `nop` grabs in i3 (dotfiles-hwds.40).
	// Alt-tab switcher: a HOLD layer ($mod), Tab/w cycle, Escape/Return
	// cancel/confirm and leave, space hands off to the overlay for search,
	// q is the exit_keys floor.
	"switcher": {
		Binds: []bind.Bind{
			{Chord: "Tab", Actions: runAction(qsOverlay + " switcher")},
			{Chord: "w", Actions: runAction(qsOverlay + " switcher")},
			{Chord: "ISO_Left_Tab", Actions: runAction(qsOverlay + " switcher-prev")},
			{Chord: "space", Actions: []bind.Action{
				bind.Run{Cmd: qsOverlay + " switcher-search"}, bind.ExitLayer{}}},
			{Chord: "Escape", Actions: []bind.Action{
				bind.Run{Cmd: qsOverlay + " switcher-cancel"}, bind.ExitLayer{}}},
			{Chord: "Return", Actions: []bind.Action{
				bind.Run{Cmd: qsOverlay + " switcher-confirm"}, bind.ExitLayer{}}},
		},
		Hold:          "$mod",
		OnHoldRelease: runAction(qsOverlay + " switcher-confirm"),
		ExitKeys:      []string{"q"},
		// dispatched on every INVOLUNTARY exit (dotfiles-hwds.51), so a
		// stranded overlay never sits on screen holding the keyboard.
		OnExit: runAction(qsOverlay + " switcher-cancel"),
	},

	// Camera viewfinder (phone): entered by $mod+f together with
	// `qs-overlay.sh camera-open` (host_phone.go), which shows quickshell's
	// CameraOverlay (sp041). Only space takes the photo (user 2026-11-28), Escape / q
	// close the preview without one; both leave the layer. f / Alt+f /
	// Ctrl+f focus near / far / reset (n until 2026-11-30), s / Alt+s / Ctrl+s (e until 2026-12-07) shutter / exposure brighter /
	// darker / auto, i / Alt+i / Ctrl+i ISO up / down / auto step and stay
	// (adr0041, cameraStepBinds), as does t (still stacking on / off); the layer has no OnExit (see cameraSnap). The exit key is
	// BackSpace, not q: exit keys are matched before binds and skip OnExit,
	// so an exit q could never close the preview. BackSpace hands the
	// keyboard back and leaves the preview up; $mod+f re-enters. No chord
	// reaches it on a host without the camera. qs-overlay.sh clears the
	// layer when camera-open fails, so these grabs never sit there with no
	// preview on screen.
	"camera": {
		Binds: append([]bind.Bind{
			{Chord: "space", Actions: cameraSnap()},
			{Chord: "Escape", Actions: cameraClose()},
			{Chord: "q", Actions: cameraClose()},
			// t toggles still stacking on / off (tripod): the stack is
			// summed unaligned, so hand-held it ghosts (user 2026-12-08)
			{Chord: "t", Actions: cameraStep("stack")},
		}, cameraStepBinds("+")...),
		Mods: map[string]bind.Mod{
			"reverse":       {Modifier: "Mod1", Binds: cameraStepBinds("-")},
			"reverse-shift": {Modifier: "Shift", Binds: cameraStepBinds("-")},
			"reset":         {Modifier: "Ctrl", Binds: cameraStepBinds("0")},
		},
		ExitKeys: []string{"BackSpace"},
		// No OnExit: see cameraSnap.
	},

	// was i3 `mode "screenshot"` (sp024, bd dotfiles-0tv1.2) — the AIMING
	// phase of the screenshot gesture, and the SECOND External layer.
	//
	// quickshell/qs-screenshot.sh raises this before it starts the selector,
	// so Bar.qml paints its hint strip (`w` = whole screen, Esc = cancel) and
	// qs-focus-border.py reddens the ring around the focused window — "this
	// is what `w` would capture". Cleared by the launcher's single
	// unconditional `set-layer default` on every exit path, which covers this
	// layer and "screenshot-drag" alike (whichever is up when the capture
	// ends).
	//
	// It travelled as a real i3 mode until sp024, for the same reason the
	// drag phase did: i3's mode-change IPC was the only channel already wired
	// to every consumer. The daemon's layer feed is that channel now, and
	// Bar.qml:333 already prefers ANY non-default daemon layer over i3Mode,
	// so the i3 `mode "screenshot" {}` block is DELETED in the same commit
	// this declaration arrives — never left beside it (a signal in two
	// channels is the double-fire class ft011 exists to kill).
	//
	// Its Escape/q bindsyms went with the block, and that is safe rather than
	// merely tidy: i3 now stays in `default` for the whole capture, so there
	// is no stuck MODE for Escape to unstick — the dotfiles-ux1 failure class
	// dissolves rather than needing a replacement. A stranded layer (launcher
	// SIGKILLed mid-aiming) costs a stuck hint strip and a red ring and
	// NOTHING ELSE, because an External layer holds zero grabs; `hotkeyd.sh
	// restart` clears it. While the selector is alive its own seat grab owns
	// the keys in-process, which is why the keyboard is never at stake here.
	//
	// KNOWN LIMITATION, accepted at sp024: with the daemon absent (panic
	// linked, sway session, hotkeyd dead) the launcher's `set-layer` fails
	// under `|| true` and NOTHING paints — no strip, no ring. The capture
	// still works. Pixels, never keys.
	"screenshot": {External: true},

	// was i3 `mode "screenshot-drag"` (sp023, bd dotfiles-1m4t.5) — the
	// FIFTH layer shape, and the only one no chord can reach.
	//
	// quickshell/qs-region.py raises this the instant the user starts
	// drawing a region, so quickshell/qs-focus-border.py (a SEPARATE
	// process, with no access to the overlay's in-memory drag state) can
	// drop the red "this is what `w` would capture" highlight that goes
	// stale the moment an arbitrary region is being drawn. It used to
	// travel as a real i3 mode over `i3-msg mode screenshot-drag`, because
	// i3's mode-change IPC event was the only channel already wired to
	// both processes; the daemon's own layer feed is that channel now, so
	// the i3 mode block is deleted rather than kept beside this (a signal
	// in two channels is the double-fire class ft011 exists to kill).
	//
	// DECLARES NOTHING BUT THE FLAG, and that is the design, not brevity
	// (sp023 plan decision 1; rule R28 refuses any behavioral field here
	// by name). It holds zero grabs and does not shadow the global table
	// while active: during a drag the overlay owns a seat grab over all
	// input anyway, so daemon grabs would be inert — and a STRANDED
	// external layer (both the overlay and its launcher dying without
	// clearing) must therefore cost pixels, never keys (us019 AC5). There is
	// no keyboard escape to name any more and none is needed: sp024 deleted
	// the `mode "screenshot"` block that used to be one, i3 stays in
	// `default` through the whole gesture, and a stranded layer leaves the
	// full global bind table reachable. `hotkeyd.sh restart` clears the
	// pixels.
	//
	// Entered and left ONLY by `hotkeyd set-layer <name>` / `set-layer
	// default` — never by a keystroke, which is why the R20 "a layer with
	// no ExitKeys can never be left" rule exempts this shape.
	"screenshot-drag": {External: true},
}

// ---------------------------------------------------------------------------
// Binds — Go twin of binds.py's BINDS list, group by group in the same
// order binds.py declares them.
// ---------------------------------------------------------------------------

// Binds is the daemon's global bind table.
var Binds = buildBinds()

// buildBinds is the shared table with this machine's overrides laid over it.
func buildBinds() []bind.Bind {
	shared, _ := splitHostOverrides(hostOverrides(), Kwi3OnlyBinds)
	return applyHostOverrides(buildSharedBinds(), shared)
}

// buildSharedBinds is the table every machine starts from.
func buildSharedBinds() []bind.Bind {
	out := []bind.Bind{
		// SCOPED TO THE T6 CUTOVER (dotfiles-hwds.16): only the nav entry
		// chord, because nav is the group T6 migrates.
		{Chord: "$mod+o", Actions: []bind.Action{bind.EnterLayer{Layer: "nav"}}},
	}

	// ---- THE ENTRY-POINT GROUP (dotfiles-hwds.33) -------------------------
	// Terminal, launcher, project picker — the three binds i3/config carried
	// itself rather than delegating to config.common.
	out = append(out,
		bind.Bind{Chord: "$mod+Return", Actions: runAction("~/.local/bin/wm-launch-terminal st")},
		bind.Bind{Chord: "$mod+d", Actions: runAction(qsOverlay + " launcher")},
		bind.Bind{Chord: "$mod+p", Actions: runAction(qsOverlay + " projects")},
		// sp049 / ft011: carapace command dialog (quickshell Cmdline.qml).
		bind.Bind{Chord: "$mod+x", Actions: runAction("~/.dotfiles/quickshell/qs-cmdline.sh toggle")},
		// Today's org.nvim journal in a new terminal.
		bind.Bind{Chord: "$mod+i", Actions: runAction("~/.dotfiles/nvim/org-journal")},
	)

	// ---- THE WORKSPACE GROUP (dotfiles-hwds.34) ---------------------------
	// 26 chords: the number row in three rows (switch/move/move+follow) plus
	// the two `workspace next|prev` arrows sharing the group's $mod+Ctrl shape.
	out = append(out, workspaceBinds()...)
	out = append(out,
		bind.Bind{Chord: "$mod+Ctrl+Right", Actions: cmdAction("workspace next")},
		bind.Bind{Chord: "$mod+Ctrl+Left", Actions: cmdAction("workspace prev")},
	)

	// ---- THE LAYOUT GROUP (dotfiles-hwds.36) ------------------------------
	// 12 chords: border style, split orientation, layout mode, fullscreen,
	// sticky, scratchpad, focus-parent. Plain i3 commands, no run().
	out = append(out,
		bind.Bind{Chord: "$mod+u", Actions: cmdAction("border none")},
		bind.Bind{Chord: "$mod+y", Actions: cmdAction("border pixel 4")},
		// Verbatim from i3, "bellow" typo and all — a cutover moves a bind,
		// it does not quietly reword the notification.
		bind.Bind{Chord: "$mod+s", Actions: cmdAction("split h;exec notify-send 'tile side'")},
		bind.Bind{Chord: "$mod+b", Actions: cmdAction("split v;exec notify-send 'tile bellow'")},
		bind.Bind{Chord: "$mod+q", Actions: cmdAction("split toggle")},
		bind.Bind{Chord: "$mod+z", Actions: cmdAction("fullscreen toggle")},
		bind.Bind{Chord: "$mod+t", Actions: cmdAction("layout tabbed")},
		bind.Bind{Chord: "$mod+e", Actions: cmdAction("layout toggle split")},
		bind.Bind{Chord: "$mod+Shift+p", Actions: cmdAction("sticky toggle")},
		bind.Bind{Chord: "$mod+a", Actions: cmdAction("focus parent")},
		bind.Bind{Chord: "$mod+Shift+minus", Actions: cmdAction("move scratchpad")},
		bind.Bind{Chord: "$mod+minus", Actions: cmdAction("scratchpad show")},
	)

	// ---- THE DIRECTIONAL GROUP (dotfiles-hwds.37) -------------------------
	// 16 chords: $mod+hjkl/arrows focus, $mod+Shift+ forms move.
	out = append(out, directionalBinds()...)

	// ---- THE SCREENSHOT GROUP (dotfiles-hwds.39) --------------------------
	// Print with no modifier at all (base mask 0), plus the on_release
	// window-capture and selection-capture pair, plus the quickshell region
	// picker.
	out = append(out,
		bind.Bind{Chord: "Print", Actions: runAction("i3-scrot")},
		bind.Bind{Chord: "$mod+Print", Actions: runAction("i3-scrot -w"), OnRelease: true},
		bind.Bind{Chord: "$mod+Shift+Print", Actions: runAction("i3-scrot -s"), OnRelease: true},
		// OnRelease like its two siblings above (dotfiles-b3d4). On PRESS a
		// held chord relaunches the launcher for as long as it is down: each
		// launch kills the previous SELECTOR but not the previous LAUNCHER,
		// which then runs its unconditional `set-layer default` and clears
		// the layer the newer launch just raised — the aiming strip and ring
		// flicker in and out. Release fires once per physical gesture.
		bind.Bind{Chord: "$mod+Shift+s", Actions: runAction(qsScreenshot), OnRelease: true},
	)

	// ---- THE SYSTEM MODE (dotfiles-hwds.38) -------------------------------
	// One chord: the seven session actions live in Layers["system"].
	out = append(out, bind.Bind{Chord: "$mod+0", Actions: []bind.Action{bind.EnterLayer{Layer: "system"}}})

	// ---- THE CONTROLS MODE (dotfiles-m1re) ---------------------------------
	// One chord: volume, brightness, rotation, radios, GPS live in
	// Layers["controls"]. Was kwi3-only while hwctl's rotation was KWin's
	// kscreen-doctor alone; hwctl now drives xrandr under X11, so i3 gets it too.
	out = append(out, bind.Bind{Chord: "$mod+c", Actions: enterControls})
	// The volume keys enter it too, and only that (volKeyBinds).
	out = append(out, volKeyBinds(true)...)

	// ---- THE ALT-TAB SWITCHER (dotfiles-hwds.40) --------------------------
	// One chord (the second, $mod+w, was removed — dotfiles-hwds.50 — and
	// stays removed here; see the package doc for why us020 does not bring
	// it back yet). The action is a tuple: open the overlay AND take the
	// layer in one gesture.
	out = append(out, bind.Bind{
		Chord: "$mod+Tab",
		Actions: []bind.Action{
			bind.Run{Cmd: qsOverlay + " switcher"},
			bind.EnterLayer{Layer: "switcher"},
		},
	})

	// ---- THE OVERLAY GROUP (dotfiles-hwds.43) -----------------------------
	// Notification browser and clipboard picker toggles.
	out = append(out,
		bind.Bind{Chord: "$mod+n", Actions: runAction(qsNotif + " toggle")},
		bind.Bind{Chord: "$mod+v", Actions: runAction(qsClip + " toggle")},
	)

	// ---- THE APPS + SESSION GROUP (dotfiles-hwds.46) ----------------------
	// Lock, a launcher, an exit-with-confirmation nagbar. ($mod+F5/mocp
	// stays dropped — dotfiles-hwds.47.)
	out = append(out,
		bind.Bind{Chord: "$mod+9", Actions: runAction("blurlock")},
		bind.Bind{Chord: "$mod+Ctrl+m", Actions: runAction("terminal -e 'alsamixer'")},
		// The nagbar's own quoting, preserved exactly (b0c9f27e).
		bind.Bind{Chord: "$mod+Shift+e", Actions: runAction(
			"i3-nagbar -t warning -m 'You pressed the exit shortcut. Do you really" +
				" want to exit i3? This will end your X session.'" +
				" -b 'Yes, exit i3' 'i3-msg exit'")},
	)

	// ---- THE RESIZE MODE (dotfiles-hwds.48) --------------------------------
	// One chord: the ten resize verbs live in Layers["resize"].
	out = append(out, bind.Bind{Chord: "$mod+r", Actions: []bind.Action{bind.EnterLayer{Layer: "resize"}}})

	return out
}

// splitHostOverrides parts this machine's overrides into those for the
// shared table and those for a chord of kwi3Only, which effectiveBinds
// appends after it - so each chord is overridden in one place only and a
// kwi3-only chord is never added a second time as an extra.
func splitHostOverrides(over map[string][]bind.Action, kwi3Only []bind.Bind) (shared, kwi3 map[string][]bind.Action) {
	only := map[string]bool{}
	for _, b := range kwi3Only {
		only[b.Chord] = true
	}
	shared, kwi3 = map[string][]bind.Action{}, map[string][]bind.Action{}
	for chord, acts := range over {
		if only[chord] {
			kwi3[chord] = acts
		} else {
			shared[chord] = acts
		}
	}
	return shared, kwi3
}

// applyHostOverrides lays this machine's overrides (host_*.go, picked by
// build tag) over the shared table: a chord already in it keeps its place
// and takes the override's actions, a nil override drops the chord, and a
// chord the table lacks is appended, in sorted order so the build is
// reproducible. The shared table stays the one source for every chord a
// machine does not name.
func applyHostOverrides(binds []bind.Bind, over map[string][]bind.Action) []bind.Bind {
	if len(over) == 0 {
		return binds
	}
	out := make([]bind.Bind, 0, len(binds)+len(over))
	seen := map[string]bool{}
	for _, b := range binds {
		acts, ok := over[b.Chord]
		if !ok {
			out = append(out, b)
			continue
		}
		seen[b.Chord] = true
		if acts == nil {
			continue
		}
		b.Actions = acts
		out = append(out, b)
	}
	extra := make([]string, 0, len(over))
	for chord, acts := range over {
		if !seen[chord] && acts != nil {
			extra = append(extra, chord)
		}
	}
	sort.Strings(extra)
	for _, chord := range extra {
		out = append(out, bind.Bind{Chord: chord, Actions: over[chord]})
	}
	return out
}

// Kwi3OnlyBinds is grabbed ONLY on a kwi3 session (main.go merges it into
// the active table whenever $KWI3SOCK is set, never for a plain i3/sway
// session) — bd kwi3-55l.1.
//
// $mod+Shift+q (i3's "kill") is deliberately absent from Binds/buildBinds()
// above: i3/config.common's own comment calls it out as "STILL i3's, on
// purpose... a key whose job is to deal with a window that is already
// misbehaving belongs in the engine that cannot lose its grabs" — the same
// argument $mod+Shift+c (reload) and the panic chord get. On a REAL i3
// session that reasoning holds: i3's native `bindsym $mod+Shift+q kill`
// keeps working even if this daemon crashes, and Binds staying silent on
// that chord is what keeps `check --ownership` from ever reporting it as a
// BOTH collision (ownership_test.go; the daemon must own a chord XOR i3
// does, never both — a chord bound in both places double-fires with no
// BadAccess to warn, internal/bind's own doc).
//
// A kwi3 session has no i3 process at all, so that fallback is not merely
// redundant there, it is ABSENT — $mod+Shift+q reached nobody (kwi3-55l.1:
// "does nothing" on 3392). This daemon IS the engine that cannot lose its
// grabs on that display (same argument, different engine), so it takes
// ownership of the chord for kwi3 sessions specifically, translated by
// internal/kwi3rpc (kill -> window.close{}, i.e. the FOCUSED window — see
// translate.go) exactly like every other chord this daemon already routes
// over $KWI3SOCK. Kept out of the base Binds table (rather than adding it
// there unconditionally) so a real i3 session's grab set — and therefore
// `check --ownership` run against the real i3/config.common — is completely
// unaffected; main.go's effectiveBinds is the only thing that ever sees
// both slices at once.
//
// $mod+Shift+c is i3's own "reload" chord, absent from Binds for the same
// reason. On kwi3 it restarts the window manager in place (kwi3-tusy.1):
// kwi3-restart has kwi3 exec itself under the same pid - so this daemon and
// the bar stay up - and the new process takes every window over in its old
// slot. A Run, not a Command: the restart takes the rpc socket down
// mid-call, and the wrapper is what waits for the new one. Named by $HOME/.local/bin,
// where rotz's kwi3 dot links it, because a display-manager login's PATH
// need not include that directory. Through kwi3-scale (kwi3/kwi3-scale), which
// runs kwi3-restart with this session's font size kept.
var Kwi3OnlyBinds = []bind.Bind{
	{Chord: "$mod+Shift+q", Actions: cmdAction("kill")},
	{Chord: "$mod+Shift+c", Actions: runAction("$HOME/.local/bin/kwi3-scale reload")},
}
