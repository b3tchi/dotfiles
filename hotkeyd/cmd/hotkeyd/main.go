// main.go is the CLI entry point (sp021 Task 12, bd dotfiles-ylmp.11): it
// does the real I/O — opening the X connection, probing XI2, acquiring the
// single-instance lock, resolving $mod, validating the table, and wiring
// every dependency daemon.go's Daemon needs — then hands off to
// (*Daemon).Run. Task 13 (bd dotfiles-ylmp.12) adds --check/--health/
// state-tail as sibling files; this file's flag surface is deliberately
// thin (just --display) so those land without reshaping it.
//
// Ported from hotkeyd.py's main_argv/run_daemon (hotkeyd.py:1548-1670,
// 1893-1934), keeping its distinct startup exit codes: 3 = another daemon
// already holds this display, 5 = XI2 unavailable. Runtime (not startup)
// failures use 1, matching hotkeyd.py's ConnectionClosedError/TableInvalid
// handling — see daemon.go's exitXConnLost.
package main

import (
	"flag"
	"fmt"
	"os"
	"os/exec"
	"os/signal"
	"strings"
	"syscall"

	"hotkeyd/internal/bind"
	"hotkeyd/internal/i3"
	"hotkeyd/internal/kwi3rpc"
	"hotkeyd/internal/kwin"
	"hotkeyd/internal/layer"
	"hotkeyd/internal/proc"
	"hotkeyd/internal/x11"
)

// Startup exit codes distinct from exitXConnLost (daemon.go) — named,
// never a silent fallback (adr0021's anti-pattern list: "core XGrabKey
// fallback when XI2 is missing (exit 5, named — never silent
// degradation)").
const (
	exitAlreadyRunning = 3
	exitXI2Unavailable = 5
)

// main is the process entry point. It hands off to Dispatch (check.go,
// sp021 Task 13 / bd dotfiles-ylmp.12) rather than calling run() directly:
// Dispatch recognizes --check/--health/the "check"/"state-tail"
// subcommands and falls through to run() unchanged for the plain
// daemon-start path -- see Dispatch's own doc for why this keeps run()'s
// flag surface exactly as thin as this file's package doc promises.
func main() {
	os.Exit(Dispatch(os.Args[1:]))
}

