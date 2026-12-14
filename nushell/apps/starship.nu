# let starship_bin = 'starship'
#             # ^'C:\Users\czjabeck\Dev\Scoop\shims\starship.exe' prompt
#
# export-env { load-env {
#     STARSHIP_SHELL: "nu"
#     STARSHIP_SESSION_KEY: (random chars -l 16)
#
#     PROMPT_MULTILINE_INDICATOR: (
#         starship prompt --continuation
#     )
#
#     # Does not play well with default character module.
#     # TODO: Also Use starship vi mode indicators?
#     PROMPT_INDICATOR: ""
#
#     PROMPT_COMMAND: {||
#         # jobs are not supported
#         (
#             starship prompt
#                 --cmd-duration $env.CMD_DURATION_MS
#                 $"--status=($env.LAST_EXIT_CODE)"
#                 --terminal-width (term size).columns
#         )
#     }
#
#     config: ($env.config? | default {} | merge {
#         render_right_prompt_on_last_line: true
#     })
#
#     PROMPT_COMMAND_RIGHT: {||
#         (
#             starship prompt
#                 --right
#                 --cmd-duration $env.CMD_DURATION_MS
#                 $"--status=($env.LAST_EXIT_CODE)"
#                 --terminal-width (term size).columns
#         )
#     }
# }}


$env.STARSHIP_SHELL = "nu"
$env.STARSHIP_SESSION_KEY = (random chars -l 16)

# The last command's end stamp ($env.CMD_END: config.nu's pre_prompt hook)
# right on the prompt's first row, padded to one column short of the edge
# (a full row wraps onto an empty line). Only when there is one: a new
# window's first prompt stays short, so the window manager resizing it
# leaves no wrapped tail behind.
$env.PROMPT_COMMAND = {||
	let width = (try { (term size).columns } catch { 0 })
	let p = (
		starship prompt
			--cmd-duration $env.CMD_DURATION_MS
			$"--status=($env.LAST_EXIT_CODE)"
			--terminal-width ([1 $width] | math max)
	)
	let stamp = ($env.CMD_END? | default "")
	if ($stamp | is-empty) or $width < 2 { return $p }
	let rows = ($p | split row "\n")
	let i = ($rows | enumerate | where {|r| ($r.item | ansi strip | str trim | is-not-empty) } | get 0?.index | default (-1))
	if $i < 0 { return $p }
	let row = ($rows | get $i)
	let pad = $width - 1 - ($row | ansi strip | str length -g) - ($stamp | str length -g)
	if $pad < 1 { return $p }
	$rows | update $i $"($row)('' | fill --width $pad)(ansi dark_gray)($stamp)(ansi reset)" | str join "\n"
}

$env.PROMPT_COMMAND_RIGHT = {||
    (
        starship prompt
            --right
            --cmd-duration $env.CMD_DURATION_MS
            $"--status=($env.LAST_EXIT_CODE)"
            --terminal-width (term size).columns
    )
}
$env.PROMPT_INDICATOR = ""
$env.PROMPT_INDICATOR_VI_INSERT = ": "
$env.PROMPT_INDICATOR_VI_NORMAL = "〉"
$env.PROMPT_MULTILINE_INDICATOR = {||
	(
		starship prompt --continuation 
	)
}
