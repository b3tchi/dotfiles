# Nushell Config File
#
# version = 0.82.1

let dark_theme = {
    # color for nushell primitives
    separator: white
    leading_trailing_space_bg: { attr: n } # no fg, no bg, attr none effectively turns this off
    header: green_bold
    empty: blue
    # Closures can be used to choose colors for specific values.
    # The value (in this case, a bool) is piped into the closure.
    bool: {|| if $in { 'light_cyan' } else { 'light_gray' } }
    int: white
    filesize: {|e|
        if $e == 0b {
            'white'
        } else if $e < 1mb {
            'cyan'
        } else { 'blue' }
    }
    duration: white
    date: {|| (date now) - $in |
        if $in < 1hr {
            'purple'
        } else if $in < 6hr {
            'red'
        } else if $in < 1day {
            'yellow'
        } else if $in < 3day {
            'green'
        } else if $in < 1wk {
            'light_green'
        } else if $in < 6wk {
            'cyan'
        } else if $in < 52wk {
            'blue'
        } else { 'dark_gray' }
    }
    range: white
    float: white
    string: white
    nothing: white
    binary: white
    cellpath: white
    row_index: green_bold
    record: white
    list: white
    block: white
    hints: dark_gray
    search_result: {bg: red fg: white}    
    shape_and: purple_bold
    shape_binary: purple_bold
    shape_block: blue_bold
    shape_bool: light_cyan
    shape_closure: green_bold
    shape_custom: green
    shape_datetime: cyan_bold
    shape_directory: cyan
    shape_external: cyan
    shape_externalarg: green_bold
    shape_filepath: cyan
    shape_flag: blue_bold
    shape_float: purple_bold
    # shapes are used to change the cli syntax highlighting
    shape_garbage: { fg: white bg: red attr: b}
    shape_globpattern: cyan_bold
    shape_int: purple_bold
    shape_internalcall: cyan_bold
    shape_list: cyan_bold
    shape_literal: blue
    shape_match_pattern: green
    shape_matching_brackets: { attr: u }
    shape_nothing: light_cyan
    shape_operator: yellow
    shape_or: purple_bold
    shape_pipe: purple_bold
    shape_range: yellow_bold
    shape_record: cyan_bold
    shape_redirection: purple_bold
    shape_signature: green_bold
    shape_string: green
    shape_string_interpolation: cyan_bold
    shape_table: blue_bold
    shape_variable: purple
    shape_vardecl: purple
}

let light_theme = {
    # color for nushell primitives
    separator: dark_gray
    leading_trailing_space_bg: { attr: n } # no fg, no bg, attr none effectively turns this off
    header: green_bold
    empty: blue
    # Closures can be used to choose colors for specific values.
    # The value (in this case, a bool) is piped into the closure.
    bool: {|| if $in { 'dark_cyan' } else { 'dark_gray' } }
    int: dark_gray
    filesize: {|e|
        if $e == 0b {
            'dark_gray'
        } else if $e < 1mb {
            'cyan_bold'
        } else { 'blue_bold' }
    }
    duration: dark_gray
    date: {|| (date now) - $in |
        if $in < 1hr {
            'purple'
        } else if $in < 6hr {
            'red'
        } else if $in < 1day {
            'yellow'
        } else if $in < 3day {
            'green'
        } else if $in < 1wk {
            'light_green'
        } else if $in < 6wk {
            'cyan'
        } else if $in < 52wk {
            'blue'
        } else { 'dark_gray' }
    }
    range: dark_gray
    float: dark_gray
    string: dark_gray
    nothing: dark_gray
    binary: dark_gray
    cellpath: dark_gray
    row_index: green_bold
    record: white
    list: white
    block: white
    hints: dark_gray
    search_result: {fg: white bg: red}    
    shape_and: purple_bold
    shape_binary: purple_bold
    shape_block: blue_bold
    shape_bool: light_cyan
    shape_closure: green_bold
    shape_custom: green
    shape_datetime: cyan_bold
    shape_directory: cyan
    shape_external: cyan
    shape_externalarg: green_bold
    shape_filepath: cyan
    shape_flag: blue_bold
    shape_float: purple_bold
    # shapes are used to change the cli syntax highlighting
    shape_garbage: { fg: white bg: red attr: b}
    shape_globpattern: cyan_bold
    shape_int: purple_bold
    shape_internalcall: cyan_bold
    shape_list: cyan_bold
    shape_literal: blue
    shape_match_pattern: green
    shape_matching_brackets: { attr: u }
    shape_nothing: light_cyan
    shape_operator: yellow
    shape_or: purple_bold
    shape_pipe: purple_bold
    shape_range: yellow_bold
    shape_record: cyan_bold
    shape_redirection: purple_bold
    shape_signature: green_bold
    shape_string: green
    shape_string_interpolation: cyan_bold
    shape_table: blue_bold
    shape_variable: purple
    shape_vardecl: purple
}

