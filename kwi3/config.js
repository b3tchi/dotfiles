// kwi3 config — Jan's values (migrated from kwi3/config + kwinrc-settings.sh
// by sp004 Task 10, kwi3-234.10, adr0013). Linked by kwi3/dot.yaml to
// ~/.config/kwi3/config.js; the X11 host also honours $KWI3_CONFIG /
// $KWI3_CONFIG_JS pointing straight at this file. See
// https://github.com/b3tchi/kwi3 i3kwin/README.md's Configuration section
// (and i3kwin/examples/config.js for a generic annotated starting point —
// this file is the real values, not the tutorial).
//
// FORMAT: a full JavaScript file (adr0013) - kwi3's ONLY user configuration
// surface, replacing the old i3-syntax ~/.dotfiles/kwi3/config entirely. It
// runs in the SAME scope as core/ and the adapter: the X11 host evaluates it
// directly at startup, install.sh concatenates it into KWin's tiling.js. The
// `kwi3` global below is already defined - nothing to import.
//
// =====================================================================
// kwi3-234.10: settings (this block). Do not add hooks in here - kwi3-234.14
// (the Quickshell runner rule: onWindowAdded for qs-launcher/qs-projects/
// qs-switcher) appends its own kwi3.onWindowAdded(...) calls in the marked
// section below, so the two land as a clean, non-overlapping merge.
// =====================================================================

kwi3.set({
    // Shared with i3/config.common via i3/colors.conf, one source of truth
    // for both — see i3/colors.conf's own header for how kwi3's OLD rcfile
    // reader resolved the `include`; that indirection is gone now (config.js
    // has no include mechanism, and needs none - the values are copied in
    // directly below), but the colours themselves are unchanged.
    palette: {
        focused:         '#152024 #152024 #FDF6E3 #222D31',
        focusedInactive: '#152024 #152024 #707880 #222D31',
        unfocused:       '#222D31 #222D31 #707880 #222D31',
        urgent:          '#CB4B16 #FDF6E3 #16a085 #268BD2',
        placeholder:     '#152024 #152024 #FDF6E3 #152024'
    },

    // The terminal's face and size — the titlebar is one terminal ROW tall
    // and draws in this same face, so it has to match what the session's
    // terminal actually renders in.
    font: 'Iosevka 16',

    // THE MODULE: Jan's session font's real character cell in pixels,
    // measured — not the placeholder in examples/config.js. Every tiled
    // window, split and gap is a whole number of this cell.
    //
    // On KWin (the phone; `workspace` is KWin's scripting global, absent
    // from the X11 host) the row is 20: the phone screen runs at scale 1.5,
    // where 8x20 is exactly 12x30 device pixels. A cell that is not a whole
    // number of device pixels (8x21 at 1.6) makes foot round its own cell
    // up and drift a fraction of a pixel per row off this grid; the
    // phone's foot.ini pins line-height=20px to match.
    module: typeof workspace !== 'undefined' ? [8, 20] : [8, 21],

    // The focus ring: thickness 2px, corner radius 4px, colour matching
    // qs-focus-border.py's BC (~/.dotfiles/quickshell/qs-focus-border.py:
    // BW, BR = 2, 4; BC = #16a085) — i3 draws no frame; this is Jan's own,
    // separate program's colours, kept in step here rather than duplicated.
    frame: '2 4 #16a085',

    // The workspace bar's background, served to the bar over i3's own
    // GET_BAR_CONFIG (bar id "kwi3").
    barBackground: '#000000',

    // The modifier every i3kwin binding hangs off. Previously read from
    // kwinrc's Script-i3kwin group (phone/config/kwinrc-settings.sh); that
    // key is retired for i3kwin's own tiling script - this is now the only
    // place that sets it. i3kwinspawn (a separate KWin script, launcher
    // bindings only) still reads its own copy from kwinrc, unaffected by
    // this file - keep the two in step by hand if either changes.
    modifier: 'Alt',

    // The focus ring per hotkeyd mode (kwi3-55l.25, kwi3-55l.30). hotkeyd
    // sends kwi3 `mode.set {name}` on every change, and the name is the
    // EFFECTIVE mode (kwi3-55l.29): the held mod sub-layer's label when one
    // is held, else the layer name. `default` (no layer) always keeps
    // `frame`'s colour above and cannot be listed here.
    //
    // Jan 2026-09-29: "nav mode including submodes and screenshot mode too
    // other modes should not have frame" + "nav RESIZE" (red).
    //
    // Every name hotkeyd/cmd/hotkeyd/config.go's table can send, so none
    // falls into '*' by accident:
    //   nav              layer ($mod+o)                     -> orange
    //   move             nav sub-layer (held Ctrl)          -> orange
    //   resize           nav sub-layer (held Alt/Mod1), and
    //                    the standalone resize layer ($mod+r) -> red
    //   screenshot       External layer, qs-screenshot aiming -> orange
    //   screenshot-drag  External layer, region being drawn -> no ring ('*';
    //                    the old qs-focus-border dropped it here too - a
    //                    "this is what `w` captures" ring is stale mid-drag)
    //   system           one-shot session menu ($mod+0)     -> no ring ('*')
    //   switcher         alt-tab hold layer ($mod+Tab)      -> no ring ('*')
    // #DC322F is solarized red (Jan's resize choice); #CB4B16 is the orange
    // of his urgent border and the old overlay's MODE_BC (the colour it
    // painted for an active layer) - change either here, nowhere else.
    modeFrame: {
        nav:        '#CB4B16',
        move:       '#CB4B16',
        resize:     '#DC322F',
        screenshot: '#CB4B16',
        '*':        'none'
    }

    // focusFrame defaults to true (unset here, matching the old kwi3/config,
    // which never set kwi3_focus_frame either).
});