// run is main's testable body — daemon_test.go exercises the pure helpers
// below it (validateTable, requireXI2, i3SocketResolver, buildPublisher,
// newPointerModifierQuery) directly rather than run() itself, since run()
// is inherently real-I/O startup glue (X connect, lock, lookup a live
// display) that cannot be driven without Xvfb. The interfaces those
// helpers are written against are exactly what makes them testable
// without it.
func run(argv []string) int {
	fs := flag.NewFlagSet("hotkeyd", flag.ContinueOnError)
	displayFlag := fs.String("display", "", "X display (default: $DISPLAY)")
	inputFlag := fs.String("input", "x11", "key source: x11 (XI2 grabs) or kwin (kwi3keys plugin)")
	if err := fs.Parse(argv); err != nil {
		return 2
	}
	switch *inputFlag {
	case "x11":
	case "kwin":
		return runKwin(kwin.SocketPath())
	default:
		daemonLog(fmt.Sprintf("unknown --input %q (x11 or kwin)", *inputFlag))
		return 2
	}

	display := *displayFlag
	if display == "" {
		display = os.Getenv("DISPLAY")
	}
	if display == "" {
		display = ":0"
	}

	conn, info, err := x11.Open(display)
	if err != nil {
		daemonLog(fmt.Sprintf("cannot open display %s: %s", display, err))
		return 1
	}

	// XI2 probed BEFORE the lock and any grab, so a display that cannot do
	// XI2 costs a named exit and leaves nothing behind to reap (us019-
	// adjacent fail-fast discipline, ported from hotkeyd.py's require_xi2
	// call order in run_daemon).
	ext, err := requireXI2(conn)
	if err != nil {
		daemonLog(fmt.Sprintf("XI2 unavailable -- %s", err))
		conn.Close()
		return exitXI2Unavailable
	}

	lock, err := proc.AcquireLock(proc.LockPath(display))
	if err != nil {
		daemonLog(err.Error())
		conn.Close()
		return exitAlreadyRunning
	}

	if len(info.Screens) == 0 {
		daemonLog(fmt.Sprintf("display %s: setup response has no screens", display))
		lock.Release()
		conn.Close()
		return 1
	}
	root := info.Screens[0].Root

	mod := ResolveMod(conn.GetPropertyAll, root)

	// kwi3Sock read ONCE, here, before the table is even validated: which
	// binds this process grabs (activeBinds, below) and which transport
	// dispatch() sends them over (daeCfg.Kwi3, further down) are two
	// questions with the same answer -- "$KWI3SOCK answering at all is what
	// selects the kwi3 session" (sp004 Task 16, kwi3-234.16) -- so both are
	// decided from the same read rather than two os.Getenv calls that could
	// in principle disagree if the environment changed between them.
	kwi3Sock := os.Getenv("KWI3SOCK")
	activeBinds, layers := x11Menu(kwi3Sock)

	// Table validated BEFORE any grab (us019 AC: refused by name, daemon
	// does not start on an invalid table).
	if err := validateTable(activeBinds, layers, mod); err != nil {
		daemonLog(err.Error())
		lock.Release()
		conn.Close()
		return 1
	}

	if err := conn.XISelectEvents(ext.MajorOpcode, root, []x11.EventMaskEntry{
		{DeviceID: x11.DeviceAll, Mask: []uint32{x11.XIEventMaskHierarchy | x11.XIEventMaskDeviceChanged}},
	}); err != nil {
		// Best-effort: without this, a device hot-plug/unplug just means a
		// stale name cache until the next restart -- not fatal to serving
		// the keyboard (adr0014).
		daemonLog(fmt.Sprintf("XISelectEvents (device watch): %s", err))
	}

	leaderKeys := x11LeaderKeys(kwi3Sock, mod)
	if len(leaderKeys) > 0 {
		if err := conn.XISelectEvents(ext.MajorOpcode, root, []x11.EventMaskEntry{
			{DeviceID: x11.DeviceAllMaster, Mask: []uint32{
				x11.XIEventMaskRawKeyPress | x11.XIEventMaskRawKeyRelease | x11.XIEventMaskRawButtonPress}},
		}); err != nil {
			// Best-effort too: only the leader tap is lost, $mod+slash stays.
			daemonLog(fmt.Sprintf("XISelectEvents (leader tap): %s", err))
		}
	}

	grabs := NewGrabManager(conn, ext.MajorOpcode, root, x11.DeviceAllMaster,
		info.MinKeycode, info.MaxKeycode, mod, nil)
	devices := NewDeviceRegistry(func(deviceid uint16) ([]x11.XIDeviceInfo, error) {
		return conn.XIQueryDevice(ext.MajorOpcode, deviceid)
	})

	pub, pubCloser := buildPublisher(display, daemonLog)
	// kwi3-55l.25: on a kwi3 session the engine's state feed is teed into a
	// mode reporter that sends kwi3 `mode.set {name}` on every layer change
	// (kwi3mode.go) - kwi3 paints its focus ring in that mode's colour. No
	// $KWI3SOCK: pub is passed through untouched and nothing is sent.
	enginePub, modeRep := enginePublisher(pub, kwi3Sock, daemonLog)
	if modeRep != nil {
		defer modeRep.Close()
	}
	engine := layer.NewEngine(activeBinds, layers, layer.Config{Publisher: enginePub, Mod: mod})

	// Control socket: bound AFTER the lock (its stale-socket unlink is only
	// safe under that guarantee — see NewControlListener) and best-effort
	// like the state feed.
	ctl := buildControl(display, daemonLog)

	// dae is assigned below, before wireI3Mode (called from NewDaemon)
	// ever drives a real Subscribe/PollEvents -- the onEvent closure reads
	// dae at CALL time, not at closure-creation time.
	var dae *Daemon

	daeCfg := DaemonConfig{
		Events:      conn.Events,
		Grabs:       grabs,
		Devices:     devices,
		Engine:      engine,
		Lock:        lock,
		Publisher:   pubCloser,
		XConn:       conn,
		NewModQuery: newPointerModifierQuery(conn, root),
		Binds:       activeBinds,
		Layers:      layers,
		Mod:         mod,
		LeaderKeys:  leaderKeys,
		KeycodeOf:   grabs.Keycode,
		Display:     display,
		Log:         daemonLog,
	}
	// sp004 Task 16 (kwi3-234.16) / kwi3-55l.22: $KWI3SOCK answering at all
	// is what selects the kwi3 session -- daemon.go's dispatch() then sends
	// every bind.Command through kwi3rpc and NEVER through an i3.Client,
	// even if kwi3rpc itself turns out to be unreachable (never send kwi3
	// chords to another i3). A kwi3 session has no i3 to talk to AT ALL, so
	// kwi3-55l.22 stops constructing an i3.Client here in that case: no
	// i3.NewClient, so nothing ever execs `i3 --get-socketpath`, and
	// nothing arms the reconnect-backoff retry loop that was writing
	// "i3 ipc: resolving socket path: ... exit status 1" to the log every
	// 5s (8841 lines measured on :40 -- see daemon.go's wireI3Mode/pumpI3
	// nil-guards for the Daemon-side half of this fix, which also holds
	// even if a future caller wires an i3.Client and Kwi3 together, as the
	// kwi3dispatch_test.go fakes deliberately do). No $KWI3SOCK (an i3/sway
	// session, or a kwi3 session that has not exported it — a config error
	// on that side, not this one to guess around) constructs the real
	// i3.Client exactly as before Task 16, and leaves daeCfg.Kwi3 nil, so
	// dispatch() falls through to it as it always did. kwi3rpc.New does not
	// dial here; the first chord does.
	if kwi3Sock != "" {
		// kwi3-55l.28: every (re)connect of the chord client - the first
		// sign that a restarted kwi3 is back, in its "default" mode -
		// makes the mode reporter resend hotkeyd's current mode.
		// modeRep is non-nil here: enginePublisher builds one whenever
		// kwi3Sock is set.
		daeCfg.Kwi3 = kwi3rpc.New(kwi3Sock, kwi3rpc.WithLog(daemonLog),
			kwi3rpc.WithOnConnect(modeRep.Resync))
	} else {
		daeCfg.I3 = i3.NewClient(i3SocketResolver(display), func(kind uint32, data map[string]any) {
			dae.onI3Event(kind, data)
		})
	}
	// Assigned inside the guard, never unconditionally: a nil *ControlListener
	// stored in an io.Closer field is a NON-nil interface holding a nil
	// pointer, so `if d.ctlCloser != nil` would pass and shutdown would call
	// Close on nil. The channel is left nil (and so permanently unready) when
	// there is no listener, which is exactly the inert select case
	// DaemonConfig.Control documents.
	if ctl != nil {
		daeCfg.Control = ctl.Commands()
		daeCfg.ControlCloser = ctl
	}
	dae = NewDaemon(daeCfg)

	// Initial grab set: the default layer's global chords. GrabManager
	// reports each problem itself the first time it appears (grabs.go),
	// so nothing further is printed here.
	dae.resyncGrabs()
	daemonLog(fmt.Sprintf("%d chords grabbed on %s via XI2 ($mod=%s)", len(grabs.Active()), display, mod))
	warnIfKeyboardGrabbed(display, probeKeyboardGrab, daemonLog)

	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGHUP, syscall.SIGTERM, syscall.SIGINT)
	defer signal.Stop(sig)

	return dae.Run(sig)
}

