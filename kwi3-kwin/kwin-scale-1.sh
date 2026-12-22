#!/bin/sh
# kwin-scale-1.sh - put the kwi3-kwin session's outputs at scale 1.0, like the X11
# kwi3 session on the same screen. deploy-kwin-host.sh runs it.
#
# KWin picks a scale of its own for every output it has not seen before, from the
# panel's DPI: 1.2 for this laptop's 14" 1920x1080 eDP-1, so every font came out
# a fifth bigger than under X11. It keeps that pick in kwinoutputconfig.json, and
# sets kwinrc [Xwayland] Scale to match.
#
# Once per output: each one reset is remembered in $MARK (by connector and EDID
# hash), so a scale chosen later, on purpose, is left alone on the next run.
# KWin rewrites kwinoutputconfig.json from memory, so a running kwi3-kwin
# session is left alone too: re-run this after logging out of it.
set -eu

CFG=${XDG_CONFIG_HOME:-$HOME/.config}
OUT=$CFG/kwinoutputconfig.json
MARK=${XDG_STATE_HOME:-$HOME/.local/state}/kwi3-kwin-scale-reset

[ -f "$OUT" ] || { echo "kwin-scale-1: no $OUT yet - nothing to reset"; exit 0; }
command -v jq >/dev/null 2>&1 || { echo "kwin-scale-1: jq not found - scale left as is" >&2; exit 0; }
for _p in $(pgrep -x kwin_wayland || true); do
    if tr '\0' ' ' <"/proc/$_p/cmdline" 2>/dev/null | grep -q -- "--socket kwi3-kwin"; then
        echo "kwin-scale-1: kwi3-kwin is running - scale left as is, re-run after logging out" >&2
        exit 0
    fi
done

mkdir -p "$(dirname "$MARK")"
touch "$MARK"
done_json=$(jq -R . <"$MARK" | jq -s .)

# Keys of the outputs not reset before, and not at 1 already.
todo=$(jq -r --argjson done "$done_json" '
    .[] | select(.name == "outputs") | .data[]
    | ((.connectorName // "") + " " + (.edidHash // "")) as $k
    | select(($done | index($k)) == null)
    | $k' "$OUT")
[ -n "$todo" ] || { echo "kwin-scale-1: outputs already reset once - left as chosen"; exit 0; }

tmp=$(mktemp "$OUT.XXXXXX")
jq --argjson done "$done_json" '
    map(if .name == "outputs" then
            .data |= map(((.connectorName // "") + " " + (.edidHash // "")) as $k
                         | if ($done | index($k)) == null then .scale = 1 else . end)
        else . end)' "$OUT" >"$tmp"
cat "$tmp" >"$OUT"   # not mv: keeps the file's own mode, mktemp's is 0600
rm -f "$tmp"
printf '%s\n' "$todo" >>"$MARK"
kwriteconfig6 --file kwinrc --group Xwayland --key Scale 1
printf '%s\n' "$todo" | sed 's/^/kwin-scale-1: scale 1.0 for /'
