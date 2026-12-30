#!/usr/bin/env bash
# test-hwctl.sh - hwctl's idle chain steppers (screen off, lock, suspend), brightness steps, rotation on
# both backends (xrandr under X11, kscreen-doctor under Wayland), and what
# `hwctl show` reports for them. The device tools it calls are stubbed away. Usage: hotkeyd/test-hwctl.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
H="$here/hwctl"
pass=0 fail=0
# the session this runs in may set them
unset HWCTL_SCALES KWI3SOCK
check() {
    if [ "$2" = "$3" ]; then
        pass=$((pass + 1)); echo "ok   - $1"
    else
        fail=$((fail + 1)); echo "FAIL - $1: got '$2', wanted '$3'"
    fi
}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
unset WAYLAND_DISPLAY
for c in pactl kscreen-doctor rfkill systemctl xrandr; do
    printf '#!/bin/sh\nexit 1\n' >"$T/bin/$c"
    chmod +x "$T/bin/$c"
done
export PATH="$T/bin:$PATH" XDG_CONFIG_HOME="$T/cfg"
# hwctl's runtime files (selected, changed, the output cache) stay in $T
export XDG_RUNTIME_DIR="$T/run"
mkdir -p "$XDG_RUNTIME_DIR"
CONF="$T/cfg/spacewar/autosuspend"
field() { sh "$H" show | tr ' ' '\n' | sed -n "s/^$1=//p"; }
step() { sh "$H" autosuspend "$1"; field autosuspend; }
# every step and select leaves the one KEY=VALUE it changed, in show's
# format, in $XDG_RUNTIME_DIR/hwctl-changed for the controls panel
chg() { check "changed: $1 as show prints it" "$(cat "$XDG_RUNTIME_DIR/hwctl-changed" 2>/dev/null)" "$1=$(field "$1")"; }

check "no setting: shows the default" "$(field autosuspend)" "+1min"
[ -e "$CONF" ] && check "show writes nothing" yes no || check "show writes nothing" no no
check "+ from the default" "$(step +)" "+10min"
chg autosuspend
check "the setting is stored" "$(cat "$CONF")" "10min"
check "+ steps up" "$(step +)" "+1hr"
check "+ steps to off" "$(step +)" "off"
check "+ wraps to with the stage before" "$(step +)" "+0s"
check "+ from 0s" "$(step +)" "+30s"
check "+ from 30s" "$(step +)" "+1min"
check "- steps down" "$(step -)" "+30s"
check "- down to 0s" "$(step -)" "+0s"
check "- wraps to off" "$(step -)" "off"
check "- from off" "$(step -)" "+1hr"
check "- again" "$(step -)" "+10min"
echo garbage >"$CONF"
check "garbage setting: shows the default" "$(field autosuspend)" "+1min"
check "garbage setting: + steps from the default" "$(step +)" "+10min"

# screen off: idle time, no +; lock: after screen off, default off.
sstep() { sh "$H" screenoff "$1"; field screenoff; }
check "screenoff: default" "$(field screenoff)" "1min"
check "screenoff: + steps" "$(sstep +)" "2min"
check "screenoff: stored bare" "$(cat "$T/cfg/spacewar/screenoff")" "2min"
check "screenoff: + to 5min" "$(sstep +)" "5min"
check "screenoff: + to 1hr" "$(sstep +)" "1hr"
check "screenoff: + to off" "$(sstep +)" "off"
check "screenoff: + wraps" "$(sstep +)" "30s"
check "screenoff: - wraps" "$(sstep -)" "off"
lstep() { sh "$H" autolock "$1"; field autolock; }
check "autolock: default off" "$(field autolock)" "off"
check "autolock: + wraps to with screen off" "$(lstep +)" "+0s"
check "autolock: + steps" "$(lstep +)" "+30s"
check "autolock: + to 1min" "$(lstep +)" "+1min"
check "autolock: + to 5min" "$(lstep +)" "+5min"
check "autolock: + to off" "$(lstep +)" "off"
check "autolock: - from off" "$(lstep -)" "+5min"
echo 10min >"$T/cfg/spacewar/autolock"
check "autolock: a step it lacks reads as off" "$(field autolock)" "off"
check "autorotate still reported" "$(field autorotate)" "off"
sh "$H" nosuch + 2>/dev/null
check "unknown control: exit 2" "$?" "2"
sh "$H" autosuspend 2>/dev/null
check "no direction: exit 2" "$?" "2"