// warnIfKeyboardGrabbed is hotkeyd.py:1594-1604, which the port had dropped
// (found by the sp021 parity gate, dotfiles-ylmp.15, against test-hotkeyd.sh
// stage 14). A "N chords grabbed" line above a completely INERT daemon is the
// exact confident-and-wrong signal that cost an afternoon of debugging in
// dotfiles-hwds.30: an exclusive keyboard grab bypasses every passive grab on
// the display, i3's included, so nothing fires while it is held and every
// other liveness signal still reads healthy.
//
// A WARNING, never a refusal to start. The grab is somebody else's and it
// will end — a screen gets unlocked — and a daemon that exited here would
// need a human to notice and restart it at exactly the moment the user is
// coming back to the machine.
//
// Probed on its OWN connection (probeKeyboardGrab opens one per attempt) so
// what is being asked about is never the daemon's own passive grabs, and only
// at startup: nothing is physically held a millisecond after launch, so the
// dotfiles-hwds.31 implicit-grab false positive cannot fire here the way it
// could mid-session. Silent when the question cannot be asked at all.
// The probe is a parameter rather than a direct call so both arms are
// testable without an X server holding a real grab -- run() itself cannot be
// driven that way (see run's doc), and "the warning did not fire" is the
// failure mode that has to stay covered.
func warnIfKeyboardGrabbed(display string, probe func(string) (string, bool), logf func(string)) {
	why, grabbed := probe(display)
	if !grabbed {
		return
	}
	logf(fmt.Sprintf("WARNING on %s — %s. The chords above are registered but "+
		"BYPASSED: an exclusive grab overrides every passive one, i3's included, "+
		"so no bind fires here until it is released. Usual holder: a locked "+
		"screen. Not a daemon fault and not fixable by restarting it "+
		"(dotfiles-hwds.30)", display, why))
}