// Windows (i3kwin-win32): the same settings with two overrides. Windows has
// IosevkaTerm Nerd Font (scoop nerd-fonts/IosevkaTerm-NF), which Qt names
// "IosevkaTerm Nerd Font" - there is no plain "Iosevka" - and Jan wants new
// windows tabbed there. %APPDATA%\kwi3\config.js only includes this file.
// kwi3.host is undefined on a kwi3 older than kwi3-gv63, so this is skipped.
if (kwi3.host === 'win32') {
    kwi3.set({
        font: 'IosevkaTerm Nerd Font 16',
        workspaceLayout: 'tabbed'
    });

    // The runner (kwi3-run.exe's launcher and switcher window, titled
    // exactly `kwi3-run`; sp012 Task 13, kwi3-hoex.13) is the Windows
    // counterpart of the qs-launcher rule further down: floated, no kwi3
    // chrome (it draws its own), centred on the tile grid and focused.
    // Inside this branch, so neither X11 nor KWin ever sees it.
    kwi3.onWindowAdded({ title: /^kwi3-run$/ }, w => {
        w.float();
        w.noFrame();
        w.moveTo(kwi3.grid.center(w));
        w.focus();
    });

    // WezTerm (window_decorations = "RESIZE", wezterm/wezterm.lua) folds its
    // caption into its own client, so its frame is all it needs: no kwi3
    // titlebar over it, the row given back to the terminal. The focus ring
    // stays (unlike noFrame()). Other GUI applications keep kwi3's bar above
    // their own caption - Jan's call (kwi3-i0fg, 2026-11-03). A host older
    // than kwi3-i0fg has no clientDecorated() on the handle, so it is
    // checked rather than called blind (a throwing rule is only rolled
    // back and logged, but there is no reason to log it every window).
    kwi3.onWindowAdded({ class: /^org\.wezfurlong\.wezterm$/ }, w => {
        if (typeof w.clientDecorated === 'function') {
            w.clientDecorated();
        }
    });
}

// =====================================================================
// kwi3-234.14: Quickshell runner rules land here (onWindowAdded for
// qs-launcher / qs-projects / qs-switcher). kwi3-55l.2 widened the same
// rule to qs-clip / qs-notif (the clipboard picker and the notification
// history browser, quickshell/config/ClipHistory.qml + NotifHistory.qml) -
// they open as plain top-level Qt windows exactly like the other three
// (FramelessWindowHint, no dialog/utility window-type hint kwi3 could float
// on automatically - see i3kwin/core/classify.js's `dialog`/`special`
// checks, which never fire for any of these six), so i3 has always needed
// an explicit for_window title rule for them too: i3/config.common's
// `for_window [title="qs-clip"] floating enable, border none, move
// position center` and the identical `qs-notif` line, right beside the
// launcher/projects/switcher ones this rule already mirrors. Before this
// fix the two were tiled on kwi3 - stealing a tile like any ordinary
// window - because the regex below stopped at `switcher`.
//
// All six Quickshell runner/picker windows are ordinary windows to kwi3
// unless told otherwise: floated, undecorated (each draws its own chrome,
// so a tiler titlebar would double up), centred on the tile grid
// (kwi3.grid.center - whole cells, ft008/ft009, matching i3's own `move
// position center`) and focused the moment they are managed (adr0013's own
// sample).
// =====================================================================

