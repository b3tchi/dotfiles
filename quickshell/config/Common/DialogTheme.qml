pragma Singleton
import Quickshell
import QtQuick
import "."

// Shared geometry + colors for the i3 dialog family (launcher, switcher,
// projects, clip picker). Single source for the constants that used to be
// hardcoded and drifting across config/Overlay.qml and ClipHistory.qml.
// Values are lifted VERBATIM from config/Overlay.qml (sp017 AC1) — do not
// retune them here without matching the pre-refactor render.
//
// sp004 Task 14 (kwi3-234.14, ft008 kwi3-grid-feed): under a real kwi3
// session (Kwi3Grid.active) font/rowHeight/inputHeight/width/pad are derived
// from kwi3's own character-cell grid instead of these literals, so the
// dialogs line up with the tiles sharing the screen. Kwi3Grid.active stays
// false forever under i3/sway — Kwi3Client never even attempts a connection
// without $KWI3SOCK (see Kwi3Client.qml's own header) — so every property
// below falls straight back to the AC1 literal on that path, unchanged.
//
// The whole-cell derivation: Kwi3Grid's HEADER (core/defaults.js) equals
// MODULE_H exactly (one titlebar row IS one module row), so rowHeight is
// already a whole module on its own; width and pad are rounded to the
// nearest whole number of modules via Kwi3Grid.cells() (never zero cells —
// cells() floors at 1), which is what keeps total height a whole multiple of
// moduleH for any row count: (1 + n)*moduleH [input + n rows] + pad, and pad
// is itself k*moduleH.
Singleton {
    id: theme

    // WM detection — mirrors config/Overlay.qml `isSway` so fontSize tracks
    // the compositor (sway renders one px smaller than i3, historically).
    readonly property bool isSway: Quickshell.env("SWAYSOCK") !== null

    // --- AC1 parity constants (config/Overlay.qml) — the i3/sway fallback,
    // and the base a kwi3 session's whole-cell values are derived FROM (the
    // 480/8 launcher width and the 8px pad are pre-existing choices; kwi3
    // just rounds them onto its own grid rather than replacing them with new
    // numbers of their own). ---
    readonly property int _fallbackWidth: 480       // overlay.width launcher/projects
    readonly property int _fallbackRowHeight: 32    // list delegate height
    readonly property int _fallbackPad: 8           // list vertical padding (+8)
    readonly property string _fallbackFont: "Iosevka Nerd Font"
    readonly property int _fallbackFontSize: isSway ? 14 : 16
    // kwi3-55l.19: the pre-kwi3 AC1 literal for the row/input left inset —
    // never derived from any grid, i3/sway has none to derive it from. It
    // is NOT a whole multiple of the fallback dialogs' own font metrics
    // either; it was simply the pixel value that looked right under i3.
    readonly property int _fallbackTextLeftMargin: 12

    readonly property int width: Kwi3Grid.active
        ? Kwi3Grid.cells(_fallbackWidth, Kwi3Grid.moduleW) * Kwi3Grid.moduleW
        : _fallbackWidth
    readonly property int rowHeight: Kwi3Grid.active ? Kwi3Grid.rowHeight : _fallbackRowHeight
    readonly property int inputHeight: rowHeight
    readonly property int pad: Kwi3Grid.active
        ? Kwi3Grid.cells(_fallbackPad, Kwi3Grid.moduleH) * Kwi3Grid.moduleH
        : _fallbackPad
    readonly property string font: Kwi3Grid.active ? Kwi3Grid.fontFamily : _fallbackFont
    readonly property int fontSize: Kwi3Grid.active ? Kwi3Grid.fontPixelSize : _fallbackFontSize

    readonly property string inputBg: "#152024"
    readonly property int maxRows: 8          // Math.min(n, 8) visible cap
    readonly property string bodyBg: "#222D31"
    readonly property string fg: "#FDF6E3"

    // --- shared accent / muted / urgent + spacing ---
    readonly property string accent: "#16a085"   // selection bar + match hi
    readonly property string muted: "#707880"    // placeholder / ws / focused
    readonly property string urgent: "#CB4B16"   // urgent-window accent

    // sp049 T4: 16 ANSI colors (0-7 normal, 8-15 bright) for Sgr.toHtml in the
    // Cmdline output area. Solarized-leaning to sit on bodyBg/fg above; pass
    // this array as Sgr.toHtml's `palette`.
    readonly property var ansi: [
        "#152024", "#dc322f", "#859900", "#b58900",
        "#268bd2", "#d33682", "#2aa198", "#eee8d5",
        "#707880", "#e8604c", "#a2b830", "#d9a520",
        "#4aa3e0", "#e0609e", "#3cc4b8", "#fdf6e3"
    ]

    // kwi3-55l.19: row/input left inset. Every other whole-cell property
    // above (width/rowHeight/pad) was already re-derived from Kwi3Grid when
    // a kwi3 session is live (sp004 T14) — this was the one left as the
    // bare _fallbackTextLeftMargin (12px) even under Kwi3Grid.active, so the
    // dialog's own first glyph column (Overlay.qml/Combo.qml anchor every
    // Text/TextInput's left edge off this) landed 12px in against a module
    // that is only 8px on Jan's session (12 is 1.5 cells) — bigger than one
    // module AND off the grid by a half cell, rather than aligned with the
    // tab/titlebar text one module in that this dialog sits beside. One
    // whole module (Kwi3Grid.moduleW) is exactly what the other dialog
    // insets already use as their unit (Kwi3Grid.cells() rounds width/pad
    // onto it) — this is the same rule applied to the one property that had
    // been left out. i3/sway (Kwi3Grid.active never true there) keeps the
    // unchanged 12px fallback.
    readonly property int textLeftMargin: Kwi3Grid.active ? Kwi3Grid.moduleW : _fallbackTextLeftMargin

    // Fixed input coordinate (user 2026-12-12). kwi3/config.js puts every
    // dialog's input row on the grid row nearest the work area's centre
    // (dialogInputPoint); a dialog that lays itself out inside a work-area
    // sized window (Cmdline) asks these for the same cell. Mirrors kwi3's
    // kwi3.grid.center() arithmetic (i3kwin core/config-api.js): centre,
    // round, then snap onto origin + k*cell, k >= 0. The origin is area
    // relative: x = contentLeft, y = marginOn(false) + frameGrab(), which
    // grid.get's reserve formula gives as 2*edgeMargin + row - reserve.
    // Without kwi3 (i3/sway) there is no grid: plain rounded centre.
    readonly property int gridOriginX: Kwi3Grid.active ? Kwi3Grid.contentLeft : 0
    readonly property int gridOriginY: Kwi3Grid.active
        ? 2 * Kwi3Grid.edgeMargin + Kwi3Grid.rowHeight - Kwi3Grid.reserve : 0
    function _centerOnGrid(total, size, origin, cell) {
        var v = Math.round((total - size) / 2)
        if (!(cell > 0)) return v
        return origin + Math.max(0, Math.round((v - origin) / cell)) * cell
    }
    // top of the input row in a window spanning the work area, height h
    function inputY(h) {
        return Kwi3Grid.active
            ? _centerOnGrid(h, Kwi3Grid.rowHeight, gridOriginY, Kwi3Grid.moduleH)
            : Math.round(h / 2 - inputHeight / 2)
    }
    // left of a panel pw wide in a window spanning the work area, width w
    function panelX(w, pw) {
        return Kwi3Grid.active
            ? _centerOnGrid(w, pw, gridOriginX, Kwi3Grid.moduleW)
            : Math.max(0, Math.round((w - pw) / 2))
    }
    // a panel width rounded down to whole grid cells (unchanged without kwi3)
    function wholeCellsW(px) {
        return Kwi3Grid.active && Kwi3Grid.moduleW > 0
            ? Math.max(1, Math.floor(px / Kwi3Grid.moduleW)) * Kwi3Grid.moduleW : px
    }
}
