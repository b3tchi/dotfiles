# cmd-anchor.nu - the command stamps, shared by the normal shell
# (nushell/config.nu) and the cmdline dialog's shell (quickshell/cmdline/
# init.nu, sourced there by relative path: it may run without the user
# config). Dark gray, aligned right, each ending one column short of the edge
# (a full row wraps onto an empty line), so the ids line up:
#   start (pre_execution): "<HH:MM:SS> <id>" after the command, on the line
#     typed (its last; a line of its own when the command leaves no room)
#   end   (pre_prompt):    "[exit <n> ]<duration> <id>" on the next prompt's
#     first row (cmd-anchor-row, called by the prompt command; "exit <n>" only
#     when the command failed)
# The cmdline dialog (quickshell Common/OutBlock.js) cuts a command's output
# out of the pane by these two stamps: after the start stamp's line, up to
# the end stamp with the same id. id: cmd-anchor-id (13 base36 chars, pid +
# unix ms). Sourcing twice adds the hooks once.

source cmd-anchor-id.nu

def cmd-anchor-width [] { try { (term size).columns } catch { 80 } }

def cmd-anchor-print [text: string] {
    print $"(ansi dark_gray)($text | fill --alignment right --width ((cmd-anchor-width) - 1))(ansi reset)"
}

# text right-aligned on the line just typed (the cursor is on the next):
# up one, write, back; a line of its own when the command leaves no room
# (its last row, wrapped, after the "❯ : " indicator)
def cmd-anchor-after [text: string] {
    let width = (cmd-anchor-width)
    let last = (commandline | lines | default [""] | last)
    let used = (4 + ($last | str length -g)) mod $width
    let n = ($text | str length -g)
    if $used + 3 + $n > $width { cmd-anchor-print $text; return }
    print -n $"(ansi -e 's')(ansi -e '1A')(ansi -e $'($width - $n)G')(ansi dark_gray)($text)(ansi reset)(ansi -e 'u')"
}

# The prompt p with the last command's end stamp on its first row, padded to
# one column short of the edge; p as it is when there is no stamp (a new
# window's first prompt stays short: the window manager resizing it leaves
# no wrapped tail), or on a line of its own above an empty or too full p.
def cmd-anchor-row [p: string] {
    let stamp = ($env.CMD_END? | default "")
    let width = (cmd-anchor-width)
    if ($stamp | is-empty) or $width < 2 { return $p }
    let line = $"('' | fill --width ([0 ($width - 1 - ($stamp | str length -g))] | math max))(ansi dark_gray)($stamp)(ansi reset)"
    let rows = ($p | split row "\n")
    let i = ($rows | enumerate | where {|r| ($r.item | ansi strip | str trim | is-not-empty) } | get 0?.index | default (-1))
    if $i < 0 { return $"($p)($line)\n" }
    let row = ($rows | get $i)
    let pad = $width - 1 - ($row | ansi strip | str length -g) - ($stamp | str length -g)
    if $pad < 1 { return $"($line)\n($p)" }
    $rows | update $i $"($row)('' | fill --width $pad)(ansi dark_gray)($stamp)(ansi reset)" | str join "\n"
}

# The guard holds this shell's pid: $env is exported, so a nu started from
# this one inherits the variable but not the hooks, and must add its own.
if ($env.CMD_ANCHOR_HOOKS? | default "") != ($nu.pid | into string) {
    $env.CMD_ANCHOR_HOOKS = ($nu.pid | into string)
    $env.CMD_ID = ""
    $env.CMD_START = null
    $env.CMD_END = ""   # the last command's end stamp, for the prompt's first row
    $env.config.hooks.pre_execution = (
        $env.config.hooks.pre_execution? | default [] | if ($in | describe) =~ '^list' { $in } else { [$in] }
        | append {||
            if ((commandline) | str trim | is-empty) { return }
            let now = (date now)
            $env.CMD_START = $now
            $env.CMD_ID = (cmd-anchor-id $now)
            cmd-anchor-after $"($now | format date '%H:%M:%S') ($env.CMD_ID)"
        }
    )
    $env.config.hooks.pre_prompt = (
        $env.config.hooks.pre_prompt? | default [] | if ($in | describe) =~ '^list' { $in } else { [$in] }
        | append {||
            let code = $env.LAST_EXIT_CODE
            if ($env.CMD_START == null) { $env.CMD_END = ""; return }   # (an empty line: no stamp)
            let took = ((date now) - $env.CMD_START)
            $env.CMD_START = null
            # whole ms: "12ms", "1sec 234ms", "1min 15sec"
            let exit = if $code != 0 { $"exit ($code) " } else { "" }
            $env.CMD_END = $"($exit)($took // 1ms * 1ms | into string) ($env.CMD_ID)"
        }
    )
}
