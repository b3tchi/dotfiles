#!/usr/bin/env bash
# test-project.sh - the Go `project` (this directory) does what the nushell
# module it replaced did (nushell/scripts/project/mod.nu at dee4f830, or
# $PROJECT_MOD_OLD): the same answers, messages and written yaml.
#
#   A. `lookup`: the same JSON and exit code on every registry shape (local,
#      remote, ssh null / "" / a number / a list, a missing name, no file, a
#      broken file, a duplicate key, an entry with no path, yaml scalars of
#      every kind).
#   B. `list`, `add`, `remove`: the same output (list as data, through
#      `list --json`) and the same projects.yaml byte for byte, including a
#      registry with odd names, paths and extra keys that every add/remove
#      rewrites. `list` with nothing registered prints the same message.
#   C. go test: the yaml writer against nu's `to yaml`, and a round trip.
#   D. the startup cd: the module's export-env against config.nu's
#      `cd (project here --path)`, through the real wm-current-workspace and
#      wm-ipc.nu with a stub kwi3 focused on a workspace.
#   F. `project workspace` against wm-current-workspace, case by case, with
#      a stub kwi3 socket (Go asks it directly, nushell through kwi3-msg).
#   E. `project go`: config.nu's def + the binary against the module's
#      `go` - messages, cd, and the tmux / tmux-start / tmux-to-workstation
#      calls - plus the one intended change: inside tmux an existing session
#      group is switched to (the module's 2>/dev/null bug never found it).
#
# Sandboxed: HOME, the yaml and every project dir are under a mktemp dir;
# PATH holds nu, the binary under test, a stub kwi3-msg and the real
# wm-current-workspace, and stub tmux tools - nothing real is reached. Exit 77
# without nu or go.
#
#   project/test-project.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
DOT=$(cd "$here/.." && pwd)
NU=$(command -v nu) || { echo "SKIP: no nu"; exit 77; }
command -v go >/dev/null 2>&1 || { echo "SKIP: no go"; exit 77; }
T=$(mktemp -d)
trap '[ -n "${KEEP:-}" ] && echo "kept $T" || rm -rf "$T"' EXIT

pass=0 fail=0
ok()  { pass=$((pass + 1)); echo "ok   - $1"; }
bad() { fail=$((fail + 1)); echo "FAIL - $1"; }

mkdir -p "$T/old" "$T/tb"
if [ -n "${PROJECT_MOD_OLD:-}" ]; then
    cp "$PROJECT_MOD_OLD" "$T/old/mod.nu"
else
    git -C "$DOT" show dee4f830:nushell/scripts/project/mod.nu >"$T/old/mod.nu" || exit 2
fi
if (cd "$here" && GOTOOLCHAIN="${GOTOOLCHAIN:-local}" CGO_ENABLED=0 go build -trimpath -o "$T/tb/project" .) 2>"$T/build.err"; then
    ok "project builds"
else
    bad "go build: $(cat "$T/build.err")"
    echo "$pass passed, $fail failed"; exit 1
fi

H="$T/home"
mkdir -p "$H/.config/project" "$H/.local/bin" "$T/p/alpha" "$T/p/beta" "$T/p/gamma" "$T/p/odd: dir # x"
ln -s "$T/p/alpha" "$T/p/link"
Y="$H/.config/project/projects.yaml"
ln -s "$NU" "$T/tb/nu"
ln -s "$DOT/nushell/actions/wm-current-workspace" "$T/tb/wm-current-workspace"
# the module `use`s ~/.local/bin/wm-ipc.nu at parse time and asks the WM
# through it; a stub kwi3 focused on $STUB_WS answers both it and
# wm-current-workspace
ln -s "$DOT/nushell/actions/wm-ipc.nu" "$H/.local/bin/wm-ipc.nu"
cat >"$T/tb/kwi3-msg" <<'EOS'
#!/bin/sh
printf '[{"id":1,"num":1,"name":"%s","focused":true,"visible":true,"urgent":false,"output":"o"}]\n' "$STUB_WS"
EOS
chmod +x "$T/tb/kwi3-msg"