// effectiveBinds is the grab set this PROCESS actually uses, given the raw
// $KWI3SOCK value run() read (kwi3Sock — "" for an i3/sway session, or one
// that has not exported it). Pure and unit-tested directly (bd kwi3-55l.1):
// Kwi3OnlyBinds (config.go — today just $mod+Shift+q, "kill") is appended
// ONLY for a kwi3 session, so a plain i3 session's grab set — and therefore
// `check --ownership` run against the real i3/config.common — is Binds,
// unchanged, byte for byte. A fresh slice is returned in the kwi3 case so
// appending here can never alias (and later grow into) Binds's own backing
// array.
func effectiveBinds(kwi3Sock string) []bind.Bind {
	if kwi3Sock == "" {
		return Binds
	}
	out := make([]bind.Bind, 0, len(Binds)+len(Kwi3OnlyBinds))
	out = append(out, Binds...)
	_, kwi3Over := splitHostOverrides(hostOverrides(), Kwi3OnlyBinds)
	out = append(out, applyHostOverrides(Kwi3OnlyBinds, kwi3Over)...)
	return out
}

// validateTable enforces us019's AC: an invalid table is refused BY NAME
// and the daemon does not start, checked before any grab. Pure --
// reused by run()'s startup path and unit-tested directly without X.
func validateTable(binds []bind.Bind, layers map[string]bind.Layer, mod string) error {
	problems := bind.Validate(binds, layers, mod)
	if len(problems) == 0 {
		return nil
	}
	msgs := make([]string, len(problems))
	for i, p := range problems {
		msgs[i] = string(p)
	}
	return fmt.Errorf("%d problem(s) in the bind table:\n  %s", len(problems), strings.Join(msgs, "\n  "))
}

// xiVersionSource is the subset of *x11.Conn's behaviour requireXI2
// needs -- the seam that lets it be unit-tested with a fake XI2-less (or
// XI2-1.x) server, no Xvfb required.
type xiVersionSource interface {
	QueryExtension(name string) (x11.ExtensionInfo, error)
	XIQueryVersion(majorOpcode byte, major, minor uint16) (x11.XIVersion, error)
}

var _ xiVersionSource = (*x11.Conn)(nil)

