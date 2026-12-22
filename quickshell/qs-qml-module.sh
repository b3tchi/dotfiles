#!/bin/sh
# qs-qml-module.sh <Module> - exit 0 when a QML module of that name is where
# quickshell would import it from: a directory on $QML_IMPORT_PATH or
# $QML2_IMPORT_PATH, or Qt's own qml directory. shell.qml asks it before
# loading an overlay whose import only some hosts have (LibCamera: the camera
# dot, on the phone), so the others log no "module is not installed".
#   QS_QT_QML_DIRS  Qt's qml directories (tests; default: the usual distro paths)
[ $# -eq 1 ] && [ -n "$1" ] || { echo "usage: qs-qml-module.sh <Module>" >&2; exit 2; }
rel=$(printf '%s' "$1" | tr . /)
IFS=:
for d in ${QML_IMPORT_PATH:-} ${QML2_IMPORT_PATH:-} \
         ${QS_QT_QML_DIRS-/usr/lib/qt6/qml:/usr/lib64/qt6/qml:/usr/lib/x86_64-linux-gnu/qt6/qml:/usr/lib/aarch64-linux-gnu/qt6/qml}; do
    [ -n "$d" ] && [ -f "$d/$rel/qmldir" ] && exit 0
done
exit 1
