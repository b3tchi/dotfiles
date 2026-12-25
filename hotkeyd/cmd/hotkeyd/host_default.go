//go:build !phone && !kwin

package main

import "hotkeyd/internal/bind"

// hostOverrides is empty on a machine with no host_<name>.go of its own: the
// shared table in config.go is used exactly as written.
func hostOverrides() map[string][]bind.Action { return nil }

// hostDroppedLayerBinds is empty too: every layer keeps all its chords.
var hostDroppedLayerBinds map[string]map[string]string

// kwinMod is $mod on a kwin session (an X display reads its own from i3's
// config instead).
const kwinMod = bind.DefaultMod

// kwinLeader opens the which-key menu when tapped (whichkey.go).
const kwinLeader = bind.ModToken
