package main

// The which-key menu: tapping the leader modifier opens a one-shot layer in
// which every $mod chord works as a bare key ($mod+Shift+x as Shift+x), and
// quickshell lists the keys (`hotkeyd which-key`, Bar.qml's qs-whichkey).
//
// The tap needs KWin input: it comes from the kwi3keys plugin, which alone
// sees the keys nobody grabbed. An X11 kwi3 session watches
// the raw key events for the tap (x11LeaderKeys), and has $mod+slash as well
// (x11Menu).

import (
	"encoding/binary"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"strings"

	"hotkeyd/internal/bind"
)

const menuLayer = "which-key"

// leaderTapMS is the longest press that still counts as a tap. A longer one
// is somebody who held the modifier and thought better of it.
const leaderTapMS = 300

// menuLeftOut are the $mod chords the menu does not offer, and why.
var menuLeftOut = map[string]string{
	"$mod+Tab": "the switcher lives while $mod is held, and in the menu it is not",
}

// menuRow is one line of the menu: chords that belong together share it.
type menuRow struct {
	key, text string
	chords    []string
}

// directionRow is hjkl on one line; the arrows do the same and are not named.
func directionRow(prefix, text string) menuRow {
	r := menuRow{key: "hjkl", text: text}
	for _, d := range dirs {
		r.chords = append(r.chords, prefix+d.key)
	}
	for _, a := range arrows {
		r.chords = append(r.chords, prefix+a.arrow)
	}
	return r
}

func workspaceRow(prefix, text string) menuRow {
	r := menuRow{key: "1-8", text: text}
	for n := 1; n <= 8; n++ {
		r.chords = append(r.chords, fmt.Sprintf("%s%d", prefix, n))
	}
	return r
}

func row(chord, key, text string) menuRow {
	return menuRow{key: key, text: text, chords: []string{chord}}
}

// menuRows is the menu in display order. TestMenuCoversTheTable holds it to
// the bind table; a row none of whose chords this machine binds is not shown.
var menuRows = []menuRow{
	row("$mod+Return", "⏎", "terminal"),
	row("$mod+d", "d", "launcher"),
	row("$mod+p", "p", "projects"),
	row("$mod+x", "x", "command"),
	row("$mod+i", "i", "journal"),
	row("$mod+n", "n", "notifications"),
	row("$mod+v", "v", "clipboard"),
	row("$mod+f", "f", "camera"),
	row("$mod+o", "o", "+navigate"),
	row("$mod+r", "r", "+resize"),
	row("$mod+c", "c", "+controls"),
	row("$mod+0", "0", "+system"),
	directionRow("$mod+", "focus"),
	workspaceRow("$mod+", "workspace"),
	row("$mod+a", "a", "focus parent"),
	row("$mod+z", "z", "fullscreen"),
	row("$mod+t", "t", "tabbed"),
	row("$mod+e", "e", "toggle split"),
	row("$mod+q", "q", "split toggle"),
	row("$mod+s", "s", "split side"),
	row("$mod+b", "b", "split below"),
	row("$mod+u", "u", "no border"),
	row("$mod+y", "y", "border"),
	row("$mod+minus", "-", "scratchpad"),
	row("$mod+9", "9", "lock"),
	row("$mod+Print", "prt", "shot window"),

	directionRow("$mod+Shift+", "move window"),
	workspaceRow("$mod+Shift+", "move and follow"),
	row("$mod+Shift+q", "q", "close window"),
	row("$mod+Shift+p", "p", "sticky"),
	row("$mod+Shift+minus", "-", "to scratchpad"),
	row("$mod+Shift+s", "s", "screenshot"),
	row("$mod+Shift+Print", "prt", "shot region"),
	row("$mod+Shift+c", "c", "reload"),
	row("$mod+Shift+e", "e", "exit session"),

	workspaceRow("$mod+Ctrl+", "move window to"),
	{key: "←→", text: "workspace prev/next", chords: []string{"$mod+Ctrl+Left", "$mod+Ctrl+Right"}},
	row("$mod+Ctrl+m", "m", "mixer"),
}

// menuPage splits a $mod chord into its menu page ("", "shift", "ctrl": the
// label of the layer's Mod sublayer) and the bare key it is there.
func menuPage(chord string) (page, key string, ok bool) {
	rest, ok := strings.CutPrefix(chord, "$mod+")
	if !ok || menuLeftOut[chord] != "" {
		return "", "", false
	}
	if k, is := strings.CutPrefix(rest, "Shift+"); is {
		return "shift", k, true
	}
	if k, is := strings.CutPrefix(rest, "Ctrl+"); is {
		return "ctrl", k, true
	}
	return "", rest, true
}

// withMenu is layers plus the menu layer built from binds. A copy: the
// shared table stays as it is for an input that has no leader.
func withMenu(binds []bind.Bind, layers map[string]bind.Layer) map[string]bind.Layer {
	pages := map[string][]bind.Bind{}
	for _, b := range binds {
		if page, key, ok := menuPage(b.Chord); ok {
			b.Chord = key
			pages[page] = append(pages[page], b)
		}
	}
	out := make(map[string]bind.Layer, len(layers)+1)
	for name, l := range layers {
		out[name] = l
	}
	out[menuLayer] = bind.Layer{
		Binds: pages[""],
		Mods: map[string]bind.Mod{
			"shift": {Modifier: "Shift", Binds: pages["shift"]},
			"ctrl":  {Modifier: "Ctrl", Binds: pages["ctrl"]},
		},
		ExitKeys: []string{"Escape", "BackSpace"},
		OneShot:  true,
	}
	return out
}

