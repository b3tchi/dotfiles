package main

import (
	"strings"
	"testing"
	"time"

	"hotkeyd/internal/bind"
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
