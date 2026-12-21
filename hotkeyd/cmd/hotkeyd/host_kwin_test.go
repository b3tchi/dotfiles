//go:build kwin && !phone

package main

import (
	"reflect"
	"testing"

	"hotkeyd/internal/bind"
)

// The KWin desktop session opens foot, the same terminal as the command
// dialog's Ctrl+T (quickshell/qs-cmdline.sh); every other chord is the
// shared table's.
func TestKwinTable(t *testing.T) {
	want := buildSharedBinds()
	n := 0
	for i := range want {
		if want[i].Chord == "$mod+Return" {
			want[i].Actions = runAction("~/.local/bin/wm-launch-terminal foot")
			n++
		}
	}
	if n != 1 {
		t.Fatalf("%d $mod+Return binds in the shared table, want 1", n)
	}
	if got := buildBinds(); !reflect.DeepEqual(got, want) {
		t.Errorf("the kwin table differs from shared + foot on $mod+Return:\n got %+v\nwant %+v", got, want)
	}
	// kwi3-restart execs kwi3 in place; KWin has none, its script is reloaded.
	reload := ""
	for _, b := range effectiveBinds("/run/kwi3.sock") {
		if b.Chord == "$mod+Shift+c" {
			reload = b.Actions[0].(bind.Run).Cmd
		}
	}
	if want := "$HOME/.local/lib/kwi3-kwin/bin/i3reload"; reload != want {
		t.Errorf("$mod+Shift+c runs %q, want %q", reload, want)
	}
	for _, mod := range bind.ModResolutions {
		if problems := bind.Validate(effectiveBinds("/run/kwi3.sock"), Layers, mod); len(problems) != 0 {
			t.Errorf("Validate(mod=%s): %v", mod, problems)
		}
	}
}