nurun() {   # nurun VAR=VALUE... -- CODE: stdout, then "rc=N"
    local envs=()
    while [ "$1" != -- ]; do envs+=("$1"); shift; done
    shift
    (cd "$T" && env -i HOME="$H" PATH="$T/tb" "${envs[@]}" "$NU" -n -c "$1" 2>/dev/null)
    echo "rc=$?"
}
yaml() { if [ -n "$1" ]; then printf '%s\n' "$1" >"$Y"; else rm -f "$Y"; fi; }
OLD="use '$T/old/mod.nu' *"

# same LABEL YAML OLDCODE NEWCODE: identical stdout+rc and identical yaml
same() {
    local label=$1 y=$2 oc=$3 nc=$4 o oy n ny
    yaml "$y"; o=$(nurun -- "$OLD; $oc"); oy=$(cat "$Y" 2>/dev/null)
    yaml "$y"; n=$(nurun -- "$nc"); ny=$(cat "$Y" 2>/dev/null)
    if [ -z "$o" ] || { [ "$o" = "rc=1" ] && [ "${label%(an error)}" = "$label" ]; }; then
        bad "$label: the old module did not run ('$o') - nothing compared"
    elif [ "$o" = "$n" ] && [ "$oy" = "$ny" ]; then
        ok "$label: $(printf '%s' "$n" | tr '\n' ' ' | cut -c1-70)"
    else
        bad "$label: old '$o' / new '$n'; yaml same: $([ "$oy" = "$ny" ] && echo yes || echo no)"
        [ -n "${VERBOSE:-}" ] && { echo "--- old yaml"; echo "$oy"; echo "--- new yaml"; echo "$ny"; }
    fi
}
lookup() { same "A lookup, $1" "$2" "lookup '$3' | to json -r" "^project lookup '$3' | from json | to json -r"; }

# --- A. lookup ---------------------------------------------------------------
BASE="projects:
  alpha:
    path: $T/p/alpha
  remote:
    path: /srv/r
    ssh: myhost
  nullssh:
    path: $T/p/beta
    ssh: null
  emptyssh:
    path: $T/p/gamma
    ssh: ''"
lookup "local"            "$BASE" alpha
lookup "remote"           "$BASE" remote
lookup "ssh null"         "$BASE" nullssh
lookup "ssh empty"        "$BASE" emptyssh
lookup "not registered"   "$BASE" nope
lookup "no projects.yaml" ""      alpha
lookup "ssh a number (an error)" "projects:
  bad:
    path: /x
    ssh: 5
  alpha:
    path: $T/p/alpha" alpha
lookup "ssh a list (an error)" "projects:
  bad:
    path: /x
    ssh: [a]" bad
lookup "broken yaml (an error)" "projects: [unclosed" alpha
lookup "duplicate key (an error)" "projects:
  alpha:
    path: /x
  alpha:
    path: /y" alpha
lookup "no path"          "projects:
  nopath:
    ssh: h" nopath
lookup "projects:, empty" "projects:" alpha
lookup "projects a list (an error)" "projects: [1]" alpha
lookup "entry a string (an error)" "projects:
  s: hello" s
lookup "yaml scalars"     "projects:
  sc:
    path: /x
    hex: 0x1F
    oct: 0o17
    lead0: 017
    under: 1_000
    tilde: ~
    on: on
    yes: yes
    date: 2001-12-14
    half: .5
    exp: 1e3
    float: 1.0
    neg: -3
    inf: .inf
    nan: nan
    quoted: \"123\"
    single: 'true'
    bool: True
    list: [1, two, {k: v}]
    map: {a: 1, b: [x]}
    anchor: &a /anch
    alias: *a
    multi: |
      line one
      line two
    folded: >-
      folded
      text" sc

# --- B. list, add, remove ---------------------------------------------------
ODD="projects:
  plain:
    path: $T/p/alpha
  \"x:y\":
    path: \"$T/p/odd: dir # x\"
  \"123\":
    path: $T/p/beta
    ssh: null
    extra:
    - 1
    - two
    - k: v
    note: |-
      a
      b
  yes:
    path: \"~\"
    ssh: host"