// Fixed input coordinate (user 2026-12-12): every dialog's input row sits on
// ONE grid cell, whatever the dialog and however many rows it lists. The
// input is each window's top row, so the top edge goes on the grid row that
// centring a single row (kwi3.grid.row tall) would pick, i.e. the row nearest
// the work area's vertical centre; the list hangs down from it. Centring the
// whole window instead moved the input with every list length. x is the
// grid-snapped centre of a DialogTheme.width dialog (quickshell's
// Common/DialogTheme.qml: 480 px rounded to whole modules), whatever the
// window's own width: the wider switcher ($mod+Tab, 640) starts at the same
// x as the rest and extends right, as qs-cmdline's panel does.
var DIALOG_WIDTH = 480;

function dialogInputPoint(w) {
    var mw = kwi3.grid.module.w;
    var dw = mw > 0 ? Math.max(1, Math.round(DIALOG_WIDTH / mw)) * mw : DIALOG_WIDTH;
    var cell = { areaX: w.areaX, areaY: w.areaY, areaWidth: w.areaWidth,
                 areaHeight: w.areaHeight, width: dw, height: kwi3.grid.row };
    var p = kwi3.grid.center(cell);
    // Narrow screen (phone, or a scale change quickshell's own screen size
    // lags behind): a window wider than the room right of that x is pulled
    // left, whole modules, until its right edge is inside the area - never
    // left of the grid origin. The input moves only when it cannot fit.
    var right = w.areaX + w.areaWidth;
    if (mw > 0 && p.x + w.width > right) {
        var full = { areaX: w.areaX, areaY: w.areaY, areaWidth: w.areaWidth,
                     areaHeight: w.areaHeight, width: w.areaWidth, height: 0 };
        var left = kwi3.grid.center(full).x;          // area x + grid origin
        var x = left + Math.floor((right - w.width - left) / mw) * mw;
        p.x = Math.max(x < left ? w.areaX : left, x);
    }
    return p;
}

kwi3.onWindowAdded({ title: /^qs-(launcher|projects|switcher|clip|notif)$/ }, w => {
    w.float();
    w.noFrame();
    w.moveTo(dialogInputPoint(w));
    w.focus();
});

// qs-cmdline asks for the whole screen (its output grows up from the input,
// its completions hang down) and lays the panel out itself: it is placed
// exactly on the work area, and Cmdline.qml puts its input on the same grid
// row as dialogInputPoint() from that origin.
kwi3.onWindowAdded({ title: /^qs-cmdline$/ }, w => {
    w.float();
    w.noFrame();
    w.moveTo({ x: w.areaX, y: w.areaY });
    w.focus();
});

// The controls panel (quickshell Bar.qml, hotkeyd's controls layer): placed
// like the runners, but never focused - it only shows values, hotkeyd owns
// the keys, and focus must stay on the window the user was in.
kwi3.onWindowAdded({ title: /^qs-controls$/ }, w => {
    w.float();
    w.noFrame();
    w.moveTo(kwi3.grid.center(w));
});

// The which-key menu (quickshell WhichKey.qml, hotkeyd's which-key layer):
// never focused either. In the bottom right corner of the work area, on the
// grid and one module clear of the edges, so it covers little of the window
// the user is in.
function bottomRightPoint(w) {
    var p = kwi3.grid.center(w), mw = kwi3.grid.module.w, mh = kwi3.grid.module.h;
    var toEnd = (pos, size, end, cell) => cell > 0
        ? pos + Math.floor((end - size - pos) / cell) * cell : end - size;
    return {
        x: Math.max(w.areaX, toEnd(p.x, w.width, w.areaX + w.areaWidth - mw, mw)),
        y: Math.max(w.areaY, toEnd(p.y, w.height, w.areaY + w.areaHeight - mw, mh))
    };
}

kwi3.onWindowAdded({ title: /^qs-whichkey$/ }, w => {
    w.float();
    w.noFrame();
    w.moveTo(bottomRightPoint(w));
    // Its keys act on the focused window, which must stay the one under it.
    // Guarded: kwi3 before v0.2.23 has no noFocus().
    if (w.noFocus) w.noFocus();
});