# --- brightness: round 10 % steps, whatever the device's scale. This scale is the
# phone's kind: 5 % of it, truncated, is what used to read as a 4 % floor.
BL="$T/backlight/panel"
mkdir -p "$BL"
export HWCTL_BACKLIGHT="$T/backlight"
bl() { echo "$1" >"$BL/max_brightness"; echo "$2" >"$BL/brightness"; }
bstep() { sh "$H" brightness "$1"; field brightness; }

bl 4095 2048
check "show: rounds to the nearest percent" "$(field brightness)" "50%"
check "+ from 50%" "$(bstep +)" "60%"
chg brightness
check "+ again" "$(bstep +)" "70%"
check "- steps down" "$(bstep -)" "60%"
bl 4095 1433
check "between steps: + goes to the next round one" "$(bstep +)" "40%"
bl 4095 1433
check "between steps: - goes to the previous round one" "$(bstep -)" "30%"
bl 4095 820
check "down to the floor" "$(bstep -)" "10%"
check "the floor holds" "$(bstep -)" "10%"
check "stored value is a real 10%" "$(cat "$BL/brightness")" "410"
bl 4095 40
check "below the floor: - comes up to it" "$(bstep -)" "10%"
bl 4095 40
check "below the floor: + comes up to it" "$(bstep +)" "10%"
bl 4095 3890
check "+ up to the top" "$(bstep +)" "100%"
check "the top holds" "$(bstep +)" "100%"
check "stored value is the device's max" "$(cat "$BL/brightness")" "4095"
bl 255 128
check "a small scale: + from 50%" "$(bstep +)" "60%"
check "a small scale: stored" "$(cat "$BL/brightness")" "153"

# --- rotation under X11: xrandr, on the primary output. The stub keeps each
# output's rotation in a file ($XR/<output>, empty = normal) and logs every set.
XR="$T/xrandr"
mkdir -p "$XR"
: >"$XR/eDP-1"
: >"$XR/HDMI-1"
PRIMARY=" primary"
cat >"$T/bin/xrandr" <<'STUB'
#!/bin/sh
d=$HWCTL_TEST_XR
if [ "$1" = --query ]; then
    [ -e "$d/none" ] && { echo "Screen 0: minimum 8 x 8"; exit 0; }
    p=$(cat "$d/primary" 2>/dev/null)
    echo "Screen 0: minimum 8 x 8, current 3840 x 1080, maximum 32767 x 32767"
    echo "eDP-1 connected 1920x1080+1920+0 $(cat "$d/eDP-1") (normal left inverted right x axis y axis) 344mm x 194mm"
    echo "HDMI-1 connected$p 1920x1080+0+0 $(cat "$d/HDMI-1") (normal left inverted right x axis y axis) 527mm x 296mm"
    echo "DP-1 disconnected (normal left inverted right x axis y axis)"
    exit 0
fi
[ "$1" = --output ] && [ "$3" = --rotate ] || exit 1
echo "$2 $4" >>"$d/log"
if [ "$4" = normal ]; then : >"$d/$2"; else echo "$4" >"$d/$2"; fi
STUB
chmod +x "$T/bin/xrandr"
export HWCTL_TEST_XR="$XR"
echo "$PRIMARY" >"$XR/primary"
rstep() { sh "$H" rotation "$1"; field rotation; }

