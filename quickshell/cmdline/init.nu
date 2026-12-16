# init.nu — sourced by the nushell inside the `cmdline` tmux session only
# (`nu -e 'source .../init.nu'`, started by qs-cmdline.sh session; sp049 task 6,
# [[ft021]] / [[ft022]]). Not part of the user's normal nushell config.
#
# QS_CMDLINE=1 marks this session. sudo is routed through qs-askpass.nu (the
# askpass bridge, task 7) so a password prompt opens in the dialog instead of
# on a tty the dialog cannot type into.
$env.QS_CMDLINE = "1"
$env.SUDO_ASKPASS = ($env.HOME | path join ".dotfiles" "quickshell" "cmdline" "qs-askpass.nu")
alias sudo = ^sudo -A

# ── command stamps (the dialog's output blocks) ──
# The dialog shows ONLY the last command's output, cut out of the tmux capture
# by the command stamps any shell here has (nushell/scripts/cmd-anchor.nu):
# after the line ending in the start stamp "<HH:MM:SS> <id>", up to the line
# ending in the end stamp "[exit <n> ]<duration> <id>" with the same id
# (Common/OutBlock.js). Sourced here as well: this shell may run without the
# user config (sourcing twice adds the hooks once). Without the user's
# prompt, a bare one carrying the end stamp.
source ../../nushell/scripts/cmd-anchor.nu
# (CMD_ANCHOR_PROMPT is the pid of the shell whose prompt has the stamp; an
# inherited value from a parent nu does not count)
if ($env.CMD_ANCHOR_PROMPT? | default "") != ($nu.pid | into string) {
    $env.PROMPT_COMMAND = {|| cmd-anchor-row "" }
    $env.PROMPT_COMMAND_RIGHT = {|| "" }
    $env.PROMPT_INDICATOR = "❯ : "
    $env.PROMPT_INDICATOR_VI_INSERT = "❯ : "
    $env.PROMPT_INDICATOR_VI_NORMAL = "❮ : "
}

# ── finished job notification (sp051 task 2) ──
# A command moved to a job-N window (qs-cmdline.sh background) reports when it
# ends: notify-send "cmdline: <cmd>" "<done|exit N>\n<last 3 output lines>".
# Commands finishing in cmdline:0.0 never notify. argv only, no shell string.
# Once per job: the window is then renamed job-N-done, so commands typed there
# later (attached terminal) stay silent.
# Runs after the end stamp is set (cmd-anchor.nu's hook comes first); the
# prompt with it is not drawn yet, so the block runs to the end of the pane.
def --env qs-notify [code: int] {
    let cmd = ($env.QS_CMD? | default "")
    $env.QS_CMD = ""    # once per command (an empty Enter repeats pre_prompt)
    if ($cmd | is-empty) or ($env.TMUX? | is-empty) or ($env.TMUX_PANE? | is-empty) { return }
    if (which notify-send | is-empty) { return }
    let window = (^tmux display -p -t $env.TMUX_PANE '#W' | str trim)
    if not ($window | str starts-with "job-") or ($window | str ends-with "-done") { return }
    let lines = (^tmux capture-pane -p -J -S -500 -t $env.TMUX_PANE | lines)
    # this block: after the line ending in its start stamp
    let id = ($env.CMD_ID? | default "")
    let from = ($lines | enumerate | where {|r| ($id | is-not-empty) and ($r.item | str trim --right | str ends-with $" ($id)") } | get index | if ($in | is-empty) { 0 } else { ($in | last) + 1 })
    let tail = ($lines | skip $from | each {|l| $l | ansi strip | str trim --right } | where {|l| $l | is-not-empty } | last 3)
    # nu reports death by signal N as -N; show the shell's 128+N (Ctrl+C = 130)
    let head = if $code == 0 { "done" } else { $"exit (if $code < 0 { 128 - $code } else { $code })" }
    # notify-send unescapes the body (g_strcompress): keep backslashes literal
    let body = ([$head] | append $tail | str join "\n" | str replace --all '\' '\\')
    # no markup escaping: ft010, the only server here, shows the text as plain
    # and escapes it again, so entities would appear literally
    ^notify-send $"cmdline: ($cmd)" $body | complete | ignore
    ^tmux rename-window -t $env.TMUX_PANE $"($window)-done" | complete | ignore
}
$env.QS_CMD = ""
$env.config.hooks.pre_execution = ($env.config.hooks.pre_execution | append {|| $env.QS_CMD = (commandline) })
$env.config.hooks.pre_prompt = ($env.config.hooks.pre_prompt | append {|| qs-notify $env.LAST_EXIT_CODE })

# The prompt is the user config's (starship, the command stamps on the
# typed line and the prompt row): `tmux attach` looks like any other shell.
# The dialog never shows it (only the block between the markers).
