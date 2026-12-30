package main

import (
	"encoding/binary"
	"strings"
	"testing"
	"time"

	"hotkeyd/internal/bind"
	"hotkeyd/internal/layer"
)

const testSock = "/run/kwi3.sock"

// Every $mod chord of the table is on a menu page, or named as left out:
// a new bind cannot go missing from the menu unnoticed.
func TestMenuCoversTheTable(t *testing.T) {
	shown := map[string]bool{}
	for _, r := range menuRows {
		for _, c := range r.chords {
			if shown[c] {
				t.Errorf("%s is on two menu rows", c)
			}
			shown[c] = true
		}
	}
	for _, b := range effectiveBinds(testSock) {
		if !strings.HasPrefix(b.Chord, "$mod+") || menuLeftOut[b.Chord] != "" {
			continue
		}
		if !shown[b.Chord] {
			t.Errorf("%s has no menu row (add it to menuRows, or to menuLeftOut with a reason)", b.Chord)
		}
	}
}

func TestMenuTableIsValid(t *testing.T) {
	binds := effectiveBinds(testSock)
	for _, mod := range bind.ModResolutions {
		if p := bind.Validate(binds, withMenu(binds, Layers), mod); len(p) != 0 {
			t.Errorf("mod=%s: %v", mod, p)
		}
	}
	if _, ok := Layers[menuLayer]; ok {
		t.Error("withMenu changed the shared Layers")
	}
}

func TestMenuPages(t *testing.T) {
	pages := menuPages(effectiveBinds(testSock))
	find := func(page, key string) string {
		for _, r := range pages[page] {
			if r.Key == key {
				return r.Text
			}
		}
		return ""
	}
	if got := find("", "d"); got != "launcher" {
		t.Errorf("d = %q, want launcher", got)
	}
	if find("shift", "q") == "" || find("ctrl", "1-8") == "" {
		t.Errorf("shift/ctrl pages incomplete: %+v", pages)
	}
	for _, r := range menuPages(nil)[""] {
		t.Errorf("row %q shown with none of its chords bound", r.Key)
	}
}

func atLayer(r *kwinRig, want string) func() bool {
	return func() bool {
		l := r.states.layers()
		return len(l) > 0 && l[len(l)-1] == want
	}
}

func TestKwinLeaderTap(t *testing.T) {
	tap := func(r *kwinRig, line string) {
		r.plugin.waitGrab(func(g grabSet) bool { return len(g) > 0 }, "plugin connected")
		r.modsEv(modSuper)
		r.plugin.send(line)
	}

	t.Run("one key", func(t *testing.T) {
		r := newKwinRig(t)
		tap(r, `{"mods":0,"tap":64,"ms":90}`)
		waitFor(t, "menu", atLayer(r, menuLayer))
		r.plugin.waitGrab(func(g grabSet) bool { return hasKey(g, ksH, 0) }, "bare h grabbed")
		r.press(ksH, 0)
		waitFor(t, "closed", atLayer(r, "default"))
		if got := r.k.sent(); len(got) != 1 || got[0] != "focus left" {
			t.Fatalf("dispatched %v, want focus left", got)
		}
		r.plugin.waitGrab(func(g grabSet) bool { return !hasKey(g, ksH, 0) }, "bare h handed back")
	})
	t.Run("to layer", func(t *testing.T) {
		r := newKwinRig(t)
		tap(r, `{"mods":0,"tap":64,"ms":90}`)
		waitFor(t, "menu", atLayer(r, menuLayer))
		r.press(ksR, 0)
		waitFor(t, "resize", atLayer(r, "resize"))
	})
	t.Run("shift page", func(t *testing.T) {
		r := newKwinRig(t)
		tap(r, `{"mods":0,"tap":64,"ms":90}`)
		waitFor(t, "menu", atLayer(r, menuLayer))
		r.modsEv(1)
		r.press('H', 1)
		waitFor(t, "move left", func() bool { s := r.k.sent(); return len(s) == 1 && s[0] == "move left" })
	})
	t.Run("toggle", func(t *testing.T) {
		r := newKwinRig(t)
		tap(r, `{"mods":0,"tap":64,"ms":90}`)
		waitFor(t, "menu", atLayer(r, menuLayer))
		tap(r, `{"mods":0,"tap":64,"ms":90}`)
		waitFor(t, "closed", atLayer(r, "default"))
	})
	for name, line := range map[string]string{
		"chord":     `{"mods":0}`,
		"long hold": `{"mods":0,"tap":64,"ms":900}`,
		"other mod": `{"mods":0,"tap":8,"ms":90}`,
	} {
		t.Run("not "+name, func(t *testing.T) {
			r := newKwinRig(t)
			tap(r, line)
			time.Sleep(100 * time.Millisecond)
			for _, l := range r.states.layers() {
				if l == menuLayer {
					t.Fatal("menu opened")
				}
			}
		})
	}
}

