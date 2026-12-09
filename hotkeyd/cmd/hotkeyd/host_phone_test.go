//go:build phone

package main

import (
	"fmt"
	"reflect"
	"strings"
	"testing"
	"time"

	"hotkeyd/internal/bind"
	"hotkeyd/internal/kwi3rpc"
	"hotkeyd/internal/layer"
)

// phoneBind finds chord in the table the kwin input actually grabs.
func phoneBind(t *testing.T, chord string) bind.Bind {
	t.Helper()
	for _, b := range effectiveBinds("/run/kwi3.sock") {
		if b.Chord == chord {
			return b
		}
	}
	t.Fatalf("%s is not in the phone's table", chord)
	return bind.Bind{}
}

func TestPhoneTable(t *testing.T) {
	if got := phoneBind(t, "$mod+Return"); !reflect.DeepEqual(got.Actions, runAction("~/.local/bin/wm-launch-terminal foot")) {
		t.Fatalf("$mod+Return on the phone = %+v, want run wm-launch-terminal foot", got)
	}
	// Kwi3OnlyBinds is appended after the shared table; the override must
	// still reach it.
	if got := phoneBind(t, "$mod+Shift+c"); !reflect.DeepEqual(got.Actions, runAction("$HOME/.local/bin/i3reload")) {
		t.Fatalf("$mod+Shift+c on the phone = %+v, want run i3reload", got)
	}
	wantCam := []bind.Action{bind.Run{Cmd: qsOverlay + " camera-open"}, bind.EnterLayer{Layer: "camera"}}
	if got := phoneBind(t, "$mod+f"); !reflect.DeepEqual(got.Actions, wantCam) {
		t.Fatalf("$mod+f on the phone = %+v, want qs-overlay.sh camera-open + camera layer", got)
	}
	for _, mod := range bind.ModResolutions {
		if problems := bind.Validate(effectiveBinds("/run/kwi3.sock"), Layers, mod); len(problems) != 0 {
			t.Errorf("Validate(mod=%s): %v", mod, problems)
		}
	}
}

// The workspace chords go to kwi3 as RPC, by position, with nothing run on
// the phone: switch, move, move-and-follow.
func TestPhoneWorkspaceChords(t *testing.T) {
	for n := 1; n <= 8; n++ {
		cases := map[string][]kwi3rpc.Call{
			fmt.Sprintf("$mod+%d", n):      {{Method: "workspace.focus", Params: map[string]interface{}{"num": n}}},
			fmt.Sprintf("$mod+Ctrl+%d", n): {{Method: "workspace.move", Params: map[string]interface{}{"num": n}}},
			fmt.Sprintf("$mod+Shift+%d", n): {
				{Method: "workspace.move", Params: map[string]interface{}{"num": n}},
				{Method: "workspace.focus", Params: map[string]interface{}{"num": n}}},
		}
		for chord, want := range cases {
			b := phoneBind(t, chord)
			if len(b.Actions) != 1 {
				t.Fatalf("%s: %d actions, want 1", chord, len(b.Actions))
			}
			cmd, ok := b.Actions[0].(bind.Command)
			if !ok {
				t.Fatalf("%s: action %T, want a kwi3 command, not a run", chord, b.Actions[0])
			}
			got, err := kwi3rpc.Translate(string(cmd))
			if err != nil || !reflect.DeepEqual(got, want) {
				t.Fatalf("%s: Translate(%q) = %#v, %v; want %#v", chord, cmd, got, err, want)
			}
		}
	}
}

// The camera layer drives quickshell's CameraOverlay (sp041 Task 7): every
// command it runs is a qs-overlay.sh camera-* verb, and the old gst path
// (phone-cam) is gone. Only space snaps and leaves (user 2026-11-28: Return
// and f no longer take the photo), Escape / q close and leave, and nothing
// else is dispatched on the way out.
func TestCameraLayerDrivesOverlay(t *testing.T) {
	lay, ok := Layers["camera"]
	if !ok {
		t.Fatal("no camera layer")
	}
	want := map[string]string{
		"space":  "camera-snap",
		"Escape": "camera-close", "q": "camera-close",
		// step keys (adr0041): run their verb and stay in the layer
		"f": "camera-near", "s": "camera-brighter", "i": "camera-iso-up", "l": "camera-lens", "w": "camera-wb-up",
		// t toggles still stacking (tripod, user 2026-12-08)
		"t": "camera-stack",
	}
	step := map[string]bool{"f": true, "s": true, "i": true, "l": true, "w": true, "t": true}
	got := map[string]string{}
	for _, b := range lay.Binds {
		var cmd string
		exits := false
		for _, a := range b.Actions {
			switch a := a.(type) {
			case bind.Run:
				cmd = a.Cmd
			case bind.ExitLayer:
				exits = true
			}
		}
		if strings.Contains(cmd, "phone-cam") {
			t.Errorf("%s still runs phone-cam: %q", b.Chord, cmd)
		}
		if exits == step[b.Chord] {
			t.Errorf("%s exits=%v, want %v (terminal keys exit, step keys stay)", b.Chord, exits, !step[b.Chord])
		}
		got[b.Chord] = strings.TrimPrefix(cmd, qsOverlay+" ")
	}
	if !reflect.DeepEqual(got, want) {
		t.Errorf("camera layer verbs = %v, want %v", got, want)
	}
	// No OnExit: leaving the layer from a snap key would dispatch it in the
	// same instant, and a close racing the snap kills the photo (sp041 T7,
	// user decision 2026-11-22). The overlay's own 2-minute auto-close
	// covers an involuntary exit (hotkeyd killed at screen lock).
	if lay.OnExit != nil {
		t.Errorf("camera OnExit = %+v, want none", lay.OnExit)
	}
	if !reflect.DeepEqual(lay.ExitKeys, []string{"BackSpace"}) {
		t.Errorf("camera ExitKeys = %v, want [BackSpace]", lay.ExitKeys)
	}
}