LISTJ="^project list --json | from json | to json -r"
same "B list"                 "$BASE" "list | to json -r" "$LISTJ"
same "B list, odd registry"   "$ODD"  "list | to json -r" "$LISTJ"
same "B list, nothing registered" "projects: {}" "list" "^project list"
same "B list, no file"        ""      "list" "^project list"
same "B list, no path (an error)" "projects:
  a:
    ssh: h" "list | to json -r" "$LISTJ"
add() {   # add LABEL ARGS [YAML]
    same "B add, $1" "${3:-$BASE}" "add $2; list | to json -r" "^project add $2; $LISTJ"
}
add "local"                "delta '$T/p/beta'"
add "relative path"        "rel p/beta"
add "through a symlink"    "sym '$T/p/link'"
add "no path: the cwd"     "here"
add "remote"               "far '$T/p/gamma' --ssh prof"
add "remote, missing path" "far '/srv/x' --ssh prof"
add "existing name"        "alpha '$T/p/alpha'"
add "missing path"         "ghost '$T/p/none'"
add "to an odd registry"   "odd2 '$T/p/odd: dir # x'" "$ODD"
add "to no file"           "first '$T/p/alpha'" ""
same "B add, --ssh no path (an error)" "$BASE" "add x --ssh prof" "^project add x --ssh prof"
same "B add, --ssh empty (an error)" "$BASE" "add x '$T/p/beta' --ssh ''" "^project add x '$T/p/beta' --ssh ''"
same "B add, bad registry (an error)" "projects:
  bad:
    path: /x
    ssh: 5" "add x '$T/p/beta'" "^project add x '$T/p/beta'"
same "B remove"               "$BASE" "remove alpha; list | to json -r" "^project remove alpha; $LISTJ"
same "B remove, odd registry" "$ODD"  "remove plain; list | to json -r" "^project remove plain; $LISTJ"
same "B remove, the last"     "projects:
  only:
    path: /x" "remove only; list" "^project remove only; ^project list"
same "B remove, unknown"      "$BASE" "remove nope" "^project remove nope"

# --- C. go test --------------------------------------------------------------
if (cd "$here" && GOTOOLCHAIN="${GOTOOLCHAIN:-local}" go test ./...) >"$T/unit.log" 2>&1; then
    ok "C go test: the yaml writer matches nu's to yaml, and reads back"
else
    bad "C go test: $(tail -20 "$T/unit.log")"
fi

# --- D. the startup cd -------------------------------------------------------
NEWCD="let h = (do -i { ^project here --path } | complete | get stdout | str trim); if (\$h | is-not-empty) { cd \$h }"
cdcase() {   # cdcase LABEL VAR=VALUE...: pwd after the old export-env and after config.nu's line
    local label=$1 o n; shift
    yaml "$HERE_YAML"
    o=$(nurun "$@" -- "$OLD; pwd")
    n=$(nurun "$@" -- "$NEWCD; pwd")
    if [ "$o" = "$n" ]; then
        ok "D $label: $(printf '%s' "$o" | head -1)"
    else
        bad "D $label: old '$o' / new '$n'"
    fi
}
mkdir -p "$T/p/delta"
HERE_YAML="projects:
  alpha:
    path: $T/p/alpha
  remote:
    path: $T/p/beta
    ssh: host
  gone:
    path: $T/p/no-such-dir
  delta:
    path: $T/p/delta"
