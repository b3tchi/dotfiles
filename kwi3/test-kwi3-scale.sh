#!/bin/sh
# kwi3-scale against a stub xrdb and a stub kwi3-restart that records the
# config a restarting kwi3 would read. No X, nothing outside a temp dir.
H="$(cd "$(dirname "$0")" && pwd)/kwi3-scale"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0
check() {
	if [ "$2" = "$3" ]; then echo "ok   - $1"; else
		echo "FAIL - $1: got '$2', want '$3'"
		fail=1
	fi
}
mkdir -p "$T/bin" "$T/cfg/kwi3" "$T/run"
echo "kwi3.set({ font: 'Iosevka 16', module: [8, 21] });" >"$T/real.js"
CFG="$T/cfg/kwi3/config.js"
ln -s "$T/real.js" "$CFG"
cat >"$T/bin/xrdb" <<'STUB'
#!/bin/sh
case $1 in
-query) cat "$T/xres" 2>/dev/null ;;
-merge) # a later line for a name replaces the earlier one
	cat "$T/xres" - 2>/dev/null | awk -F: '{ v[$1] = $0 } END { for (k in v) print v[k] }' >"$T/x.new"
	mv "$T/x.new" "$T/xres" ;;
esac
STUB
cat >"$T/bin/kwi3-restart" <<'STUB'
#!/bin/sh
cat "$XDG_CONFIG_HOME/kwi3/config.js" >"$T/seen"
exit "$(cat "$T/rc" 2>/dev/null || echo 0)"
STUB
chmod +x "$T/bin/"*
export T PATH="$T/bin:$PATH" XDG_CONFIG_HOME="$T/cfg" XDG_RUNTIME_DIR="$T/run" KWI3_RESTART="$T/bin/kwi3-restart"
export DISPLAY=:77 KWI3SOCK=/x
res() { sed -n "s/^$1: *//p" "$T/xres"; }

check "no size stored: 16" "$(sh "$H" get)" "16"
sh "$H" set 24
check "set 24: stored on the display" "$(sh "$H" get)" "24"
check "set 24: kwi3 restarted with its font and cell" "$(tail -n 1 "$T/seen")" "kwi3.set({ font: 'Iosevka 24', module: [12, 31] });"
check "set 24: on top of the real config" "$(grep -c 'Iosevka 16' "$T/seen")" "1"
check "set 24: the config link is back" "$(readlink "$CFG")" "$T/real.js"
check "set 24: new st windows" "$(res st.font)" "Iosevka Nerd Font Mono:pixelsize=24:antialias=true:autohint=true"
: >"$T/seen"
sh "$H" reload
check "reload keeps the size" "$(tail -n 1 "$T/seen")" "kwi3.set({ font: 'Iosevka 24', module: [12, 31] });"
sh "$H" set 32
check "set 32: cell" "$(tail -n 1 "$T/seen")" "kwi3.set({ font: 'Iosevka 32', module: [16, 41] });"
sh "$H" set 16
check "set 16: the real config as it is" "$(cat "$T/seen")" "$(cat "$T/real.js")"
sh "$H" set 20 2>/dev/null
check "an unknown size is refused" "$?" "2"
check "refused: size kept" "$(sh "$H" get)" "16"
echo 1 >"$T/rc"
sh "$H" set 24 2>/dev/null
check "a refused restart fails" "$?" "1"
check "refused restart: size kept" "$(sh "$H" get)" "16"
check "refused restart: the link is back" "$(readlink "$CFG")" "$T/real.js"
rm "$T/rc"
# killed half way: the temporary file is still there, next run puts it right
mv "$CFG" "$CFG.before-scale"
echo "// half way" >"$CFG"
sh "$H" reload
check "heals a leftover temporary config" "$(readlink "$CFG")" "$T/real.js"
rm "$CFG"
echo "// mine" >"$CFG"
sh "$H" set 24
check "a config that is a plain file is put back" "$(cat "$CFG")" "// mine"
exit $fail
