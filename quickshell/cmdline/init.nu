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
#                           (id = unix ns; also kept in $env.QS_BLOCK)
#   <U+F8FF>QSE <id> <exit> pre_prompt: command finished (also after Ctrl+C); id is the
#                           last QSB's, so a program printing a fake QSE line cannot
#                           end the block (OutBlock.js pairs by id). "0" before any command.
# `tmux attach -t cmdline` shows the marker lines as a stray glyph + text;
# that is accepted.
let qs_mark = (char -u f8ff)
$env.QS_MARK = $qs_mark
$env.QS_BLOCK = "0"
$env.config.hooks.pre_execution = (
    ($env.config.hooks.pre_execution? | default [] | if ($in | describe) =~ '^list' { $in } else { [$in] })
    | append {|| $env.QS_BLOCK = (date now | into int | into string); print $"($env.QS_MARK)QSB ($env.QS_BLOCK)" }
)
$env.config.hooks.pre_prompt = (
    ($env.config.hooks.pre_prompt? | default [] | if ($in | describe) =~ '^list' { $in } else { [$in] })
    | append {|| print $"($env.QS_MARK)QSE ($env.QS_BLOCK) ($env.LAST_EXIT_CODE)" }
)

# Minimal one-line prompt: the dialog never shows it, `tmux attach` stays tidy
# (no starship, no right prompt).
$env.PROMPT_COMMAND = {|| "" }
$env.PROMPT_COMMAND_RIGHT = {|| "" }
$env.PROMPT_INDICATOR = "❯ "
$env.PROMPT_INDICATOR_VI_INSERT = "❯ "
$env.PROMPT_INDICATOR_VI_NORMAL = "❮ "
$env.PROMPT_MULTILINE_INDICATOR = "… "