K="KWI3SOCK=/run/nowhere"
cdcase "a project workspace"            "$K" STUB_WS=alpha
cdcase "project_N names the project"    "$K" STUB_WS=delta_2
cdcase "a remote project: no cd"        "$K" STUB_WS=remote
cdcase "a missing dir: no cd"           "$K" STUB_WS=gone
cdcase "a numbered workspace: no cd"    "$K" STUB_WS=3
cdcase "not registered: no cd"          "$K" STUB_WS=other
cdcase "no WM, \$PROJECT set: no cd (wm-ipc.nu is there)" PROJECT=alpha
rm "$H/.local/bin/wm-ipc.nu"
# the old module cannot even load without wm-ipc.nu, so this one is the
# documented fallback, checked on its own: $PROJECT decides
o=$(nurun PROJECT=alpha -- "$NEWCD; pwd")
[ "$o" = "$T/p/alpha
rc=0" ] && ok "D no wm-ipc.nu: \$PROJECT decides" || bad "D no wm-ipc.nu, \$PROJECT=alpha: '$o'"
ln -s "$DOT/nushell/actions/wm-ipc.nu" "$H/.local/bin/wm-ipc.nu"   # back, for E

# --- E. project go -----------------------------------------------------------
# config.nu's own `project go` def (read out of config.nu, not restated)
# against the module's `go`. Stub tmux / tmux-start / tmux-to-workstation
# log their argv and working directory; the stub tmux refuses extra
# arguments as the real one does, which is what the module's
# `tmux list-sessions ... 2>/dev/null` ran into.
GLUE=$(awk '/^def project-names/{f=1} f{print} f&&/^}$/&&++n==1{exit}' "$DOT/nushell/config.nu")
case "$GLUE" in *'def --env "project go"'*) ok "E config.nu's project go def found" ;; *) bad "E no project go def in config.nu: '$GLUE'" ;; esac
cat >"$T/tb/tmux" <<'EOS'
#!/bin/sh
case "$1" in
list-sessions)
    [ $# -eq 3 ] || { echo "command list-sessions: too many arguments (need at most 0)" >&2; exit 1; }
    # plain sh: the sandbox PATH has no sed or awk
    printf '%s\n' "$STUB_SESSIONS" | while read -r sess group; do
        [ -n "$sess" ] || continue
        case "$3" in '#{session_group}') echo "$group" ;; *) echo "$sess $group" ;; esac
    done ;;
display-message) printf '%s\n' "$STUB_GROUP" ;;
*) echo "tmux $* @$(pwd)" >>"$STUB_LOG" ;;
esac
EOS
printf '#!/bin/sh\necho "tmux-start $* @$(pwd)" >>"$STUB_LOG"\n[ "$1" = start ] && echo "sess-$3"\nexit 0\n' >"$T/tb/tmux-start"
printf '#!/bin/sh\necho "tmux-to-workstation $* @$(pwd)" >>"$STUB_LOG"\n' >"$T/tb/tmux-to-workstation"
chmod +x "$T/tb/tmux" "$T/tb/tmux-start" "$T/tb/tmux-to-workstation"
GO_YAML="projects:
  alpha:
    path: $T/p/alpha
  remote:
    path: /srv/r
    ssh: myhost
  gone:
    path: $T/p/no-such-dir
  nopath:
    ssh: h"
gorun() {   # gorun old|new NAME VAR=VALUE...: stdout+pwd+rc, then the stub log
    local side=$1 name=$2 code; shift 2
    rm -f "$T/stub.log"; yaml "$GO_YAML"
    if [ "$side" = old ]; then code="$OLD; go '$name'; pwd"; else code="$GLUE
project go '$name'; pwd"; fi
    nurun STUB_LOG="$T/stub.log" "$@" -- "$code"
    echo "--log"; cat "$T/stub.log" 2>/dev/null
}
gocase() {   # gocase LABEL NAME VAR=VALUE...: old and new identical
    local label=$1 o n; shift
    o=$(gorun old "$@"); n=$(gorun new "$@")
    if [ "$o" = "$n" ]; then
        ok "E $label: $(printf '%s' "$n" | tr '\n' ' ' | cut -c1-90)"
    else
        bad "E $label: old '$o' / new '$n'"
    fi
}
gocase "not registered"               nope
gocase "no path (an error)"           nopath
gocase "remote: tmux-to-workstation, no cd" remote
gocase "a missing dir"                gone
gocase "outside tmux: cd, tmux-start attach in the dir" alpha
gocase "inside tmux, no group yet: start, switch" alpha TMUX=/x,1,0 STUB_SESSIONS=""
# a group that exists: the module never saw it (the 2>/dev/null bug) and
# started another session; project go switches to it
n=$(gorun new alpha TMUX=/x,1,0 STUB_SESSIONS="other other
alpha-1 alpha
alpha-2 alpha")
case "$n" in
    *"tmux switch-client -t alpha-1 @"*) [ "$(printf '%s' "$n" | grep -c tmux-start)" = 0 ] &&
        ok "E inside tmux, the group exists: switch to its first session, nothing started" ||
        bad "E inside tmux, the group exists: started a session too: '$n'" ;;
    *) bad "E inside tmux, the group exists: '$n'" ;;