# External completer example
let carapace_completer = {|spans|
    carapace $spans.0 nushell $spans | from json
}

# let cara = {|spans|
#
# }

# The default config record. This is where much of your global configuration is setup.
$env.config = {
    show_banner: false # true or false to enable or disable the welcome banner at startup

    ls: {
        use_ls_colors: true # use the LS_COLORS environment variable to colorize output
        clickable_links: true # enable or disable clickable links. Your terminal has to support links.
    }

    rm: {
        always_trash: false # always act as if -t was given. Can be overridden with -p
    }

    # cd: {
    #     abbreviations: false # allows `cd s/o/f` to expand to `cd some/other/folder`
    # }

    table: {
        mode: none # basic, compact, compact_double, light, thin, with_love, rounded, reinforced, heavy, none, other
        index_mode: always # "always" show indexes, "never" show indexes, "auto" = show indexes when a table has "index" column
        show_empty: true # show 'empty list' and 'empty record' placeholders for command output
        trim: {
            methodology: wrapping # wrapping or truncating
            wrapping_try_keep_words: true # A strategy used by the 'wrapping' methodology
            truncating_suffix: "..." # A suffix used by the 'truncating' methodology
        }
    }

    # datetime_format determines what a datetime rendered in the shell would look like.
    # Behavior without this configuration point will be to "humanize" the datetime display,
    # showing something like "a day ago."
    datetime_format: {
        # normal: '%a, %d %b %Y %H:%M:%S %z'    # shows up in displays of variables or other datetime's outside of tables
        # table: '%m/%d/%y %I:%M:%S%p'          # generally shows up in tabular outputs such as ls. commenting this out will change it to the default human readable datetime format
    }

    explore: {
        try: {
            border_color: {fg: "white"}
        },
        status_bar_background: {fg: "#1D1F21", bg: "#C4C9C6"},
        command_bar_text: {fg: "#C4C9C6"},
        highlight: {fg: "black", bg: "yellow"},
        status: {
            error: {fg: "white", bg: "red"},
            warn: {}
            info: {}
        },
        table: {
            split_line: {fg: "#404040"},
            selected_cell: {},
            selected_row: {},
            selected_column: {},
            cursor: true,
            line_head_top: true,
            line_head_bottom: true,
            line_shift: true,
            line_index: true,
        },
        config: {
            border_color: {fg: "white"}
            cursor_color: {fg: "black", bg: "light_yellow"}
        },
    }

    history: {
        max_size: 100_000 # Session has to be reloaded for this to take effect
        sync_on_enter: true # Enable to share history between multiple sessions, else you have to close the session to write history to file
        file_format: "plaintext" # "sqlite" or "plaintext"
        isolation: false # only available with sqlite file_format. true enables history isolation, false disables it. true will allow the history to be isolated to the current session using up/down arrows. false will allow the history to be shared across all sessions.
    }

    completions: {
        case_sensitive: false # set to true to enable case-sensitive completions
        quick: true    # set this to false to prevent auto-selecting completions when only one remains
        partial: true    # set this to false to prevent partial filling of the prompt
        algorithm: "prefix"    # prefix or fuzzy
        # external: {
        #     enable: true # set to false to prevent nushell looking into $env.PATH to find more suggestions, `false` recommended for WSL users as this look up may be very slow
        #     max_results: 100 # setting it lower can improve completion performance at the cost of omitting some options
        #     completer: $carapace_completer # check 'carapace_completer' above as an example
        # }
    }



	#filesize: {
    #    metric: true # true => KB, MB, GB (ISO standard), false => KiB, MiB, GiB (Windows standard)
    #    format: "auto" # b, kb, kib, mb, mib, gb, gib, tb, tib, pb, pib, eb, eib, auto
    #}

    cursor_shape: {
        emacs: line # block, underscore, line, blink_block, blink_underscore, blink_line (line is the default)
        vi_insert: line # block, underscore, line , blink_block, blink_underscore, blink_line (block is the default)
        vi_normal: block # block, underscore, line, blink_block, blink_underscore, blink_line (underscore is the default)
    }

    color_config: {} # if you want a more interesting theme, you can replace the empty record with `$dark_theme`, `$light_theme` or another custom record
    #use_grid_icons: true
    footer_mode: 25 # always, never, number_of_rows, auto
    float_precision: 2 # the precision for displaying floats in tables
    buffer_editor: "" # command that will be used to edit the current line buffer with ctrl+o, if unset fallback to $env.EDITOR and $env.VISUAL
    use_ansi_coloring: true
    bracketed_paste: true # enable bracketed paste, currently useless on windows
    edit_mode: vi # emacs, vi
	shell_integration: {
        # osc2 abbreviates the path if in the home_dir, sets the tab/window title, shows the running command in the tab/window title
        # Disabled: let tmux own terminal title via set-titles-string (nushell osc2 overwrites nested tmux titles)
        osc2: false
        # osc7 is a way to communicate the path to the terminal, this is helpful for spawning new tabs in the same directory
        osc7: true
        # osc8 is also implemented as the deprecated setting ls.show_clickable_links, it shows clickable links in ls output if your terminal supports it. show_clickable_links is deprecated in favor of osc8
        osc8: true
        # osc9_9 is from ConEmu and is starting to get wider support. It's similar to osc7 in that it communicates the path to the terminal
        osc9_9: true
        # osc133 is several escapes invented by Final Term which include the supported ones below.
        # 133;A - Mark prompt start
        # 133;B - Mark prompt end
        # 133;C - Mark pre-execution
        # 133;D;exit - Mark execution finished with exit code
        # This is used to enable terminals to know where the prompt is, the command is, where the command finishes, and where the output of the command is
        osc133: false
        # osc633 is closely related to osc133 but only exists in visual studio code (vscode) and supports their shell integration features
        # 633;A - Mark prompt start
        # 633;B - Mark prompt end
        # 633;C - Mark pre-execution
        # 633;D;exit - Mark execution finished with exit code
        # 633;E - NOT IMPLEMENTED - Explicitly set the command line with an optional nonce
        # 633;P;Cwd=<path> - Mark the current working directory and communicate it to the terminal
        # and also helps with the run recent menu in vscode
        osc633: true
        # reset_application_mode is escape \x1b[?1l and was added to help ssh work better
        reset_application_mode: true
    }
    # shell_integration: false # enables terminal shell integration. Off by default, as some terminals have issues with this.
    render_right_prompt_on_last_line: true # true or false to enable or disable right prompt to be rendered on last line of the prompt.

    hooks: {
        pre_prompt: [{ null }] # run before the prompt is shown
        pre_execution: [{ null }] # run before the repl input is run
        env_change: {
            PWD: [{|before, after|
                # fnm: per-project Node. System node (pacman) is the default;
                # switch to the pinned version only in dirs with .node-version/.nvmrc.
                if (['.node-version' '.nvmrc'] | any {|f| $f | path exists }) {
                    fnm use --silent-if-unchanged --install-if-missing
                }
            }] # run if the PWD environment is different since the last repl input
        }
        # display_output: { $env.LAST = $in | table;  $in | if (term size).columns >= 100 { table -e } else { table }  } # run before the output of a command is drawn, example: `{ if (term size).columns >= 100 { table -e } else { table } }`
        display_output: { table  } # run before the output of a command is drawn, example: `{ if (term size).columns >= 100 { table -e } else { table } }`
        command_not_found: { null } # return an error message when a command is not found
    }

    menus: [
        # Configuration for default nushell menus
        # Note the lack of source parameter
        {
            name: completion_menu
            only_buffer_difference: false
            marker: "| "
            type: {
                layout: columnar
                columns: 4
                col_width: 20     # Optional value. If missing all the screen width is used to calculate column width
                col_padding: 2
            }
            style: {
                text: green
                selected_text: green_reverse
                description_text: yellow
            }
        }
        {
        # List all unique successful commands
        name: all_history_menu
        only_buffer_difference: true
        marker: "? "
        type: {
            layout: list
            page_size: 10
        }
        style: {
            text: green
            selected_text: green_reverse
        }
        source: { |buffer, position|
            history
            | where command =~ $buffer
            | reverse
            | where exit_status != 1
            | each { |it| {value: $it.command } }
            | uniq
        }
        }
        # {
        #     name: history_menu
        #     only_buffer_difference: true
        #     marker: "? "
        #     type: {
        #         layout: list
        #         page_size: 10
        #     }
        #     style: {
        #         text: green
        #         selected_text: green_reverse
        #         description_text: yellow
        #     }
        # }

        {
            name: help_menu
            only_buffer_difference: true
            marker: "? "
            type: {
                layout: description
                columns: 4
                col_width: 20     # Optional value. If missing all the screen width is used to calculate column width
                col_padding: 2
                selection_rows: 4
                description_rows: 10
            }
            style: {
                text: green
                selected_text: green_reverse
                description_text: yellow
            }
        }
    ]

    keybindings: [
        {
            name: completion_menu
            modifier: none
            keycode: tab
            mode: [emacs vi_normal vi_insert]
            event: {
                until: [
                    { send: menu name: completion_menu }
                    { send: menunext }
                ]
            }
        }
        {
            name: fuzzy_history
            modifier: control
            keycode: char_r
            mode: [emacs, vi_normal, vi_insert]
            event: [
              {
                send: ExecuteHostCommand
                cmd: "commandline edit (
                  history
                    | each { |it| $it.command }
                    | reverse
                    | uniq
                    | str join (char -i 0)
                    | fzf --read0 --layout=reverse --height=40% -q (commandline)
                    | decode utf-8
                    | str trim
                )"
              }
            ]
          }
        {
            name: help_menu
            modifier: none
            keycode: f1
            mode: [emacs, vi_insert, vi_normal]
            event: { send: menu name: help_menu }
        }
        {
            name: completion_previous_menu
            modifier: shift
            keycode: backtab
            mode: [emacs, vi_normal, vi_insert]
            event: { send: menuprevious }
        }
        {
            name: escape
            modifier: none
            keycode: escape
            mode: [emacs, vi_normal, vi_insert]
            event: { send: esc }    # NOTE: does not appear to work
        }
        {
            name: cancel_command
            modifier: control
            keycode: char_c
            mode: [emacs, vi_normal, vi_insert]
            event: { send: ctrlc }
        }
        {
            name: quit_shell
            modifier: control
            keycode: char_d
            mode: [emacs, vi_normal, vi_insert]
            event: { send: ctrld }
        }
        {
            name: clear_screen
            modifier: control
            keycode: char_l
            mode: [emacs, vi_normal, vi_insert]
            event: { send: clearscreen }
        }
        {
            name: open_command_editor
            modifier: control
            keycode: char_o
            mode: [emacs, vi_normal, vi_insert]
            event: { send: openeditor }
        }
        {
            name: move_up
            modifier: none
            keycode: up
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: menuup}
                    {send: up}
                ]
            }
        }
        {
            name: move_down
            modifier: none
            keycode: down
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: menudown}
                    {send: down}
                ]
            }
        }
        {
            name: move_left
            modifier: none
            keycode: left
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: menuleft}
                    {send: left}
                ]
            }
        }
        {
            name: move_right_or_take_history_hint
            modifier: none
            keycode: right
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: historyhintcomplete}
                    {send: menuright}
                    {send: right}
                ]
            }
        }
        {
            name: move_one_word_left
            modifier: control
            keycode: left
            mode: [emacs, vi_normal, vi_insert]
            event: {edit: movewordleft}
        }
        {
            name: move_one_word_right_or_take_history_hint
            modifier: control
            keycode: right
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: historyhintwordcomplete}
                    {edit: movewordright}
                ]
            }
        }
        {
            name: move_to_line_start
            modifier: none
            keycode: home
            mode: [emacs, vi_normal, vi_insert]
            event: {edit: movetolinestart}
        }
        {
            name: move_to_line_start_ctrl_a
            modifier: control
            keycode: char_a
            mode: [emacs, vi_normal, vi_insert]
            event: {edit: movetolinestart}
        }
        {
            name: move_to_line_end_or_take_history_hint
            modifier: none
            keycode: end
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: historyhintcomplete}
                    {edit: movetolineend}
                ]
            }
        }
        {
            name: move_to_line_end_or_take_history_hint_ctrl_e
            modifier: control
            keycode: char_e
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: historyhintcomplete}
                    {edit: movetolineend}
                ]
            }
        }
        {
            name: move_to_line_start_ctrl_home
            modifier: control
            keycode: home
            mode: [emacs, vi_normal, vi_insert]
            event: {edit: movetolinestart}
        }
        {
            name: move_to_line_end
            modifier: control
            keycode: end
            mode: [emacs, vi_normal, vi_insert]
            event: {edit: movetolineend}
        }
        {
            name: move_up_ctrl_p
            modifier: control
            keycode: char_p
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: menuup}
                    {send: up}
                ]
            }
        }
        {
            name: move_down_ctrl_t
            modifier: control
            keycode: char_t
            mode: [emacs, vi_normal, vi_insert]
            event: {
                until: [
                    {send: menudown}
                    {send: down}
                ]
            }
        }
        {
            name: delete_one_character_backward
            modifier: none
            keycode: backspace
            mode: [emacs, vi_insert]
            event: {edit: backspace}
        }
        {
            name: delete_one_word_backward
            modifier: control
            keycode: backspace
            mode: [emacs, vi_insert]
            event: {edit: backspaceword}
        }
        {
            name: delete_one_character_forward
            modifier: none
            keycode: delete
            mode: [emacs, vi_insert]
            event: {edit: delete}
        }
        {
            name: delete_one_character_forward_ctrl_delete
            modifier: control
            keycode: delete
            mode: [emacs, vi_insert]
            event: {edit: delete}
        }
        {
            name: delete_one_character_backward_ctrl_h
            modifier: control
            keycode: char_h
            mode: [emacs, vi_insert]
            event: {edit: backspace}
        }
        {
            name: delete_one_word_backward_ctrl_w
            modifier: control
            keycode: char_w
            mode: [emacs, vi_insert]
            event: {edit: backspaceword}
        }
        {
            name: move_left_vi_backspace
            modifier: none
            keycode: backspace
            mode: vi_normal
            event: {edit: moveleft}
        }
    ]
}
#last command
# alias _ = echo $env.LAST

