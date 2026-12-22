#!/bin/sh
# test-qml-module.sh - qs-qml-module.sh against throwaway import trees.
set -u
S="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/qs-qml-module.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/a" "$T/b/LibCamera" "$T/qt/Org/Kde" "$T/c/Empty"
: > "$T/b/LibCamera/qmldir"; : > "$T/qt/Org/Kde/qmldir"
fails=0
t() { # name want env...
    _n=$1 _w=$2; shift 2
    env -u QML_IMPORT_PATH -u QML2_IMPORT_PATH QS_QT_QML_DIRS="$T/qt" "$@" sh "$S" "${M-LibCamera}" 2>/dev/null
    _r=$?
    if [ "$_r" = "$_w" ]; then echo "ok   $_n"; else echo "FAIL $_n (exit $_r, want $_w)"; fails=$((fails + 1)); fi
}
t "found on QML_IMPORT_PATH, second entry"  0 QML_IMPORT_PATH="$T/a:$T/b"
t "found on QML2_IMPORT_PATH"               0 QML2_IMPORT_PATH="$T/b"
t "absent: desktop KWin session's path"     1 QML_IMPORT_PATH="$T/a"
t "absent: no import path at all"           1
M=Empty t "a directory without qmldir is not one" 1 QML_IMPORT_PATH="$T/c"
M=Org.Kde t "dotted name in Qt's own dir"   0
M= t "no module name: usage, exit 2"        2
[ "$fails" = 0 ]
