//go:build kwin && !phone

package main

import "hotkeyd/internal/bind"

// The desktop's KWin session (`go build -tags kwin`, by
// kwi3-kwin/deploy-kwin-host.sh): the shared table, with foot as the
// terminal. st is X11: it runs through Xwayland, and its 8x21 cell does not
// fit kwi3's 8x20 grid there. foot/foot.ini pins foot to 8x20.
func hostOverrides() map[string][]bind.Action {
	return map[string][]bind.Action{
		"$mod+Return": runAction("~/.local/bin/wm-launch-terminal foot"),
	}
}

// hostDroppedLayerBinds is empty: every layer keeps all its chords.
var hostDroppedLayerBinds map[string]map[string]string

// kwinMod is $mod on a kwin session.
const kwinMod = bind.DefaultMod
