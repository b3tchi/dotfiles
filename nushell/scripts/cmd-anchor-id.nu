# cmd-anchor-id.nu - the command id, shared by the normal shell's command
# anchors (nushell/config.nu) and the cmdline dialog's block markers
# (quickshell/cmdline/init.nu, sourced there by relative path: the cmdline
# shell may run without the user config).
#
# id = base36 of (unix ms * 2^22 + shell pid), 13 chars: the pid tells shells
# apart, the ms tell one shell's sequential commands apart. Packed, not a
# hash: lossless (pid_max <= 2^22), so ids never collide and decode back to
# pid + time. Fits int64 until 2039 (ms < 2^41).

def cmd-anchor-base36 [n: int] {
    let digits = ("0123456789abcdefghijklmnopqrstuvwxyz" | split chars)
    mut n = $n
    mut s = ""
    loop {
        $s = ($digits | get ($n mod 36)) + $s
        $n = $n // 36
        if $n == 0 { break }
    }
    $s
}

# the id for a command starting at $t
def cmd-anchor-id [t: datetime] {
    cmd-anchor-base36 (($t | into int) // 1_000_000 * 4_194_304 + $nu.pid)
}
