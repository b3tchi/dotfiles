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