// What the camera keys actually DISPATCH through the layer engine, OnExit
// included (dotfiles-h0hl.7 audit): a snap must run camera-snap alone, never
// camera-close beside it (the two raced and the close won).
func TestCameraKeysDispatch(t *testing.T) {
	now := time.Now()
	e := layer.NewEngine(effectiveBinds("/run/kwi3.sock"), Layers, layer.Config{Mod: kwinMod, Clock: func() time.Time { return now }})
	runs := func(acts []bind.Action) []string {
		var out []string
		for _, a := range acts {
			if r, ok := a.(bind.Run); ok {
				out = append(out, strings.TrimPrefix(r.Cmd, qsOverlay+" "))
			}
		}
		return out
	}
	press := func(key string, mods ...string) []string {
		m := map[string]bool{}
		for _, mod := range mods {
			m[mod] = true
		}
		out := runs(e.Handle(layer.Event{Kind: layer.Press, Key: key, Mods: m}))
		// release too, or the next press of the same key reads as autorepeat
		e.Handle(layer.Event{Kind: layer.Release, Key: key, Mods: m})
		return out
	}

	if got := press("f", kwinMod); !reflect.DeepEqual(got, []string{"camera-open"}) {
		t.Fatalf("$mod+f runs %v, want [camera-open]", got)
	}
	if got := e.State().Layer; got != "camera" {
		t.Fatalf("after $mod+f layer = %q, want camera", got)
	}
	if got := press("space"); !reflect.DeepEqual(got, []string{"camera-snap"}) {
		t.Fatalf("space runs %v, want exactly [camera-snap] (no racing camera-close)", got)
	}
	if got := e.State().Layer; got != layer.DefaultLayer {
		t.Fatalf("after space layer = %q, want default: the keys must be handed back after a photo", got)
	}
	// A space after the photo is an ordinary key again, not another snap.
	if got := press("space"); len(got) != 0 {
		t.Fatalf("space after the photo runs %v, want nothing", got)
	}
	press("f", kwinMod)
	got := press("q")
	if !reflect.DeepEqual(got, []string{"camera-close"}) {
		t.Fatalf("q runs %v, want exactly [camera-close]", got)
	}
	if got := e.State().Layer; got != layer.DefaultLayer {
		t.Fatalf("after q layer = %q, want default", got)
	}

	// adr0041: step keys run their verb and STAY in the camera layer.
	press("f", kwinMod)
	for _, c := range []struct {
		key  string
		mods []string
		verb string
	}{
		// key = up, Alt (or Shift) = down, Ctrl = reset (user 2026-11-26)
		{"f", nil, "camera-near"}, {"f", []string{"Mod1"}, "camera-far"},
		{"f", []string{"Shift"}, "camera-far"}, {"f", []string{"Ctrl"}, "camera-refocus"},
		{"s", nil, "camera-brighter"}, {"s", []string{"Mod1"}, "camera-darker"},
		{"s", []string{"Shift"}, "camera-darker"}, {"s", []string{"Ctrl"}, "camera-ae-auto"},
		{"i", nil, "camera-iso-up"}, {"i", []string{"Mod1"}, "camera-iso-down"},
		{"i", []string{"Shift"}, "camera-iso-down"}, {"i", []string{"Ctrl"}, "camera-iso-auto"},
	} {
		// the engine tracks holds from the modifier keysym events themselves
		for _, m := range c.mods {
			e.Handle(layer.Event{Kind: layer.Press, Key: map[string]string{"Mod1": "Alt_L", "Shift": "Shift_L", "Ctrl": "Control_L"}[m], Mods: map[string]bool{}})
		}
		got := press(c.key)
		for _, m := range c.mods {
			e.Handle(layer.Event{Kind: layer.Release, Key: map[string]string{"Mod1": "Alt_L", "Shift": "Shift_L", "Ctrl": "Control_L"}[m], Mods: map[string]bool{}})
		}
		if !reflect.DeepEqual(got, []string{c.verb}) {
			t.Fatalf("%v+%s runs %v, want exactly [%s]", c.mods, c.key, got, c.verb)
		}
		if got := e.State().Layer; got != "camera" {
			t.Fatalf("after %v+%s layer = %q, want camera (step keys stay)", c.mods, c.key, got)
		}
	}
	// held f autorepeats: a second Press with no Release between
	e.Handle(layer.Event{Kind: layer.Press, Key: "f", Mods: map[string]bool{}})
	now = now.Add(time.Duration(layer.RepeatEveryMS+50) * time.Millisecond)
	rep := runs(e.Handle(layer.Event{Kind: layer.Press, Key: "f", Mods: map[string]bool{}}))
	e.Handle(layer.Event{Kind: layer.Release, Key: "f", Mods: map[string]bool{}})
	if !reflect.DeepEqual(rep, []string{"camera-near"}) {
		t.Fatalf("held f autorepeat runs %v, want [camera-near]", rep)
	}
	// after the steps a snap is still exactly one snap and hands the keys back
	if got := press("space"); !reflect.DeepEqual(got, []string{"camera-snap"}) {
		t.Fatalf("space after steps runs %v, want exactly [camera-snap]", got)
	}
	if got := e.State().Layer; got != layer.DefaultLayer {
		t.Fatalf("after snap layer = %q, want default", got)
	}
	// only space snaps: n (focus until 2026-11-30) and Return run nothing
	// and stay in the layer; BackSpace after steps leaves silently
	press("f", kwinMod)
	press("f")
	for _, k := range []string{"n", "Return"} {
		if got := press(k); len(got) != 0 {
			t.Fatalf("%s in the camera layer runs %v, want nothing (only space snaps)", k, got)
		}
		if got := e.State().Layer; got != "camera" {
			t.Fatalf("after %s layer = %q, want camera", k, got)
		}
	}
	press("s")
	if got := press("BackSpace"); len(got) != 0 {
		t.Fatalf("BackSpace runs %v, want no verb", got)
	}
	if got := e.State().Layer; got != layer.DefaultLayer {
		t.Fatalf("after BackSpace layer = %q, want default", got)
	}
}

