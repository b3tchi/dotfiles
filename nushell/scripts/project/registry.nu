# The project registry (~/.config/project/projects.yaml), on its own.
#
# mod.nu's `use` runs its export-env, which asks the window manager for the
# focused workspace and may cd - work a caller that only wants `lookup`
# pays for nothing: wm-launch-terminal's tmux pick did it on every
# $mod+Return (~75 ms against ~33 ms for this file alone, 2026-12-10). This
# file has no export-env; mod.nu imports its helpers from here, so the two
# read the registry the same way.

const config_path = '~/.config/project/projects.yaml'

# validate and normalise a single project entry read from yaml
# - ssh absent or null or "" → treated as local (ssh key removed)
# - ssh non-empty string → valid remote profile, kept as-is
# - ssh any other type (int, list, record…) → error loud at parse time
export def parse_project_entry [name: string, entry: record] {
	if 'ssh' not-in $entry {
		return $entry
	}
	let ssh_val = $entry | get ssh
	let ssh_type = $ssh_val | describe
	if $ssh_type == 'nothing' {
		# ssh: null → treat as absent (local entry)
		return ($entry | reject ssh)
	}
	if $ssh_type == 'string' {
		if ($ssh_val | is-empty) {
			# ssh: "" → treat as absent (local entry)
			return ($entry | reject ssh)
		}
		# valid non-empty ssh profile name
		return $entry
	}
	# malformed: non-string, non-null value → fail loud
	error make { msg: $"project '($name)': ssh field must be a string, got: ($ssh_type)" }
}

# read projects registry, return empty record if file missing
# each entry is validated: ssh field must be a string when present;
# null / empty-string ssh is normalised away (treated as local).
export def data [] {
	let path = ($config_path | path expand)
	if ($path | path exists) {
		let raw = open $path | get -o projects | default {}
		$raw | columns | reduce --fold {} { |name, acc|
			let entry = ($raw | get $name)
			let parsed = (parse_project_entry $name $entry)
			$acc | insert $name $parsed
		}
	} else {
		{}
	}
}

# save projects registry
export def save_data [projects: record] {
	let path = ($config_path | path expand)
	let dir = ($path | path dirname)
	if not ($dir | path exists) {
		mkdir $dir
	}
	{ projects: $projects } | to yaml | save --force $path
}

export def project_names [] {
	data | columns
}

# look up a registered project by name
# Returns record { path } for local projects or { path, ssh } for remote projects.
# Returns null (no error) when the name is not registered or the registry file is missing.
export def 'lookup' [
	name: string@project_names # project name to look up
] {
	let projects = data
	if $name not-in ($projects | columns) {
		return null
	}
	$projects | get $name
}