// shownRow is a menu row as the panel gets it.
type shownRow struct {
	Key  string `json:"key"`
	Text string `json:"text"`
}

// menuPages is the menu for a table: page -> rows.
func menuPages(binds []bind.Bind) map[string][]shownRow {
	bound := map[string]bool{}
	for _, b := range binds {
		bound[b.Chord] = true
	}
	out := map[string][]shownRow{"": {}, "shift": {}, "ctrl": {}}
	for _, r := range menuRows {
		for _, c := range r.chords {
			if page, _, ok := menuPage(c); ok && bound[c] {
				out[page] = append(out[page], shownRow{r.key, r.text})
				break
			}
		}
	}
	return out
}

func runWhichKeyCmd(w io.Writer) int {
	pages := menuPages(effectiveBinds(os.Getenv("KWI3SOCK")))
	if err := json.NewEncoder(w).Encode(pages); err != nil {
		return 1
	}
	return 0
}

// handleLeaderTap opens the menu on a tap of the leader, or closes it.
func (d *Daemon) handleLeaderTap(tap uint32, ms int64) {
	if tap == 0 || ms > leaderTapMS || d.leader == "" {
		return
	}
	leader, ok := bind.CanonModifier(d.leader, d.mod)
	if !ok || !kwinModsSet(tap)[string(leader)] {
		return
	}
	d.toggleMenu()
}

func (d *Daemon) toggleMenu() {
	before := d.engine.State().Layer
	d.dispatchAll(d.engine.ToggleLayer(menuLayer))
	if d.engine.State().Layer != before {
		d.resyncGrabs()
	}
}

// x11MenuChord opens the menu on X11, beside the leader tap.
const x11MenuChord = "$mod+slash"

// x11Menu is the bind table and layers of an X11 session: on kwi3 the menu
// layer and its chord are added. Plain i3 keeps the shared table, because
// only kwi3's config.js places the panel. The menu is built before the chord
// is added, so it does not list itself.
func x11Menu(kwi3Sock string) ([]bind.Bind, map[string]bind.Layer) {
	binds := effectiveBinds(kwi3Sock)
	if kwi3Sock == "" {
		return binds, Layers
	}
	layers := withMenu(binds, Layers)
	open := bind.Bind{Chord: x11MenuChord, Actions: []bind.Action{bind.EnterLayer{Layer: menuLayer}}}
	return append(binds[:len(binds):len(binds)], open), layers
}

// x11LeaderKeys are the keys whose lone tap opens the menu in an X11 session:
// Super's, and $mod's own, for a client that keeps Super to itself (Android
// does). Only on kwi3, and not where Super is $mod: $mod+slash opens it there.
func x11LeaderKeys(kwi3Sock, mod string) []string {
	if kwi3Sock == "" || mod == "Mod4" {
		return nil
	}
	return append(append([]string(nil), modKeysymNames["Mod4"]...), modKeysymNames[mod]...)
}

// handleRawEvent watches the raw key and button events for a leader tap. They
// come for every key, grabbed or not, so no leader key needs a grab, which
// would take its chords from hotkeyd's own grabs and from the applications.
func (d *Daemon) handleRawEvent(raw []byte) {
	if len(raw) < 20 {
		return
	}
	kind := xiEvType(raw)
	at, code := binary.LittleEndian.Uint32(raw[12:16]), binary.LittleEndian.Uint32(raw[16:20])
	d.watchTap(kind == xiEvtRawKeyRelease, code, at, kind == xiEvtRawButtonPress)
}

// watchTap takes the raw events and also the plain key events: while one of
// hotkeyd's own grabs is active, X sends it only the plain ones. An event
// that comes both ways changes nothing the second time.
func (d *Daemon) watchTap(release bool, code, at uint32, button bool) {
	if !release {
		d.tap.press(code, at, !button && d.isLeaderKey(code))
	} else if d.tap.release(code, at) {
		d.toggleMenu()
	}
}

func (d *Daemon) isLeaderKey(code uint32) bool {
	for _, k := range d.leaderKeys {
		if c, ok := d.keycodeOf(k); ok && c == code {
			return true
		}
	}
	return false
}

// tapWatch tells a leader tap from a chord or a hold.
type tapWatch struct {
	held  uint32 // the leader keycode that is down, 0 = none
	at    uint32 // server time of its press, ms
	alone bool   // nothing else was pressed since
}

func (w *tapWatch) press(code, at uint32, leader bool) {
	switch {
	case leader && w.held == code: // repeat: keep the time of the first press
	case leader && w.held == 0:
		*w = tapWatch{held: code, at: at, alone: true}
	default:
		w.alone = false
	}
}

// release reports whether it completed a tap.
func (w *tapWatch) release(code, at uint32) bool {
	if w.held == 0 || code != w.held {
		return false
	}
	// uint32 server time: the difference is right across its wrap too.
	tapped := w.alone && at-w.at <= leaderTapMS
	*w = tapWatch{}
	return tapped
}
