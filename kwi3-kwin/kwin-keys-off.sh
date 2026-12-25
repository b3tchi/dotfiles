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
# Live through kglobalaccel (which also saves kglobalshortcutsrc); with no
# session bus (a deploy from a tty) the file is edited for the next start.
set -eu

if command -v busctl >/dev/null 2>&1 &&
   json=$(busctl --user call org.kde.kglobalaccel /component/kwin \
          org.kde.kglobalaccel.Component allShortcutInfos --json=short 2>/dev/null); then
    printf '%s' "$json" | python3 -I -c '
import json, sys
for r in json.load(sys.stdin)["data"][0]:
    if r[6] and not r[0].startswith("i3kwin_"):
        print(r[0] + "\t" + r[1])
' | while IFS="	" read -r name friendly; do
        busctl --user call org.kde.kglobalaccel /kglobalaccel org.kde.KGlobalAccel \
            setForeignShortcut asai 4 kwin "$name" KWin "$friendly" 0 >/dev/null
        n=$((${n:-0} + 1)); echo "$n" >"${TMPDIR:-/tmp}/kwin-keys-off.$$"
    done
    n=$(cat "${TMPDIR:-/tmp}/kwin-keys-off.$$" 2>/dev/null || echo 0)
    rm -f "${TMPDIR:-/tmp}/kwin-keys-off.$$"
    echo "kwin: $n shortcut(s) cleared live; i3kwin_* kept"
    exit 0
fi

f=${XDG_CONFIG_HOME:-$HOME/.config}/kglobalshortcutsrc
[ -f "$f" ] || { echo "kwin: no $f - nothing to clear"; exit 0; }
python3 -I - "$f" <<'PY'
import sys
p = sys.argv[1]; out = []; grp = None; n = 0
for line in open(p, encoding="utf-8").read().split("\n"):
    if line.startswith("["):
        grp = line
    elif grp == "[kwin]" and "=" in line and not line.startswith(("_k_", "i3kwin_")):
        k, v = line.split("=", 1)
        parts = v.split(",", 2)
        if len(parts) == 3 and parts[0] not in ("none", ""):
            line = k + "=none," + parts[1] + "," + parts[2]; n += 1
    out.append(line)
open(p, "w", encoding="utf-8").write("\n".join(out))
print("kwin: %d shortcut(s) cleared in %s (no session bus); i3kwin_* kept" % (n, p))
PY
