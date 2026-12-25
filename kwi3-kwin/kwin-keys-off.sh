#!/bin/sh
# kwin-keys-off.sh - take every key off KWin's own shortcuts for the kwi3-kwin
# session: hotkeyd owns the keyboard there (user 2026-12-22: "all kwin default
# keybinding should be disabled"). Only i3kwin_* stay - kwi3's own, which is
# the panic key $mod+Shift+r. Idempotent. deploy-kwin-host.sh runs it, and
# kwi3/install-nura.sh on the phone and tablet; alone, it changes the running
# KWin at once.
#
# Why: KDE's defaults sit on the same chords as hotkeyd's. Meta+Tab opened
# KWin's window switcher beside hotkeyd's and took the keyboard, so $mod+Tab
# never cycled (dotfiles-geco).
#
# The lock key (ksmserver, Meta+L, hotkeyd's focus right) and the keyboard
# layout switcher (Meta+Alt+K/L) are other KDE components with the same clash,
# cleared too (user 2026-12-25).
#
# Live through kglobalaccel (which also saves kglobalshortcutsrc); with no
# session bus (a deploy from a tty) the file is edited for the next start.
# A fresh device has no file yet: it gets a copy of kglobalshortcutsrc beside
# this script, KDE's defaults with every key off. No i3kwin_* in it: the panic
# key's modifier differs per machine.
set -eu

if command -v busctl >/dev/null 2>&1 &&
   busctl --user call org.kde.kglobalaccel /component/kwin \
       org.kde.kglobalaccel.Component allShortcutInfos >/dev/null 2>&1; then
    n=0
    for c in kwin ksmserver KDE_Keyboard_Layout_Switcher; do
        # a component this session never registered has nothing to clear
        json=$(busctl --user call org.kde.kglobalaccel "/component/$c" \
               org.kde.kglobalaccel.Component allShortcutInfos --json=short 2>/dev/null) || continue
        rows=$(printf '%s' "$json" | python3 -I -c '
import json, sys
for r in json.load(sys.stdin)["data"][0]:
    if r[6] and not r[0].startswith("i3kwin_"):
        print("\t".join((r[2], r[0], r[3], r[1])))
')
        [ -n "$rows" ] || continue
        while IFS="	" read -r comp name compfriendly friendly; do
            busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel \
                setForeignShortcut asai 4 "$comp" "$name" "$compfriendly" "$friendly" 0 >/dev/null
            n=$((n + 1))
        done <<ROWS
$rows
ROWS
    done
    echo "kwin: $n shortcut(s) cleared live; i3kwin_* kept"
    exit 0
fi

f=${XDG_CONFIG_HOME:-$HOME/.config}/kglobalshortcutsrc
if [ ! -f "$f" ]; then
    # A copy, never a link: KDE rewrites the file.
    mkdir -p "$(dirname "$f")"
    install -m 600 "$(dirname "$(readlink -f "$0")")/kglobalshortcutsrc" "$f"
    echo "kwin: no $f yet - copied one with KDE's default keys cleared"
    exit 0
fi
python3 -I - "$f" <<'PY'
import sys
p = sys.argv[1]; out = []; grp = None; n = 0
for line in open(p, encoding="utf-8").read().split("\n"):
    if line.startswith("["):
        grp = line
    elif grp in ("[kwin]", "[ksmserver]", "[KDE Keyboard Layout Switcher]") and "=" in line and not line.startswith(("_k_", "i3kwin_")):
        k, v = line.split("=", 1)
        parts = v.split(",", 2)
        if len(parts) == 3 and parts[0] not in ("none", ""):
            line = k + "=none," + parts[1] + "," + parts[2]; n += 1
    out.append(line)
open(p, "w", encoding="utf-8").write("\n".join(out))
print("kwin: %d shortcut(s) cleared in %s (no session bus); i3kwin_* kept" % (n, p))
PY