check "x11 show: unrotated reads normal" "$(field rotation)" "normal"
check "x11 + rotates clockwise" "$(rstep +)" "right"
check "x11 the primary output is the one rotated" "$(tail -n 1 "$XR/log")" "HDMI-1 right"
check "x11 the other output is untouched" "$(cat "$XR/eDP-1")" ""
check "x11 + again" "$(rstep +)" "inverted"
check "x11 + again" "$(rstep +)" "left"
check "x11 + wraps to normal" "$(rstep +)" "normal"
check "x11 - rotates counter-clockwise" "$(rstep -)" "left"
check "x11 - again" "$(rstep -)" "inverted"
check "x11 - again" "$(rstep -)" "right"
check "x11 - back to normal" "$(rstep -)" "normal"
: >"$XR/primary"
sh "$H" rotation +
check "x11 no primary: the first active output" "$(tail -n 1 "$XR/log")" "eDP-1 right"
: >"$XR/none"
check "x11 no active output: show reads -" "$(field rotation)" "-"
sh "$H" rotation + 2>/dev/null
check "x11 no active output: rotation fails" "$?" "1"

# --- rotation under Wayland: kscreen-doctor (1 none, 2 left, 4 inverted,
# 8 right) on the first ENABLED output, and xrandr is never asked.
KS="$T/kscreen"
mkdir -p "$KS"
echo 1 >"$KS/rot"
echo 1.5 >"$KS/scale"
cat >"$T/bin/kscreen-doctor" <<'STUB'
#!/bin/sh
d=$HWCTL_TEST_KS
if [ "$1" = -j ]; then
    echo '{"outputs":[{"name":"DSI-1","enabled":false,"rotation":1},{"name":"DSI-2","enabled":true,"rotation":'"$(cat "$d/rot")"',"scale":'"$(cat "$d/scale")"'}]}'
    exit 0
fi
echo "$1" >>"$d/log"
case "$1" in
*.scale.*) echo "${1##*.scale.}" >"$d/scale"; exit 0 ;;
esac
case "$1" in
*.none) echo 1 ;; *.left) echo 2 ;; *.inverted) echo 4 ;; *.right) echo 8 ;;
esac >"$d/rot"
STUB
chmod +x "$T/bin/kscreen-doctor"
printf '#!/bin/sh\necho called >>"$HWCTL_TEST_KS/xrandr-called"\nexit 1\n' >"$T/bin/xrandr"
export HWCTL_TEST_KS="$KS"
if command -v jq >/dev/null 2>&1; then
    export WAYLAND_DISPLAY=wayland-test
    check "wayland show: none reads normal" "$(field rotation)" "normal"
    check "wayland + rotates clockwise" "$(rstep +)" "right"
    chg rotation
    check "wayland: the enabled output, kscreen's verb" "$(tail -n 1 "$KS/log")" "output.DSI-2.rotation.right"
    check "wayland - back" "$(rstep -)" "normal"
    check "wayland: normal is kscreen's none" "$(tail -n 1 "$KS/log")" "output.DSI-2.rotation.none"
    check "wayland: xrandr never asked" "$([ -e "$KS/xrandr-called" ] && echo yes || echo no)" "no"

    # --- scale (font size): 1.5 and 2, so the kwi3 module (8x20) stays
    # whole device pixels
    sstep() { sh "$H" scale "$1"; field scale; }
    check "wayland show: scale" "$(field scale)" "1.5"
    check "scale + toggles to 2" "$(sstep +)" "2"
    chg scale
    check "scale: the enabled output, kscreen's verb" "$(tail -n 1 "$KS/log")" "output.DSI-2.scale.2"
    check "scale + toggles back to 1.5" "$(sstep +)" "1.5"
    check "scale - toggles too" "$(sstep -)" "2"
    check "scale - and back" "$(sstep -)" "1.5"
    echo 1.6 >"$KS/scale"
    check "off-grid 1.6 toggles to 2" "$(sstep +)" "2"
    echo 2.5 >"$KS/scale"
    check "off-grid 2.5 toggles to 1.5" "$(sstep -)" "1.5"
    # HWCTL_SCALES picks the pair: the laptop's kwi3-kwin session sets "1 1.5".
    # Read live: these change the stub's scale behind show's cache.
    export HWCTL_OUT_TTL=0
    echo 1 >"$KS/scale"
    check "HWCTL_SCALES 1 1.5: show 1" "$(field scale)" "1"
    check "HWCTL_SCALES 1 1.5: + to 1.5" "$(HWCTL_SCALES='1 1.5' sstep +)" "1.5"
    check "HWCTL_SCALES 1 1.5: kscreen's verb" "$(tail -n 1 "$KS/log")" "output.DSI-2.scale.1.5"
    check "HWCTL_SCALES 1 1.5: + back to 1" "$(HWCTL_SCALES='1 1.5' sstep +)" "1"
    check "HWCTL_SCALES 1 1.5: kscreen's verb, whole" "$(tail -n 1 "$KS/log")" "output.DSI-2.scale.1"
    check "HWCTL_SCALES 1 1.5: - toggles too" "$(HWCTL_SCALES='1 1.5' sstep -)" "1.5"
    echo 1.2 >"$KS/scale"
    check "HWCTL_SCALES 1 1.5: KWin's own 1.2 goes to 1.5" "$(HWCTL_SCALES='1 1.5' sstep +)" "1.5"
    echo 2 >"$KS/scale"
    check "HWCTL_SCALES 1 1.5: off-grid 2 goes to 1" "$(HWCTL_SCALES='1 1.5' sstep +)" "1"
    echo 2 >"$KS/scale"
    check "HWCTL_SCALES 1.25 2: decimals with two places" "$(HWCTL_SCALES='1.25 2' sstep +)" "1.25"
    echo 1.5 >"$KS/scale"
    check "HWCTL_SCALES junk: the default pair" "$(HWCTL_SCALES='big' sstep +)" "2"
    echo 1.5 >"$KS/scale"
    unset HWCTL_OUT_TTL
    # show caches rotation and scale (HWCTL_OUT_TTL, default 10 s): a change
    # made elsewhere waits for the cache, hwctl's own steps do not
    field rotation >/dev/null
    echo 8 >"$KS/rot"
    check "cache: show keeps the cached rotation" "$(field rotation)" "normal"
    check "cache: HWCTL_OUT_TTL=0 reads live" "$(HWCTL_OUT_TTL=0 field rotation)" "right"
    echo 1 >"$KS/rot"
    field rotation >/dev/null
    check "cache: a rotation step drops it" "$(rstep +)" "right"
    check "cache: a scale step drops it" "$(sstep +)" "2"
    sh "$H" scale + >/dev/null
    echo 1 >"$KS/rot"
    unset WAYLAND_DISPLAY
    sh "$H" scale + 2>/dev/null
    check "x11: scale fails" "$?" "1"
    check "x11 show: scale reads -" "$(field scale)" "-"