// =====================================================================
// kwi3-55l.9 (discovered auditing kwi3-55l.2): the rest of i3/config.common's
// `for_window [...] floating enable` rules — i3/config.common:316-342, every
// non-Quickshell app i3 has ever floated by class/title — mirrored here so
// the same ~27 windows float on kwi3 instead of stealing a tile. Without
// this table only the dialog/utility window-type hint core/classify.js
// already recognises kept a window off the grid; none of these apps carry
// one, so on a kwi3 session every one of them used to tile.
//
// JAN DECISION 2026-09-28 (kwi3-55l.9): port ALL of these, one row per
// i3/config.common `for_window` line, translated faithfully:
//   - i3 criteria are UNANCHORED PCRE substring matches against WM_CLASS
//     class/instance or the window title (i3's own semantics, unrelated to
//     kwi3) — so each RegExp below carries no ^/$, matching
//     core/config-api.js's kwi3MatchField(), which runs pattern.test(value)
//     with no anchoring of its own either.
//   - i3's case-insensitive `(?i)` prefix (System-config-printer.py,
//     virtualbox) becomes the RegExp's own `i` flag — JS regex syntax has no
//     inline (?i) group (confirmed: it throws "Invalid group"), so the flag
//     is the only faithful equivalent.
//   - ONE deliberate narrowing: i3's `System-config-printer.py` has an
//     UNESCAPED `.` (PCRE: any character), ported as `\.` (a literal dot),
//     so e.g. class `System-config-printerXpy` floats on i3 but tiles here.
//     Every other pattern is character-for-character i3's.
//   - i3's per-rule `sticky enable` (i3_help, Lxappearance, Nitrogen, qt5ct,
//     Qtconfig-qt4) is NOT ported — kwi3.onWindowAdded's hook handle
//     (core/reconcile.js kwi3WindowHandle: float/noFrame/moveTo/focus only)
//     has no sticky-equivalent method yet, blocked on kwi3-8kr. Marked
//     `sticky: true` below as a marker for whoever wires kwi3-8kr up; the
//     loop below ignores that field today.
//   - Oblogout's i3 rule is `fullscreen enable`, not `floating enable` — the
//     hook handle has no fullscreen() method either (only float/noFrame/
//     moveTo/focus), so it is floated like the rest of the table instead of
//     dropped. Not a faithful port of "fullscreen", just the closest thing
//     kwi3's hook API can do today; note it if kwi3 ever grows a fullscreen
//     hook method.
//   - i3's per-rule `border ...` clause (pixel 1 / normal / none) has no
//     onWindowAdded equivalent (no border method on the hook handle) and is
//     dropped; a floated window keeps kwi3's normal float decoration.
//   - `for_window [urgent=latest] focus` (i3/config.common:346) is
//     deliberately excluded per the same 2026-09-28 decision — kwi3 has no
//     urgent-window match key and no such auto-focus-on-urgent policy is
//     wanted here.
// =====================================================================

var KWI3_I3_FLOAT_RULES = [
    // match                                              i3 source line   sticky in i3? (kwi3-8kr, not ported)
    { match: { title: /alsamixer/ } },                                  // :316
    { match: { class: /calamares/ } },                                  // :317
    { match: { class: /Clipgrab/ } },                                   // :318
    { match: { title: /File Transfer*/ } },                             // :319
    { match: { class: /fpakman/ } },                                    // :320
    { match: { class: /Galculator/ } },                                 // :321
    { match: { class: /GParted/ } },                                    // :322
    { match: { title: /i3_help/ }, sticky: true },                      // :323
    { match: { class: /Lightdm-settings/ } },                           // :324
    { match: { class: /Lxappearance/ }, sticky: true },                 // :325
    { match: { class: /Manjaro-hello/ } },                              // :326
    { match: { class: /Manjaro Settings Manager/ } },                   // :327
    { match: { title: /MuseScore: Play Panel/ } },                      // :328
    { match: { class: /Nitrogen/ }, sticky: true },                     // :329
    { match: { class: /Oblogout/ } },                                   // :330 (i3: fullscreen enable — floated instead, see above)
    { match: { class: /octopi/ } },                                     // :331
    { match: { title: /About Pale Moon/ } },                            // :332
    { match: { class: /Pamac-manager/ } },                              // :333
    { match: { class: /Pavucontrol/ } },                                // :334
    { match: { class: /qt5ct/ }, sticky: true },                        // :335
    { match: { class: /Qtconfig-qt4/ }, sticky: true },                 // :336
    { match: { class: /Simple-scan/ } },                                // :337
    { match: { class: /System-config-printer\.py/i } },                 // :338 (i3: (?i))
    { match: { class: /Skype/ } },                                      // :339
    { match: { class: /Timeset-gui/ } },                                // :340
    { match: { class: /virtualbox/i } },                                // :341 (i3: (?i))
    { match: { class: /Xfburn/ } }                                      // :342
];

KWI3_I3_FLOAT_RULES.forEach(function (rule) {
    kwi3.onWindowAdded(rule.match, w => { w.float(); });
});