// requireXI2 asserts this display can do XI2, or returns a named error --
// fail fast at startup (exit 5, see run()) rather than a silent fallback
// to core XGrabKey (adr0021's anti-pattern list) or a stack trace at the
// first keypress. Ported from hotkeyd.py's require_xi2.
func requireXI2(x xiVersionSource) (x11.ExtensionInfo, error) {
	ext, err := x.QueryExtension("XInputExtension")
	if err != nil {
		return ext, fmt.Errorf("cannot query the XInputExtension on this display: %w", err)
	}
	if !ext.Present {
		return ext, fmt.Errorf(
			"this display has no XInputExtension -- hotkeyd grabs via XI2 " +
				"and will not fall back to core grabs, which carry no source device")
	}
	ver, err := x.XIQueryVersion(ext.MajorOpcode, 2, 3)
	if err != nil {
		return ext, fmt.Errorf("XIQueryVersion failed on this display: %w", err)
	}
	if ver.Major < 2 {
		return ext, fmt.Errorf("this display speaks XInput %d.%d; hotkeyd needs XI2 (2.0 or later)", ver.Major, ver.Minor)
	}
	return ext, nil
}

// i3SocketResolver returns a display-pinned, $I3SOCK-safe i3 IPC socket
// path resolver for display — the pathFn NewClient's own doc says a
// daemon (as opposed to a quick CLI tool) must inject (bd notes on this
// task): the package's own DiscoverSocket reads $I3SOCK, which i3
// injects into the environment of every process it execs, so a daemon
// started for :10 by :0's i3 would inherit :0's socket and every
// dispatch would land on the wrong window manager (a chord in the RDP
// session moving a window on the native desktop).
//
// Order: $HOTKEYD_I3SOCK (an operator/test override i3 never injects, so
// it cannot mis-route a session) -> `i3 --get-socketpath` run with
// DISPLAY pinned to THIS daemon's display and I3SOCK scrubbed from its
// environment.
//
// Deliberately narrower than hotkeyd.py's i3_socket_path, which tries the
// I3_SOCKET_PATH root-window property (via its own X connection) before
// falling back to the CLI: that property is an i3-defined atom, and
// internal/x11 has no InternAtom request yet (out of every landed sp021
// task's files_touched) — filed as discovered work rather than silently
// reproduced with a hand-rolled request here. The safety property this
// task actually needs — never resolving to the WRONG i3 — is fully
// preserved by the two tiers kept: neither reads $I3SOCK, and the CLI
// tier is pinned to this daemon's own display every time.
func i3SocketResolver(display string) func() (string, error) {
	return func() (string, error) {
		if p := os.Getenv("HOTKEYD_I3SOCK"); p != "" {
			return p, nil
		}
		env := make([]string, 0, len(os.Environ())+1)
		for _, kv := range os.Environ() {
			if strings.HasPrefix(kv, "I3SOCK=") {
				continue
			}
			env = append(env, kv)
		}
		env = append(env, "DISPLAY="+display)
		cmd := exec.Command("i3", "--get-socketpath")
		cmd.Env = env
		out, err := cmd.Output()
		if err != nil {
			return "", fmt.Errorf("i3 --get-socketpath: %w", err)
		}
		return strings.TrimSpace(string(out)), nil
	}
}

// buildPublisher constructs display's state-socket publisher (internal/
// layer, sp021 Task 8 / bd dotfiles-ylmp.7). initial is the engine's
// actual starting state — always {Layer: layer.DefaultLayer, Mod: ""} for
// a freshly constructed Engine (NewEngine seeds layerName to DefaultLayer,
// and Mod stays "" until some modifier is observed held; see engine.go),
// so this is computed without needing a live Engine to ask, and is passed
// to NewEngine's own Config.Publisher afterwards — see run()'s
// construction order.
//
// Policy (bd notes on this task, routed from ylmp.7's implementer): the
// feed is best-effort — grabs are the daemon's job, the state socket is a
// convenience for ft009's bars — so ANY failure to bind the socket
// (layer.ErrChannelUnavailable, or any other error NewStatePublisher
// returns) is logged and the daemon proceeds with publisher == nil, which
// layer.Engine already treats as "no feed" (engine.go's publish() checks
// `e.publisher != nil`).
func buildPublisher(display string, log func(string)) (layer.Publisher, *layer.StatePublisher) {
	initial := layer.State{Layer: layer.DefaultLayer}
	pub, err := layer.NewStatePublisher(layer.SocketPath(display), initial)
	if err != nil {
		log(fmt.Sprintf("state publisher unavailable, continuing without a state feed: %s", err))
		return nil, nil
	}
	return pub, pub
}

