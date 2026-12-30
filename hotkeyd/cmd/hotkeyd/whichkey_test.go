package main

import (
	"encoding/binary"
	"strings"
	"testing"
	"time"

	"hotkeyd/internal/bind"
	"hotkeyd/internal/layer"
	"hotkeyd/internal/x11"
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

func TestX11LeaderKeys(t *testing.T) {
	for _, c := range []struct {
		sock, mod string
		in, out   string // a key that is a leader, and one that is not
	}{
		{testSock, "Mod1", "Alt_L", "Control_L"},
		{testSock, "Mod1", "Super_L", "Shift_L"},
		{testSock, "Mod4", "", "Super_L"}, // that session has $mod+slash
		{"", "Mod1", "", "Alt_L"},         // plain i3 has no menu
	} {
		got := x11LeaderKeys(c.sock, c.mod)
		if (c.in != "" && !containsStr(got, c.in)) || containsStr(got, c.out) {
			t.Errorf("x11LeaderKeys(%q, %s) = %v, want %q in and %q out", c.sock, c.mod, got, c.in, c.out)
		}
	}
}

func xiRawEvent(evType uint16, detail, at uint32) x11.Event {
	raw := make([]byte, 32) // a raw event is shorter than a device event
	if evType == xiEvtKeyPress || evType == xiEvtKeyRelease {
		raw = buildXIKeyEventRaw(evType, 7, detail, 0, false)
	}
	binary.LittleEndian.PutUint16(raw[8:10], evType)
	binary.LittleEndian.PutUint32(raw[12:16], at)
	binary.LittleEndian.PutUint32(raw[16:20], detail)
	return x11.Event{Code: xiGenericEvent, Raw: raw}
}

// A lone tap of Alt or Super opens the menu on X11, and closes it.
func TestX11LeaderTap(t *testing.T) {
	const down, up, click = xiEvtRawKeyPress, xiEvtRawKeyRelease, xiEvtRawButtonPress
	const alt, super, keyA = 64, 115, 38
	type ev struct {
		kind uint16
		code uint32
		at   uint32 // server time, ms
	}
	for name, c := range map[string]struct {
		evs  []ev
		want string
	}{
		"alt tap":   {[]ev{{down, alt, 1000}, {up, alt, 1090}}, menuLayer},
		"super tap": {[]ev{{down, super, 1000}, {up, super, 1090}}, menuLayer},
		// a grabbed key's raw release comes twice
		"double release": {[]ev{{down, alt, 1000}, {up, alt, 1090}, {up, alt, 1090}}, menuLayer},
		"toggle": {[]ev{{down, alt, 1000}, {up, alt, 1090}, {down, alt, 2000}, {up, alt, 2090}},
			layer.DefaultLayer},
		"clock wrap": {[]ev{{down, alt, 0xffffffe0}, {up, alt, 20}}, menuLayer},
		"long hold":  {[]ev{{down, alt, 1000}, {up, alt, 1900}}, layer.DefaultLayer},
		"held with repeats": {[]ev{{down, alt, 1000}, {down, alt, 1500}, {down, alt, 1800}, {up, alt, 1850}},
			layer.DefaultLayer},
		"chord": {[]ev{{down, alt, 1000}, {down, keyA, 1040}, {up, keyA, 1060}, {up, alt, 1090}},
			layer.DefaultLayer},
		"click": {[]ev{{down, alt, 1000}, {click, 1, 1040}, {up, alt, 1090}}, layer.DefaultLayer},
		"two leaders": {[]ev{{down, alt, 1000}, {down, super, 1040}, {up, super, 1060}, {up, alt, 1090}},
			layer.DefaultLayer},
		"other key":    {[]ev{{down, keyA, 1000}, {up, keyA, 1090}}, layer.DefaultLayer},
		"release only": {[]ev{{up, alt, 1090}}, layer.DefaultLayer},
		"tap after chord": {[]ev{{down, alt, 1000}, {down, keyA, 1040}, {up, alt, 1090}, {down, alt, 2000}, {up, alt, 2090}},
			menuLayer},
		// while a chord's own grab is active its client gets no raw events:
		// letting Alt go before the key arrives as a plain key event
		"tap after chord, alt up first": {[]ev{{down, alt, 1000}, {down, keyA, 1040}, {xiEvtKeyRelease, alt, 1060},
			{down, alt, 2000}, {up, alt, 2090}}, menuLayer},
		"key under a grab": {[]ev{{down, alt, 1000}, {xiEvtKeyPress, keyA, 1040}, {up, alt, 1090}}, layer.DefaultLayer},
	} {
		t.Run(name, func(t *testing.T) {
			h := newHarness(t)
			binds, layers := x11Menu(testSock)
			codes := map[string]uint32{"Alt_L": alt, "Super_L": super}
			d := NewDaemon(DaemonConfig{
				Events: h.events, I3: h.i3c, Grabs: h.grabs, Devices: h.devices, Lock: h.lock,
				Engine: layer.NewEngine(binds, layers, layer.Config{Mod: "Mod1"}),
				Binds:  binds, Layers: layers, Mod: "Mod1", LeaderKeys: x11LeaderKeys(testSock, "Mod1"),
				KeycodeOf: func(k string) (uint32, bool) { c, ok := codes[k]; return c, ok },
				Display:   ":99", Log: h.logger.log,
			})
			d.resyncGrabs()
			for _, call := range h.grabs.syncBindsCalls {
				if containsStr(call, "Alt_L") || containsStr(call, "Super_L") {
					t.Fatal("a leader key is grabbed: its chords would stop working")
				}
			}
			for _, e := range c.evs {
				d.handleXEvent(xiRawEvent(e.kind, e.code, e.at))
			}
			if got := d.engine.State().Layer; got != c.want {
				t.Errorf("layer = %q, want %q", got, c.want)
			}
		})
	}
}
