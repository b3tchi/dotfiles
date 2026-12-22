#!/bin/sh
# kwin-meta-tab-off.sh - take Meta+Tab and Meta+Shift+Tab off KWin's own window
# switcher ("Walk Through Windows") for the kwi3-kwin session. Idempotent.
# deploy-kwin-host.sh runs it; alone, it changes the running KWin at once.
#
# $mod is Super here, and $mod+Tab is hotkeyd's switcher (a hold layer that
# cycles with Tab while Super is down). KDE binds Meta+Tab to its own switcher
# too: it opened beside hotkeyd's and took the keyboard, so the Tab presses
# that should cycle never reached hotkeyd. Alt+Tab stays KWin's.
set -eu

# Qt key codes (as KWin stores them): Alt 0x08000000, Shift 0x02000000, Tab 0x01000001
ALT_TAB=$((0x08000000 | 0x01000001))
ALT_SHIFT_TAB=$((0x08000000 | 0x02000000 | 0x01000001))

set_keys() {   # set_keys ACTION KEYS FILE-VALUE
    if gdbus call --session --dest org.kde.kglobalaccel --object-path /kglobalaccel \
        --method org.kde.KGlobalAccel.setForeignShortcut \
        "['kwin', '$1', 'KWin', '$1']" "[$2]" >/dev/null 2>&1; then
        return 0
    fi
    # No running kglobalaccel (a deploy from a tty): the file, for the next start.
    kwriteconfig6 --file kglobalshortcutsrc --group kwin --key "$1" "$3,$4,$1"
}

set_keys "Walk Through Windows" "$ALT_TAB" "Alt+Tab" "Alt+Tab\tMeta+Tab"
set_keys "Walk Through Windows (Reverse)" "$ALT_SHIFT_TAB" "Alt+Shift+Tab" "Alt+Shift+Tab\tMeta+Shift+Tab"
echo "kwin: Meta+Tab is hotkeyd's, Alt+Tab stays KWin's switcher"