// An X11 kwi3 session sees no leader tap: $mod+slash opens the menu there.
func TestX11MenuOpensByChord(t *testing.T) {
	for _, mod := range bind.ModResolutions {
		binds, layers := x11Menu(testSock)
		if p := bind.Validate(binds, layers, mod); len(p) != 0 {
			t.Fatalf("mod=%s: %v", mod, p)
		}
		e := layer.NewEngine(binds, layers, layer.Config{Mod: mod})
		press := func(key string, mods ...string) []bind.Action {
			held := map[string]bool{}
			for _, m := range mods {
				held[m] = true
			}
			return e.Handle(layer.Event{Kind: layer.Press, Key: key, Mods: held})
		}
		press("slash", mod)
		if got := e.State().Layer; got != menuLayer {
			t.Fatalf("mod=%s: layer after $mod+slash = %q, want %q", mod, got, menuLayer)
		}
		if got := press("h"); len(got) != 1 || got[0] != bind.Action(bind.Command("focus left")) {
			t.Errorf("mod=%s: h in the menu ran %v, want focus left", mod, got)
		}
		if got := e.State().Layer; got != layer.DefaultLayer {
			t.Errorf("mod=%s: layer after h = %q, want default", mod, got)
		}
	}
}

// Plain i3 has no rule to place the panel: its table stays as it is.
func TestX11MenuNotOnI3(t *testing.T) {
	binds, layers := x11Menu("")
	if len(binds) != len(Binds) || len(layers) != len(Layers) {
		t.Errorf("i3 session: %d binds, %d layers, want %d, %d", len(binds), len(layers), len(Binds), len(Layers))
	}
}

func TestX11Leader(t *testing.T) {
	for _, c := range []struct{ sock, mod, want string }{
		{testSock, "Mod1", "Mod4"},
		{testSock, "Mod4", ""}, // Super is $mod: grabbing it would eat every chord
		{"", "Mod1", ""},       // plain i3 has no menu
	} {
		if got := x11Leader(c.sock, c.mod); got != c.want {
			t.Errorf("x11Leader(%q, %s) = %q, want %q", c.sock, c.mod, got, c.want)
		}
	}
}

// A tap of the grabbed Super key opens the menu on X11, and closes it.
func TestX11LeaderTap(t *testing.T) {
	const superL, keyA = 115, 38
	type key struct {
		press bool
		code  uint32
		at    uint32 // server time, ms
	}
	tap := []key{{true, superL, 1000}, {false, superL, 1090}}
	for name, c := range map[string]struct {
		keys []key
		want string
	}{
		"tap":       {tap, menuLayer},
		"toggle":    {append(tap[:2:2], key{true, superL, 2000}, key{false, superL, 2090}), layer.DefaultLayer},
		"long hold": {[]key{{true, superL, 1000}, {false, superL, 1900}}, layer.DefaultLayer},
		"chord": {[]key{{true, superL, 1000}, {true, keyA, 1040}, {false, keyA, 1060}, {false, superL, 1090}},
			layer.DefaultLayer},
		"release only": {[]key{{false, superL, 1090}}, layer.DefaultLayer},
		"clock wrap":   {[]key{{true, superL, 0xffffffe0}, {false, superL, 20}}, menuLayer},
	} {
		t.Run(name, func(t *testing.T) {
			h := newHarness(t)
			binds, layers := x11Menu(testSock)
			h.grabs.active = map[string]GrabbedChord{"Super_L": {Code: superL}}
			h.grabs.wanted = []string{"Super_L"}
			d := NewDaemon(DaemonConfig{
				Events: h.events, I3: h.i3c, Grabs: h.grabs, Devices: h.devices, Lock: h.lock,
				Engine: layer.NewEngine(binds, layers, layer.Config{Mod: "Mod1"}),
				Binds:  binds, Layers: layers, Mod: "Mod1", Leader: x11Leader(testSock, "Mod1"),
				Display: ":99", Log: h.logger.log,
			})
			d.resyncGrabs()
			last := h.grabs.syncBindsCalls[len(h.grabs.syncBindsCalls)-1]
			if !containsStr(last, "Super_L") || !containsStr(last, "Super_R") {
				t.Fatal("the leader keys are not grabbed")
			}
			for _, k := range c.keys {
				ev, mods := uint16(xiEvtKeyPress), uint32(0)
				if !k.press {
					ev, mods = xiEvtKeyRelease, maskMod4
				}
				raw := buildXIKeyEventRaw(ev, 7, k.code, mods, false)
				binary.LittleEndian.PutUint32(raw[12:16], k.at)
				d.handleKeyEvent(raw)
			}
			if got := d.engine.State().Layer; got != c.want {
				t.Errorf("layer = %q, want %q", got, c.want)
			}
		})
	}
}
