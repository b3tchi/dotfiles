#!/usr/bin/env nu
# qs-askpass.nu — SUDO_ASKPASS bridge to the carapace command dialog
# (sp049 task 7, [[ft022]], [[adr0043]]). sudo -A execs this with the prompt
# as argv[0]; it asks the dialog for the password and prints it on stdout.
#
# SECRET HANDLING: the dialog writes the answer into a private FIFO. The secret
# is never in any argv (ours, quickshell's, cat's), never in a regular file,
# never logged. The FIFO read goes through an external `timeout N cat`: the
# bytes flow over a pipe, and the wait is bounded.
#
# env: QS_ASKPASS_TIMEOUT  seconds to wait for an answer (default 120)
#      QS_ASKPASS_IPC_TIMEOUT  seconds for the ipc call (default 5)
# exit: 0 answered; 1 empty answer / timeout / no owner / ipc failure.

def die [msg: string] {
    print -e $"qs-askpass: ($msg)"
    exit 1
}

# remove ask-<pid> FIFOs whose owning askpass died without cleanup (SIGKILL).
def sweep [dir: string] {
    for f in (glob $"($dir)/ask-*") {
        let pid = ($f | path basename | str replace "ask-" "")
        if ($pid =~ '^[0-9]+$') and not ($"/proc/($pid)" | path exists) {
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
    ^rm -f $fifo
    # umask 077 so the FIFO is born 0600 (no window of wider perms)
    ^sh -c 'umask 077; exec mkfifo "$1"' sh $fifo
    ^chmod 0600 $fifo

    let ptext = ($prompt | str join " ")
    let ipct = ($env.QS_ASKPASS_IPC_TIMEOUT? | default "5")
    let r = (^timeout $ipct quickshell ipc --pid $owner call cmdline askpass $ptext $fifo | complete)
    if $r.exit_code != 0 {
        rm -f $fifo
        die $"ipc to dialog failed \(owner ($owner)\)"
    }

    let secs = ($env.QS_ASKPASS_TIMEOUT? | default "120")
    let c = (^timeout $secs cat $fifo | complete)
    rm -f $fifo
    if $c.exit_code != 0 { die "timed out waiting for answer" }
    # the dialog may terminate the line with one newline; drop exactly that
    let secret = ($c.stdout | str replace -r '\n$' '')
    if $secret == "" { die "empty answer" }
    print $secret
}