else
    echo "skip - wayland rotation: no jq on PATH"
fi

# --- scale on an X11 kwi3 session: kwi3-scale's three font sizes, wrapping
cat >"$T/bin/kwi3-scale" <<'STUB'
#!/bin/sh
f=$HWCTL_TEST_XR/fontsize
case $1 in get) cat "$f" 2>/dev/null || echo 16 ;; set) echo "$2" >"$f" ;; esac
STUB
chmod +x "$T/bin/kwi3-scale"
export KWI3SOCK=/x HWCTL_KWI3_SCALE="$T/bin/kwi3-scale"
xscale() { sh "$H" scale "$1"; field scale; }
check "x11 kwi3 show: scale is the font size" "$(field scale)" "16px"
check "x11 kwi3: + 16 to 24" "$(xscale +)" "24px"
chg scale
check "x11 kwi3: + 24 to 32" "$(xscale +)" "32px"
check "x11 kwi3: + wraps to 16" "$(xscale +)" "16px"
check "x11 kwi3: - wraps to 32" "$(xscale -)" "32px"
check "x11 kwi3: - 32 to 24" "$(xscale -)" "24px"
unset KWI3SOCK HWCTL_KWI3_SCALE

# select / selected: the control the controls layer's volume keys step.
export XDG_RUNTIME_DIR="$T/run"
mkdir -p "$XDG_RUNTIME_DIR"
check "nothing selected: show says volume" "$(field selected)" "volume"
sh "$H" select autosuspend
check "select autosuspend: show says it" "$(field selected)" "autosuspend"
chg selected
echo 1min >"$CONF"
sh "$H" selected +
check "selected + steps the picked control" "$(field autosuspend)" "+10min"
sh "$H" selected +
check "a repeat under 0.5 s is skipped for a non-stepper" "$(field autosuspend)" "+10min"
sh "$H" select bogus 2>/dev/null
check "select of an unknown control fails" "$?" "2"
check "...and keeps the previous pick" "$(field selected)" "autosuspend"
echo bogus >"$XDG_RUNTIME_DIR/hwctl-selected"
check "a bad stored pick reads as volume" "$(field selected)" "volume"