// TestPhoneSystemLayerHasNoSwitchUserOrHibernate: the phone's $mod+0 layer
// keeps the session keys it can serve and binds no u / h
// (hostDroppedLayerBinds).
func TestPhoneSystemLayerHasNoSwitchUserOrHibernate(t *testing.T) {
	got := map[string]bool{}
	for _, b := range Layers["system"].Binds {
		got[b.Chord] = true
	}
	for _, c := range []string{"u", "h"} {
		if got[c] {
			t.Errorf("system layer binds %q on the phone", c)
		}
	}
	for _, c := range []string{"l", "e", "s", "r", "p"} {
		if !got[c] {
			t.Errorf("system layer lost %q on the phone", c)
		}
	}
}

// TestCameraLayerLensBinds: `l` switches the lens (sp046 Task 5, adr0041):
// plain -> lens, held Alt / Shift -> lens-front, held Ctrl -> lens-default.
// A lens switch re-opens the camera pipeline, so it must never autorepeat.
func TestCameraLayerLensBinds(t *testing.T) {
	lay, ok := Layers["camera"]
	if !ok {
		t.Fatal("no camera layer")
	}
	find := func(binds []bind.Bind) (bind.Bind, int) {
		var hit bind.Bind
		n := 0
		for _, b := range binds {
			if b.Chord == "l" {
				hit, n = b, n+1
			}
		}
		return hit, n
	}
	cases := []struct {
		name  string
		binds []bind.Bind
		verb  string
	}{
		{"plain", lay.Binds, "camera-lens"},
		{"reverse", lay.Mods["reverse"].Binds, "camera-lens-front"},
		{"reverse-shift", lay.Mods["reverse-shift"].Binds, "camera-lens-front"},
		{"reset", lay.Mods["reset"].Binds, "camera-lens-default"},
	}
	for _, c := range cases {
		b, n := find(c.binds)
		if n != 1 {
			t.Errorf("%s: %d `l` binds, want exactly 1", c.name, n)
			continue
		}
		want := []bind.Action{bind.Run{Cmd: qsOverlay + " " + c.verb}}
		if !reflect.DeepEqual(b.Actions, want) {
			t.Errorf("%s: l actions = %+v, want %+v (step key: stays in the layer)", c.name, b.Actions, want)
		}
		if b.Repeat {
			t.Errorf("%s: l Repeat = true, want false", c.name)
		}
	}
	if m := lay.Mods["reverse"].Modifier; m != "Mod1" {
		t.Errorf("reverse modifier = %q, want Mod1", m)
	}
	if m := lay.Mods["reverse-shift"].Modifier; m != "Shift" {
		t.Errorf("reverse-shift modifier = %q, want Shift", m)
	}
	if m := lay.Mods["reset"].Modifier; m != "Ctrl" {
		t.Errorf("reset modifier = %q, want Ctrl", m)
	}
}
