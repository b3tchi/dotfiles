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

# ── output boundary markers (dotfiles-nb9s.11, sp049) ──
# The dialog shows ONLY the last command's output. The hooks print one marker
# line before a command's output and one after it; Common/OutBlock.js cuts the
# tmux capture between them. U+F8FF (private use) is the marker prefix: tmux
# capture-pane strips control chars (\u{1e} does not survive), but keeps this.
#   <U+F8FF>QSB <id>        pre_execution: after the typed line is echoed, before output
#                           (id = cmd-anchor-id from nushell/config.nu: 13 base36
#                           chars, pid + unix ms; also kept in $env.QS_BLOCK)
#   <U+F8FF>QSE <id> <exit> <ms>
#                           pre_prompt: command finished (also after Ctrl+C); id is the
#                           last QSB's, so a program printing a fake QSE line cannot
#                           end the block (OutBlock.js pairs by id). "0" before any command.
#                           ms = how long it ran ($env.CMD_DURATION_MS), shown by the dialog.
# `tmux attach -t cmdline` shows the marker lines as a stray glyph + text;
# that is accepted.
source ../../nushell/scripts/cmd-anchor-id.nu
let qs_mark = (char -u f8ff)
$env.QS_MARK = $qs_mark
$env.QS_BLOCK = "0"
$env.config.hooks.pre_execution = (
    ($env.config.hooks.pre_execution? | default [] | if ($in | describe) =~ '^list' { $in } else { [$in] })
    | append {|| $env.QS_BLOCK = (cmd-anchor-id (date now)); print $"($env.QS_MARK)QSB ($env.QS_BLOCK)" }
)
$env.config.hooks.pre_prompt = (
    ($env.config.hooks.pre_prompt? | default [] | if ($in | describe) =~ '^list' { $in } else { [$in] })
    | append {|| print $"($env.QS_MARK)QSE ($env.QS_BLOCK) ($env.LAST_EXIT_CODE) ($env.CMD_DURATION_MS? | default '0')" }
)

# ── finished job notification (sp051 task 2) ──
# A command moved to a job-N window (qs-cmdline.sh background) reports when it
# ends: notify-send "cmdline: <cmd>" "<done|exit N>\n<last 3 output lines>".
# Commands finishing in cmdline:0.0 never notify. argv only, no shell string.
# Once per job: the window is then renamed job-N-done, so commands typed there
# later (attached terminal) stay silent.
# Runs after the QSE hook above, so the block in the pane is closed.
def --env qs-notify [code: int] {
    let cmd = ($env.QS_CMD? | default "")
    $env.QS_CMD = ""    # once per command (an empty Enter repeats pre_prompt)
    if ($cmd | is-empty) or ($env.TMUX? | is-empty) or ($env.TMUX_PANE? | is-empty) { return }
    if (which notify-send | is-empty) { return }
    let window = (^tmux display -p -t $env.TMUX_PANE '#W' | str trim)
    if not ($window | str starts-with "job-") or ($window | str ends-with "-done") { return }
    let lines = (^tmux capture-pane -p -J -S -500 -t $env.TMUX_PANE | lines)
    # this block: after its QSB line, up to its QSE (output without a final
    # newline shares that line)
    let qsb = $"($env.QS_MARK)QSB ($env.QS_BLOCK)"
    let qse = $"($env.QS_MARK)QSE ($env.QS_BLOCK) "
    let from = ($lines | enumerate | where item =~ $qsb | get index | if ($in | is-empty) { 0 } else { ($in | last) + 1 })
    let rest = ($lines | skip $from)
    let to = ($rest | enumerate | where {|r| $r.item | str contains $qse } | get index)
    let block = if ($to | is-empty) { $rest } else {
        let i = ($to | first)
        $rest | first $i | append ($rest | get $i | split row $env.QS_MARK | first)
    }
    let tail = ($block | each {|l| $l | ansi strip | str trim --right }
        | where {|l| ($l | is-not-empty) and not ($l | str contains $env.QS_MARK) } | last 3)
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

# Minimal one-line prompt: the dialog never shows it, `tmux attach` stays tidy
# (no starship, no right prompt).
$env.PROMPT_COMMAND = {|| "" }
$env.PROMPT_COMMAND_RIGHT = {|| "" }
$env.PROMPT_INDICATOR = "❯ "
$env.PROMPT_INDICATOR_VI_INSERT = "❯ "
$env.PROMPT_INDICATOR_VI_NORMAL = "❮ "
$env.PROMPT_MULTILINE_INDICATOR = "… "
