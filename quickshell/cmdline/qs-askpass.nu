#!/usr/bin/env nu
# qs-askpass.nu — SUDO_ASKPASS bridge to the carapace command dialog
# (sp049 task 7, [[ft022]], [[adr0043]]). sudo -A execs this with the prompt
# as argv[0]; it asks the dialog for the password and prints it on stdout.
#
# SECRET HANDLING: the dialog writes the answer into a private FIFO. The secret
# is never in any argv (ours, quickshell's, cat's), never in a regular file,
# never logged. The FIFO read goes through an external `timeout N cat`: the
# bytes flow over a pipe (cat -> sh child stdout -> us), and the wait is bounded.
#
# CLEANUP: the FIFO's whole life (mkfifo, ipc call, bounded read) runs in a sh
# child (BRIDGE below) that owns removal: an EXIT trap removes the FIFO and
# kills its own background child; HUP/INT/TERM exit through that trap; a
# watchdog TERMs the sh child within ~0.2 s once this nu process is gone (TERM,
# HUP, KILL), so no reader outlives us. Waits are `cmd & wait` so traps fire
# immediately instead of after the foreground command returns.
#
# env: QS_ASKPASS_TIMEOUT      seconds to wait for an answer (default 120)
#      QS_ASKPASS_IPC_TIMEOUT  seconds for the ipc call (default 4, so a hung
#                              ipc fails within the 5 s bound incl. startup)
# exit: 0 answered; 1 empty answer / timeout / no owner / ipc failure.

const BRIDGE = '
fifo=$1; secs=$2; ipct=$3; owner=$4; ptext=$5; parent=$PPID
cp=; wd=
cleanup() {
    [ -n "$wd" ] && kill "$wd" 2>/dev/null
    [ -n "$cp" ] && kill "$cp" 2>/dev/null
    rm -f "$fifo"
}
trap cleanup EXIT
trap "exit 129" HUP INT TERM
( while kill -0 "$parent" 2>/dev/null; do sleep 0.2; done; kill -TERM $$ ) \
    </dev/null >/dev/null 2>&1 &
wd=$!
rm -f "$fifo"
( umask 077; mkfifo "$fifo" ) || exit 2
chmod 0600 "$fifo"
timeout "$ipct" quickshell ipc --pid "$owner" call cmdline askpass "$ptext" "$fifo" \
    </dev/null >/dev/null 2>&1 &
cp=$!
wait "$cp" || { cp=; exit 3; }
timeout "$secs" cat "$fifo" &
cp=$!
wait "$cp"; rc=$?; cp=
[ "$rc" = 0 ] || exit 4
'

def die [msg: string] {
    print -e $"qs-askpass: ($msg)"
    exit 1
}

# remove ask-<pid> FIFOs whose owning askpass is gone (only SIGKILL of both nu
# and its sh child can leave one). FIFOs only: `ls` does not follow symlinks,
# so a symlink reports type symlink and is skipped; regular files are skipped.
def sweep [dir: string] {
    for f in (ls -a $dir | where type == pipe | get name) {
        let pid = ($f | path basename | str replace "ask-" "")
        if ($f | path basename | str starts-with "ask-") and ($pid =~ '^[0-9]+$') and not ($"/proc/($pid)" | path exists) {
            rm -f $f
        }
    }
}

def main [...prompt: string] {
    let xdg = ($env.XDG_RUNTIME_DIR? | default "")
    if $xdg == "" { die "XDG_RUNTIME_DIR not set" }
    let dir = ($xdg | path join "qs-cmdline")
    let ownerf = ($dir | path join "owner")
    if not ($ownerf | path exists) { die "no dialog owner (open the cmdline dialog first)" }
    let owner = (open --raw $ownerf | str trim)
    if not ($owner =~ '^[0-9]+$') { die "bad owner file" }

    ^chmod 0700 $dir
    sweep $dir

    let fifo = ($dir | path join $"ask-($nu.pid)")
    let ptext = ($prompt | str join " ")
    let ipct = ($env.QS_ASKPASS_IPC_TIMEOUT? | default "4")
    let secs = ($env.QS_ASKPASS_TIMEOUT? | default "120")
    let c = (^sh -c $BRIDGE sh $fifo $secs $ipct $owner $ptext | complete)
    match $c.exit_code {
        0 => {}
        2 => { die "cannot create fifo" }
        3 => { die $"ipc to dialog failed \(owner ($owner)\)" }
        4 => { die "timed out waiting for answer" }
        _ => { die "interrupted" }
    }
    # the dialog may terminate the line with one newline; drop exactly that
    let secret = ($c.stdout | str replace -r '\n$' '')
    if $secret == "" { exit 1 }     # cancelled: fail silently (user 2026-12-12)
    print $secret
}