esac
o=$(gorun old alpha TMUX=/x,1,0 STUB_SESSIONS="alpha-1 alpha")
case "$o" in *"tmux-start start 0 alpha"*) ok "E (the module's bug, for the record: it started another session)" ;;
    *) bad "E the module did not show the bug the fix is for: '$o'" ;; esac

# --- F. project workspace ----------------------------------------------------
# `project workspace` asks kwi3's socket itself; wm-current-workspace asks
# through wm-ipc.nu and kwi3-msg. Both must name the same workspace. A stub
# kwi3 socket answers workspace.list with the name in $T/ws (the stub
# kwi3-msg prints the same name from $STUB_WS).
python3 -u -c '
import socket, sys, json, os
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.bind(sys.argv[1]); s.listen(8)
print("ready", flush=True)
while True:
    c, _ = s.accept()
    buf = b""
    while b"\n" not in buf:
        k = c.recv(4096)
        if not k: break
        buf += k
    name = open(sys.argv[2]).read()
    ws = [{"id": 1, "num": 1, "name": "other", "focused": False}]
    if name != "-":
        ws.append({"id": 2, "num": 2, "name": name, "focused": True})
    c.sendall((json.dumps({"jsonrpc": "2.0", "id": 1, "result": ws}) + "\n").encode())
    c.close()
' "$T/kwi3.sock" "$T/ws" >"$T/kwi3.log" 2>&1 &
KPID=$!
trap 'kill $KPID 2>/dev/null; rm -rf "$T"' EXIT
for _ in $(seq 50); do grep -q ready "$T/kwi3.log" 2>/dev/null && break; sleep 0.1; done
yaml "$HERE_YAML"
wscase() {   # wscase LABEL NAME [VAR=VALUE...]: both answer the same
    local label=$1 name=$2 o n; shift 2
    printf '%s' "$name" >"$T/ws"
    o=$(cd "$T" && env -i HOME="$H" PATH="$T/tb" KWI3SOCK="$T/kwi3.sock" STUB_WS="$name" "$@" wm-current-workspace 2>/dev/null)
    n=$(cd "$T" && env -i HOME="$H" PATH="$T/tb" KWI3SOCK="$T/kwi3.sock" STUB_WS="$name" "$@" project workspace 2>/dev/null)
    if [ "$o" = "$n" ]; then ok "F workspace, $label: $n"; else bad "F workspace, $label: wm-current-workspace '$o' / project '$n'"; fi
}
wscase "a registered workspace"   alpha
wscase "project_N"                delta_7
wscase "digits"                   42
wscase "not registered"           other-thing
wscase "nothing focused"          -
wscase "inside tmux: the session group" alpha TMUX=/x,1,0 STUB_GROUP=grp
n=$(cd "$T" && env -i HOME="$H" PATH="$T/tb" KWI3SOCK="$T/no-such.sock" project workspace)
[ "$n" = local ] && ok "F workspace, a dead kwi3 socket: local, no fall back" || bad "F workspace, dead socket: '$n'"
mv "$H/.local/bin/wm-ipc.nu" "$H/.local/bin/wm-ipc.nu.away"
wscase "no wm-ipc.nu: local"      alpha
mv "$H/.local/bin/wm-ipc.nu.away" "$H/.local/bin/wm-ipc.nu"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