# --- torch: the flash LED's brightness, 0 or its max; - when there is none
export HWCTL_LEDS="$T/leds"
mkdir -p "$HWCTL_LEDS"
check "no flash LED: torch reads -" "$(field torch)" "-"
sh "$H" torch + 2>/dev/null
check "no flash LED: torch fails" "$?" "1"
TL="$HWCTL_LEDS/white:flash"
mkdir -p "$TL" "$HWCTL_LEDS/red:recording"
echo 255 >"$TL/max_brightness"; echo 0 >"$TL/brightness"
echo 0 >"$HWCTL_LEDS/red:recording/brightness"
tstep() { sh "$H" torch "$1"; field torch; }
check "torch off" "$(field torch)" "off"
check "torch + to low" "$(tstep +)" "low"
chg torch
check "torch low is the dimmest, 1" "$(cat "$TL/brightness")" "1"
check "torch + to high" "$(tstep +)" "high"
check "torch high is the LED's max" "$(cat "$TL/brightness")" "255"
check "torch + wraps to off" "$(tstep +)" "off"
check "torch - from off wraps to high" "$(tstep -)" "high"
check "torch - steps down to low" "$(tstep -)" "low"
check "torch - to off" "$(tstep -)" "off"
check "torch leaves other LEDs alone" "$(cat "$HWCTL_LEDS/red:recording/brightness")" "0"
echo 100 >"$TL/brightness"
check "torch level set elsewhere reads low" "$(field torch)" "low"
check "torch + from it goes to high" "$(tstep +)" "high"
echo 0 >"$TL/brightness"
mkdir -p "$T/cfg/hwctl"
echo "25 50 75 100" >"$T/cfg/hwctl/torch-levels"
check "levels file: + to 25%" "$(tstep +)" "25%"
check "levels file: 25% is a quarter of max" "$(cat "$TL/brightness")" "64"
check "levels file: + to 50%" "$(tstep +)" "50%"
check "levels file: - back to 25%" "$(tstep -)" "25%"
check "levels file: - to off" "$(tstep -)" "off"
check "levels file: - from off to the brightest" "$(tstep -)" "100%"
check "levels file: + past the brightest wraps to off" "$(tstep +)" "off"
echo "max 1 min" >"$T/cfg/hwctl/torch-levels"
check "levels file: unsorted, sorted dim to bright" "$(tstep +)" "low"
check "levels file: 1% of 255 rounds to 3" "$(tstep +)" "1%"
check "levels file: then max" "$(tstep +)" "high"
echo "0 200 junk" >"$T/cfg/hwctl/torch-levels"
check "levels file: nothing usable falls back to min max" "$(tstep +)" "off"
check "levels file: fallback + to low" "$(tstep +)" "low"
rm "$T/cfg/hwctl/torch-levels"

# mute: a toggle on the default sink, shared with the bar's volume tap
check "mute: pactl failing shows -" "$(field mute)" "-"
cat >"$T/bin/pactl" <<EOS
#!/bin/sh
f="$T/muted"
case "\$1" in
get-sink-mute) [ -e "\$f" ] && echo "Mute: yes" || echo "Mute: no" ;;
set-sink-mute) [ -e "\$f" ] && rm "\$f" || : >"\$f" ;;
*) exit 1 ;;
esac
EOS
check "mute: unmuted shows off" "$(field mute)" "off"
sh "$H" mute +
check "mute: + mutes" "$(field mute)" "on"
chg mute
rm -f "$T/muted"                     # the bar's tap unmuted it meanwhile
check "mute: an unmute from elsewhere shows off" "$(field mute)" "off"
: >"$T/muted"                        # the bar's tap muted it
sh "$H" mute -
check "mute: - unmutes what the bar muted" "$(field mute)" "off"
chg mute
printf '#!/bin/sh\nexit 1\n' >"$T/bin/pactl"

echo
echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
