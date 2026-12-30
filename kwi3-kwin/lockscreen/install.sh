#!/bin/sh
# install.sh - make KWin's locker usable in the kwi3-kwin session, without
# Plasma. No root. deploy-kwin-host.sh runs it. Idempotent.
#
#   qmldir, SessionManagement.qml   on the session's QML_IMPORT_PATH: the lock
#                                   screen. kwi3-kwin-session only enables the
#                                   locker when it is there.
#   ~/.config/kscreenlockerrc       lock on resume, password at once, and no
#                                   idle lock of KWin's own (default: 5 min),
#                                   which would ignore $mod+c's auto-lock
#   ~/.config/kglobalshortcutsrc    the locker's own key off: KDE's default,
#                                   Meta+L, is hotkeyd's focus right. Only
#                                   where the file has no entry for it yet;
#                                   kwin-keys-off.sh clears an existing one
set -eu
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
D=$HOME/.local/lib/kwi3/qml/org/kde/plasma/private/sessions

mkdir -p "$D"
for f in qmldir SessionManagement.qml; do
    cp "$HERE/$f" "$D/.$f.new"
    mv -f "$D/.$f.new" "$D/$f"
done

rc() { kwriteconfig6 --file kscreenlockerrc --group Daemon --key "$1" --type bool "$2"; }
rc Autolock false
rc LockOnResume true
rc RequirePassword true
kwriteconfig6 --file kscreenlockerrc --group Daemon --key LockGrace 0

K=${XDG_CONFIG_HOME:-$HOME/.config}/kglobalshortcutsrc
# no file at all: kwin-keys-off.sh makes one, this entry included
if [ -f "$K" ] && ! grep -q '^\[ksmserver\]' "$K"; then
    printf '\n[ksmserver]\nLock Session=none,Meta+L\\tScreensaver,Lock Session\n_k_friendly_name=Session Management\n' >>"$K"
fi
echo "lock screen: installed in $D"