// buildControl constructs display's control-socket listener (control.go,
// sp023 Task 3), or returns nil.
//
// Policy is buildPublisher's, deliberately: grabs are the daemon's job and
// BOTH sockets are conveniences, so any failure to bind (a vanished
// $XDG_RUNTIME_DIR — *ErrControlUnavailable — or anything else
// NewControlListener returns) is LOGGED and the daemon serves without a
// control socket. The `set-layer` verb then fails named at the client
// (sp023's "known limitations"), which is a better outcome than refusing to
// serve keys because an auxiliary socket could not be created.
//
// Returns the concrete *ControlListener rather than an interface so the
// caller can distinguish "no listener" without the typed-nil trap — see the
// guard at its call site in run().
func buildControl(display string, log func(string)) *ControlListener {
	ctl, err := NewControlListener(ControlConfig{Path: proc.ControlPath(display), Log: log})
	if err != nil {
		log(fmt.Sprintf("control socket unavailable, continuing without set-layer: %s", err))
		return nil
	}
	log(fmt.Sprintf("control socket listening at %s", ctl.Path()))
	return ctl
}

// pointerQuerier is the subset of *x11.Conn's behaviour
// newPointerModifierQuery needs.
type pointerQuerier interface {
	QueryPointer(window uint32) (x11.PointerInfo, error)
}

var _ pointerQuerier = (*x11.Conn)(nil)

// newPointerModifierQuery builds a DaemonConfig.NewModQuery factory over a
// real X connection. Each call to the returned func() layer.ModifierDown
// gives one PollIdle tick a query that issues AT MOST ONE QueryPointer
// round trip, regardless of how many canons that tick asks about (at most
// two: the held set's members plus the active hold layer's modifier — see
// hold.go's PollIdle) — decoded once from PointerInfo.Mask and cached in
// the closure for every subsequent ModifierDown call within that same
// tick.
//
// Design note (bd notes on this task, routed from ylmp.6's implementer):
// layer.PollIdle's ModifierDown(mod) signature asks one modifier at a
// time rather than taking a whole down-set. That shape is kept AS-IS —
// QueryPointer's core-protocol Mask field already reports every modifier
// at once, so this wrapper absorbs the "one round trip, many questions"
// optimisation at the CALLER instead of changing PollIdle's signature.
// Changing the signature would only move where the caching lives, not
// remove the need for it, and the per-modifier shape is simpler to unit
// test (hold_test.go already does) and to fake in daemon_test.go — so
// this task confirms per-modifier querying rather than asking for a
// down-mask parameter.
func newPointerModifierQuery(x pointerQuerier, root uint32) func() layer.ModifierDown {
	return func() layer.ModifierDown {
		var (
			fetched  bool
			mask     uint16
			fetchErr error
		)
		return func(mod string) (bool, error) {
			if !fetched {
				info, err := x.QueryPointer(root)
				fetched = true
				if err != nil {
					fetchErr = err
				} else {
					mask = info.Mask
				}
			}
			if fetchErr != nil {
				return false, fetchErr
			}
			bit, ok := maskByModifier[bind.Modifier(mod)]
			if !ok {
				return false, fmt.Errorf("newPointerModifierQuery: unknown modifier %q", mod)
			}
			return uint32(mask)&bit != 0, nil
		}
	}
}