# command anchors: dark gray, aligned right, around each command's output.
#   start (pre_execution): "<HH:MM:SS> <id>" after the command, on the line
#     typed (its last; a line of its own when the command leaves no room)
#   end   (pre_prompt):    "<duration> <id>" on the next prompt row's right
#     (CMD_END, written there by starship: nushell/starship.toml)
# id = base36 of (unix ms * 2^22 + shell pid), 13 chars: the pid tells shells
# apart, the ms tell one shell's sequential commands apart. Packed, not a
# hash: lossless (pid_max <= 2^22), so ids never collide and decode back to
# pid + time. Fits int64 until 2039 (ms < 2^41). Kept in $env.CMD_ID until
# the next command. Skipped in the cmdline session (QS_CMDLINE), which prints its own
# marker lines (quickshell/cmdline/init.nu).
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
# (all stamps end one column short of the edge, as the prompt row's must)
def cmd-anchor-print [text: string] {
    let width = (try { (term size).columns } catch { 80 })
    print $"(ansi dark_gray)($text | fill --alignment right --width ($width - 1))(ansi reset)"
}
# text right-aligned on the line just typed (the cursor is on the next):
# up one, write, back; a line of its own when the command leaves no room
# (its last row, wrapped, after the "❯ : " indicator)
def cmd-anchor-after [text: string] {
    let width = (try { (term size).columns } catch { 80 })
    let last = (commandline | lines | default [""] | last)
    let used = (4 + ($last | str length -g)) mod $width
    let n = ($text | str length -g)
    if $used + 3 + $n > $width { cmd-anchor-print $text; return }
    print -n $"(ansi -e 's')(ansi -e '1A')(ansi -e $'($width - $n)G')(ansi dark_gray)($text)(ansi reset)(ansi -e 'u')"
}
$env.CMD_ID = ""
$env.CMD_START = null
$env.CMD_END = ""   # the last command's end stamp, for the right prompt
$env.config.hooks.pre_execution = ($env.config.hooks.pre_execution | append {||
    if ($env.QS_CMDLINE? | is-not-empty) or ((commandline) | str trim | is-empty) { return }
    let now = (date now)
    $env.CMD_START = $now
    $env.CMD_ID = (cmd-anchor-base36 (($now | into int) // 1_000_000 * 4_194_304 + $nu.pid))
    cmd-anchor-after $"($now | format date '%H:%M:%S') ($env.CMD_ID)"
})
$env.config.hooks.pre_prompt = ($env.config.hooks.pre_prompt | append {||
    if ($env.CMD_START == null) { $env.CMD_END = ""; return }   # (an empty line: no stamp)
    let took = ((date now) - $env.CMD_START)
    $env.CMD_START = null
    # whole ms: "12ms", "1sec 234ms", "1min 15sec"
    $env.CMD_END = $"($took // 1ms * 1ms | into string) ($env.CMD_ID)"
})

#Applications parts

# starship
source starship.nu

# carapace according setup in manual https://carapace-sh.github.io/carapace-bin/setup.html#nushell
source ~/.cache/carapace/init.nu

# yazi
source yazi.nu

# project: the registry is the Go binary ~/.local/bin/project (~/.dotfiles/
# project, which replaced the nushell module 2026-12-10); `project list`,
# `add`, `remove`, ... run it directly. Nushell keeps only what a program
# cannot do for the shell that runs it - change its directory:
#   `project go NAME` cds into a local project, then the binary attaches /
#   switches its tmux session (or connects a remote one);
#   a new shell starts in its project (the tmux session group, else the
#   focused workspace).
def project-names [] { ^project names | lines }
def --env "project go" [name: string@project-names] {
    let e = (^project lookup $name | from json)
    if $e != null and ($e | get -o ssh) == null and (($e | get -o path | describe) == string) and ($e.path | path exists) {
        cd $e.path
    }
    ^project go $name
}
if ('~/.local/bin/project' | path expand | path exists) {
    let here = (do -i { ^project here --path } | complete | get stdout | str trim)
    if ($here | is-not-empty) { cd $here }
}

# pueue
alias pu = pueue

# lazygit
alias lg = lazygit

# bottom as top
alias top = btm -b

# tmux-ssh
alias tsc = tmux-ssh connect
alias tsr = tmux-ssh reconnect
alias tsl = tmux-ssh list
alias tsx = tmux-ssh cleanup

# claude code accounts (parallel-capable)
# layout: ~/.claude-work/ and ~/.claude-personal/ are real dirs
#         ~/.claude → symlink to whichever is default (claude-setup default <work|personal>)
# shared config (agents/commands/hooks/plugins/skills/settings) symlinked from work into personal
def claude-setup [] {
	print "claude-setup commands:"
	print "  claude-setup init               migrate ~/.claude → ~/.claude-work, scaffold ~/.claude-personal"
	print "  claude-setup default <account>  point ~/.claude symlink at work or personal"
	print "  claude-setup status             show current layout"
	print ""
	print "runners (set CLAUDE_CONFIG_DIR per call):"
	print "  claude-work [args]              run claude with work account"
	print "  claude-personal [args]          run claude with personal account"
	print "  claude [args]                   run claude with default (follows ~/.claude symlink)"
}
def "claude-setup init" [] {
	let main = ($env.HOME | path join ".claude")
	let work = ($env.HOME | path join ".claude-work")
	let personal = ($env.HOME | path join ".claude-personal")
	# migrate existing ~/.claude (real dir) → ~/.claude-work, replace with symlink
	if (($main | path type) == "dir") {
		^mv $main $work
		^ln -s $work $main
		print $"migrated ($main) → ($work); ~/.claude now symlink to work"
	}
	# init personal with shared config symlinks pointing at work dir
	let shared = [agents commands hooks plugins skills settings.json settings.local.json statusline.sh]
	if not ($personal | path exists) { mkdir $personal }
	for item in $shared {
		let src = ($work | path join $item)
		let dst = ($personal | path join $item)
		if ($src | path exists) and not ($dst | path exists) {
			^ln -s $src $dst
		}
	}
	print $"initialized ($personal) — run `claude-personal` and /login"
}
def "claude-setup default" [account: string] {
	if $account not-in [work personal] { error make { msg: "account must be 'work' or 'personal'" } }
	let main = ($env.HOME | path join ".claude")
	let target = ($env.HOME | path join $".claude-($account)")
	if (($main | path type) == "symlink") { ^rm $main } else if ($main | path exists) {
		error make { msg: $"($main) is not a symlink — run `claude-setup init` first" }
	}
	^ln -s $target $main
	print $"default `claude` → ($account)"
}
def "claude-setup status" [] {
	let main = ($env.HOME | path join ".claude")
	let work = ($env.HOME | path join ".claude-work")
	let personal = ($env.HOME | path join ".claude-personal")
	print $"~/.claude          : (if ($main | path exists) { $main | path type } else { 'missing' })"
	print $"~/.claude-work     : (if ($work | path exists) { 'present' } else { 'missing' })"
	print $"~/.claude-personal : (if ($personal | path exists) { 'present' } else { 'missing' })"
	if (($main | path type) == "symlink") {
		print $"default target     : (^readlink $main)"
	}
}
def --wrapped claude-work [...args] {
	with-env { CLAUDE_CONFIG_DIR: ($env.HOME | path join ".claude-work") } {
		^claude ...$args
	}
}
def --wrapped claude-personal [...args] {
	with-env { CLAUDE_CONFIG_DIR: ($env.HOME | path join ".claude-personal") } {
		^claude ...$args
	}
}

# lf
def --env --wrapped lfcd [...args:string] {
	cd (lf -print-last-dir ...$args)
}
