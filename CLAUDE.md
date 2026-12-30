# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Overview

This is a cross-platform dotfiles repository for managing configuration files across Linux (including Termux/Android), WSL, and Windows environments. The repository uses a multi-tool approach for dotfile management and supports various shells, editors, and development tools.

## Platform Model

The goal is a **single unified TUI/CLI experience** across all devices, with i3/sway as the WM layer where a graphical session is available.

### Architecture: Host + Nested Environments

Three device types follow a consistent pattern — a host platform with an optional nested Linux environment where the actual work happens:

```
Linux (native)      →  [Core UX runs directly]
Windows (host)      →  WSL Arch (nested)    →  [Core UX runs here]
Android (host)      →  Termux / proot Arch  →  [Core UX runs here]
```

### Layers

| Layer | What | Applies To |
|---|---|---|
| **Core UX** | bash → tmux → nushell (starship + carapace), neovim, yazi, lazygit, bat, ripgrep, fzf, fd, bottom | All Linux environments (native, WSL, proot Arch, Termux) |
| **WM** | i3 or Sway — provides graphical session when available | See table below |
| **Host bridge** | Configs for the host OS that wraps a nested Linux env | Windows-native tools (WezTerm, pwsh, powertoys), Termux bootstrap, xdg-open/auth bridge |
| **Distro packages** | Package manager differences (pacman vs pamac vs pkg) | Minor variations between Arch, Manjaro, Arch ARM, Termux |

### WM per Platform

| Platform | Display Server | WM | Notes |
|---|---|---|---|
| Native Linux | X11 | i3 | Primary personal setup |
| WSL | WSLg (Wayland) | Sway | Wayland is what WSLg provides |
| Android + proot | Termux:X11 | i3 | X11 via Termux:X11 app |
| Android (terminal) | none | — | tmux only, no WM |

### Platform Inventory

| Platform | Role | Distro | Core UX | WM | Host Bridge |
|---|---|---|---|---|---|
| **Personal Linux** | native | Arch / Manjaro | yes | i3 (X11) | — |
| **WSL** | nested in Windows | Arch | yes | Sway (WSLg) | Windows-side: WezTerm, pwsh, powertoys, xdg-open bridge, auth/browser |
| **proot Arch** | nested in Termux | Arch | yes | i3 (Termux:X11) | Termux bootstrap scripts |
| **Termux** | direct on Android | — (pkg) | yes | — | Termux-specific paths, pkg installs |

### Detection Methods (Current State)

Platform detection is currently **inconsistent** across layers. Each config layer uses its own mechanism:

| Layer | Mechanism | Variables |
|---|---|---|
| Bash (`profile`) | `uname`, file existence checks | `IS_LINUX`, `IS_ANDROID`, `IS_WSL` |
| Rotz (`dot.yaml`) | Handlebars templates | `whoami.distro`, `whoami.platform`, `env.HOME`, `env.WSL_DISTRO_NAME` |
| Nushell | `$nu.os-info` | `.name`, `.kernel_version` |
| Tmux | shell conditionals | `$TERMUX_VERSION` |
| WezTerm (Lua) | `wezterm.target_triple` | — |

### Known Issues

1. **`profile`**: `[ -n $IS_WSL ]` missing quotes — Docker start runs on all platforms, not just WSL
2. **`dtlf.sh`**: Firefox linking uses `md` instead of `ml` (typo, broken)
3. **Termux detection**: 5 different methods across files (`env.HOME` check, `$TERMUX_VERSION`, dir check, `system-type`, `uname -o`)
4. **WSL detection**: 4 different methods (`wsl.exe` file check, kernel version regex, `WSL_DISTRO_NAME`, `wezterm.target_triple`)
5. **dtlf.sh ↔ Rotz overlap**: Some apps managed by both systems (wezterm, etc.)
6. **Missing rotz coverage**: Ubuntu has no dot.yaml integration

## Rotz — OS Setup Engine

Rotz is the **core mechanism** that bootstraps and configures the entire environment. It is the entry point on any fresh system: install rotz (`install-rotz.sh`), clone dotfiles, run `rotz install` / `rotz link` — and the platform model above is realized.

### How It Works

Each application directory contains a `dot.yaml` file that declares:
- **Links** — symlinks from the dotfiles repo to their target locations
- **Installs** — shell commands to install the application
- **Platform sections** — `global:`, `windows:`, `linux:` top-level keys handled natively by Rotz
- **Handlebars templates** — conditional logic within sections for distro/environment branching

### Platform Branching in Rotz

Rotz handles the platform model at two levels:

1. **Native platform sections** (`windows:` / `linux:`) — separates host-bridge configs (Windows-side tools) from Core UX configs (Linux-side)
2. **Handlebars conditionals** within `linux:` — handles distro and environment variations:
   - `{{#if (eq whoami.distro "Manjaro Linux")}}` — Manjaro-specific packages (pamac/AUR)
   - `{{#if (eq whoami.distro "Arch Linux")}}` — Arch-specific packages (pacman/yay)
   - `{{#if (eq whoami.distro "Arch Linux ARM")}}` — ARM-specific packages
   - `{{#if (eq env.HOME "/data/data/com.termux/files/home")}}` — Termux-specific paths
   - `{{#if (eval "test -d /mnt/c && echo wsl || true")}}` — WSL-specific links
     (template-time). For `installs.cmd` use runtime `if [ -d /mnt/c ]` instead.
     Do NOT use `env.WSL_DISTRO_NAME` — unset in sessions spawned outside
     wsl.exe (tmux server, sway/WSLg, ssh). `eval` gotchas: errors on nonzero
     exit (always guard `|| true`; empty output = falsy; under `--dry-run`
     eval is NOT run and returns its own text, so every eval condition reads
     true there - test eval branches with a real link into a scratch HOME,
     `HOME=<dir> rotz --dotfiles <copy> link <dot>`); avoid template eval
     in dots that also have a `windows:` section (template renders on the
     Windows host too, where `test` doesn't exist).

### Available Template Variables

| Variable | Example Values | Use For |
|---|---|---|
| `whoami.distro` | `"Manjaro Linux"`, `"Arch Linux"`, `"Arch Linux ARM"` | Distro-specific package managers |
| `whoami.platform` | `"Linux"`, `"Windows"` | OS-level branching (rarely needed, use sections instead) |
| `env.HOME` | `/home/jan`, `/data/data/com.termux/files/home` | Termux detection |
| `env.WSL_DISTRO_NAME` | `"arch"`, unset | DEPRECATED — see WSL detection note above (use eval path check / runtime shell check) |
| `whoami.username` | `"jan"` | User-specific paths |
| `whoami.arch` | `"x86_64"`, `"aarch64"` | Architecture-specific installs |

### Key Files

- `rotz/config.yaml` — Main rotz configuration
- `install-rotz.sh` — Bootstrap script (downloads rotz binary, handles arch/OS detection)
- `distro/dot.yaml` — Core distro-level package installations
- `rotz-test/dot.yaml` — Testing configuration

### Rotz Template Examples
```yaml
# Platform-specific installations
windows:
  installs:
    cmd: scoop install yazi bottom gh lazygit bat ripgrep

linux:
  installs:
    cmd: |
      {{#if (eq whoami.distro "Arch Linux")}}
      sudo pacman -Syu --needed --noconfirm yazi bottom git
      {{/if}}
      {{#if (eq whoami.distro "Manjaro Linux")}}
      sudo pacman -Syu --needed --noconfirm yazi bottom git
      pamac install lazygit-bin
      {{/if}}

# Conditional linking for Termux vs standard Linux
links:
  config.nu: |
    {{#if (eq env.HOME "/data/data/com.termux/files/home")}}
    ~/.config/nushell/config.nu
    {{else}}
    ~/.config/nushell/config.nu
    {{/if}}
```

### Meta-Packages

Environment-level meta-packages use rotz `depends` to pull in the right set of apps per target environment. Each is a `dot.yaml` with `depends:` (additional packages) and optionally `installs.depends` (prerequisites) + `installs.cmd` (e.g. the WSL metas run `wsl-wm-switch` to set the active session); no links of their own.

| Meta-Package | Target | Depends On |
|---|---|---|
| `meta-linux` | Personal Linux (native, i3/X11) | distro, nushell, tmux, nvim, lazygit, ssh, claude, opencode, wezterm, kitty, i3, xterm, emacs, logseq, freecad, freecad-linkstage (LinkStage3, pinned AppImage unpacked into ~/.local/opt/fc-ls3), evolution, xournalpp, gallery (photo browser: release tag of the private b3tchi/gallery repo built into ~/.local/lib/gallery, `gallery` on PATH and in the app menu), annotate (image editor: crop, rotate, straighten, notes, drawing; release tag of the private b3tchi/annotate repo in ~/.local/src/annotate, `annotate` on PATH and in the app menu), navigator (terminal tree file browser in Go: release tag of the private b3tchi/navigator repo built to ~/.local/bin/navigator, on PATH and in the app menu), newspaper (Inoreader feed reader: release tag of the private b3tchi/newspaper repo in ~/.local/src/newspaper, its Mpv video plugin built there; login from gopass), week (weekly overview of Nextcloud calendars: release tag of the private b3tchi/week repo in ~/.local/src/week; login from gopass) |
| `meta-wsl-sway` | WSL (nested in Windows, Sway/WSLg) | distro, nushell, tmux, nvim, lazygit, ssh, claude, opencode, quickshell, docker + installs.depends: wsl, sway |
| `meta-wsl-i3` | WSL (nested in Windows, i3 over xrdp — adr0004) | core + st, hotkeyd, quickshell + installs.depends: wsl, i3, xrdp |
| `meta-wsl-kwi3` | WSL (nested in Windows, kwi3 over xrdp port 3392) | core + st, hotkeyd, quickshell, kwi3 + installs.depends: wsl, xrdp, kwi3 |
| `meta-native-kwi3` | Personal Linux (native), kwi3 over xrdp port 3392 | same as meta-wsl-kwi3 minus wsl, docker + installs.depends: xrdp, kwi3 |
| `meta-wsl-gnome` | WSL (nested in Windows, full GNOME over RDP — im005) | core (no quickshell) + installs.depends: wsl, gnome-rdp; installs the full `gnome` group + `gnome-shell-extension-forge` (i3-like tiling) |
| `meta-proot` | proot Arch (nested in Termux, i3/Termux:X11) | distro, nushell, tmux, nvim, lazygit, d2, ssh, opencode, pi, i3, hotkeyd, quickshell, st, xrdp |
| `meta-termux` | Termux (direct on Android, no WM) | nushell, tmux, nvim, lazygit, ssh, claude, opencode |
| `meta-windows` | Windows host (bridge for WSL) | wezterm, winterm, pwsh, powertoys, fancywm, flow-launcher, office |
| `meta-nothing` | Nothing Phone (1) on postmarketOS: device fixes + shell layer | github (ssh access to GitHub for the private repos), git (gitconfig + global ignore; installs.depends difftastic), claude (Claude Code, plugins, beads; pulls the Go wiki-oxide MCP server build), nothing-pmos (runs the nothing-pmos repo's install.sh from a clone fetched from GitHub or pushed from the dev box), clicks (Clicks keyboard hwdb + keyd), distro, fonts (Iosevka plain + Nerd Font, Architects Daughter), nushell, tmux, nvim, lazygit, gopass, logseq, radio (Spotify player + Glyph visualizer; also installs Spotify Soloist, the official headless player, from radio/soloist/), camera (builds the LibCamera QML module from the private b3tchi/libcamera-qml repo into ~/.local/lib/qml), gallery (photo browser: release tag of the private b3tchi/gallery repo built into ~/.local/lib/gallery, `gallery` on PATH, gallery.desktop in the $mod+d launcher), annotate (image editor: crop, rotate, straighten, notes, drawing; release tag of the private b3tchi/annotate repo in ~/.local/src/annotate, `annotate` on PATH and in the $mod+d launcher), navigator (terminal tree file browser in Go: release tag of the private b3tchi/navigator repo built to ~/.local/bin/navigator, on PATH and in the $mod+d launcher), quickshell (bar config; its install builds + starts qs-stats-daemon, which the phone session never gets from qs-start.sh), freecad (FreeCAD + theme, freecad-mcp addon and MCP server, Ondsel-Lens addon pointed at lens-lite), lens-lite (Lens API server for FreeCAD's Ondsel-Lens addon: builds the private b3tchi/tdpr repo, systemd user service on 127.0.0.1:3030), prusaslicer (PrusaSlicer from Flathub; X11-only, its launcher runs it under its own xwayland-satellite) (apk installs; runtime `command -v apk` check — os-release now reads "Nura edge") + installs.cmd: `rotz link firefox` + `rotz install firefox` (XDG-only profile: user.js + userChrome.css linked into Firefox's own profiles, never ~/.mozilla) |
| `meta-pipa` | Xiaomi Pad 6 tablet on postmarketOS: device fixes + shell layer + kwi3 session | github, claude (as on the phone), nothing-pmos (its sync.sh sees `xiaomi,pipa` in the device tree and runs the repo's pipa/install.sh: apk packages, logind lid fix, greeter stub, quickshell built from source, bar stats daemon), distro, nushell, tmux, nvim, lazygit, gopass, logseq, firefox, quickshell, kwi3 + installs.cmd: `rotz link foot` + `rotz link hotkeyd` (hwctl for $mod+c; links only) + `rotz link firefox` and its install again (ff as default browser), then `pipa/install.sh --user` after kwi3 (no lock screen, bar's hotkeyd path) |

Metas are FLAT: a meta lists dots only, never another meta.

Usage: `rotz install meta-linux`, `rotz install meta-wsl-i3`, etc.

WSL session choice: installing a meta-wsl-* sets that WM as the active session — its installs.cmd runs `wsl/wsl-wm-switch` (internal script, not on PATH) after links + deps land. Flip WMs by installing the other meta, never by calling the script directly (a bare service flip skips links/deps and half-switches). Exception: `meta-wsl-gnome` does NOT call `wsl-wm-switch` — it serves a headless GNOME session on its own RDP port (3390, vs xrdp 3391) and coexists alongside whichever i3/sway session is active.

Note: On a Windows + WSL setup, run `rotz install meta-windows` on the Windows side and `rotz install meta-wsl-i3` (or `meta-wsl-sway`) inside WSL.

### Legacy: `dtlf.sh`

Manual symlink script being phased out. Some apps (tigrc, fish, code, kde) are still only managed here. **Do not use for new configurations** — migrate to `dot.yaml` instead.

## Shell Configurations

### Nushell (Primary Shell)
- Main config: `nushell/config.nu`
- Environment: `nushell/env.nu`
- Application integrations:
  - `nushell/apps/carapace.nu` - Completion engine
  - `nushell/apps/starship.nu` - Prompt
  - `nushell/apps/yazi.nu` - File manager
- Custom scripts in `nushell/scripts/`
- **Git Workflow Tool (`gwt`)**: Located at `nushell/scripts/gwt/mod.nu`
  - Manages git repositories using bare repo + worktree pattern
  - Commands:
    - `gwt repo init` - Create bare repo with worktrees
    - `gwt repo get <profile> <name>` - Clone from GitHub
    - `gwt repo push <profile> <scope>` - Create and push to GitHub
    - `gwt branch create <name> <from>` - Create new worktree branch
    - `gwt branch link <name>` - Link existing remote branch
    - `gwt branch remove <name>` - Remove worktree
    - `gwt branch version` - Semantic versioning for monorepos
    - `gwt user register <profile>` - Configure SSH keys
  - Uses profiles defined in `gwt data` function for multi-account management

### Bash
- Profile: `profile` - Environment setup, PATH configuration, platform detection
- Config: `distro/bashrc` - Main bashrc with tmux integration
- Logout: `bash_logout`
- **Auto-tmux session management**:
  - `start_local_session()` - Automatically starts/attaches to tmux on shell start
  - Creates numbered sessions: `local_0`, `local_1`, etc.
  - Each session gets its own window, auto-destroys when unattached
  - `kill_local_unattached()` - Cleanup function for detached windows (logs to `~/.tmux.log`)

### Other Shells
- Fish: `fish/config.fish` - Vi mode, PyEnv integration, NNN file manager
- Zsh: Configuration in `zsh/` directory (legacy)

## Terminal & Multiplexer

### Tmux
- Config: `tmux/tmux.conf`
- **Layered Shell Architecture**:
  - **Bash** - System default shell (for compatibility; nushell not fully mature yet)
  - **Tmux lifecycle** - Managed at bash system layer via `distro/bashrc`
  - **Nushell** - Runs inside tmux for all actual work and customizations
  - Platform-specific nushell paths:
    - Termux: `/data/data/com.termux/files/usr/bin/nu`
    - Other Linux: `/usr/sbin/nu`
- Vi mode keybindings (`mode-keys vi`)
- Mouse support enabled
- 10,000 line scrollback history
- Minimal status bar: Shows session name and window info on left, nothing on right
- Window titles: Format `#S[#W]` (session[window])
- Keybindings:
  - `r` - Reload config
- Available themes in `tmux/themes/` (not currently sourced):
  - `tokionight.conf` - TokyoNight color scheme
  - `gruvbox.conf` - Gruvbox color scheme

### Terminal Emulators
- WezTerm: `wezterm/wezterm.lua`
- Windows Terminal: `winterm/`

## Neovim Configuration

### Structure
- Entry point: `nvim/init.lua` (bootstraps Lazy.nvim)
- Config files in `nvim/config/`:
  - `lazy.lua` - LazyVim setup with language/plugin imports
  - `options.lua` - Vim options
  - `keymaps.lua` - Key mappings
  - `autocmds.lua` - Autocommands
- Plugin overrides in `nvim/plugins/` (30+ files)
- Uses LazyVim as base with extensive customization

### Language Support (via LazyVim extras)
- TypeScript, JSON, Go, Nushell, Markdown, YAML, Git
- Custom language configs:
  - `nvim/plugins/lang-go.lua`
  - `nvim/plugins/lang-pwsh.lua`
  - `nvim/plugins/lang-md.lua`

### Notable Plugin Customizations
- `nvim/plugins/gp.lua` - AI integration (7370 lines)
- `nvim/plugins/hydra.lua` - Custom key chords
- `nvim/plugins/neo-tree.lua` - File explorer
- `nvim/plugins/incline.lua` - Floating statuslines

## Environment Detection

The `profile` file sets environment variables for cross-platform compatibility:
- `IS_LINUX` - Linux detection
- `IS_ANDROID` - Termux/Android detection
- `IS_WSL` - WSL detection
- `THEME` - Global theme (tokionight/gruvbox)
- `REPOS_PATH` - Repository root (`$HOME/repos`)
- `MPXR_CONFIG_PATH` - Multiplexer config path

Platform-specific logic:
- WSL: Auto-starts Docker service
- Shared shell configs loaded from `~/.shell_config/shared/`
- Conditional PATH additions for Rust, Go, .NET, MSSQL tools

## Window Manager Configurations

- **i3**: `i3/` with scripts in `i3/scripts/` (Nushell-based for disk/RAM stats)
- **KDE Plasma**: `kde/` - Konsole, KWin rules, shortcuts, themes
- **Sway**: `sway/` - Wayland compositor
- **Qtile**: `qtile/` - Python-based WM
- **Windows PowerToys**: `powertoys/` - 20+ module configs

## Development Tools

### Git
- Config: `git/gitconfig` (rotz `git` dot, linked to `~/.gitconfig`)
- Difftastic for `git diff`; `git dlog` / `git dshow` for log and show
- Difftastic as diff tool
- Vi-based diff/merge tools
- Tig config: `tigrc`

### VS Code
- Settings: `code/settings.json`
- Keybindings: `code/keybindings.json`

### Scripts
- Ubuntu post-install scripts: `scripts/ubuntu/ubuntu-core-postinstall.sh`
- Individual tool installers in `scripts/ubuntu/`

## Installation Scripts

Distribution-specific package installations are defined in `distro/dot.yaml`:
- **Windows**: Scoop-based (`scoop install yazi bottom gh lazygit bat ripgrep wezterm`)
- **Arch/Manjaro**: Pacman-based with AUR support
- **Ubuntu**: Manual scripts in `scripts/ubuntu/`

Core tools across all platforms:
- yazi (file manager)
- bottom (system monitor)
- lazygit (git TUI)
- bat, ripgrep, fd, fzf (CLI utilities)
- wezterm (terminal)
- Iosevka Nerd Font

## Workflow Patterns

### Git Repository Management (gwt)
This dotfiles repo encourages a bare repo + worktree workflow:
1. Bare repo stored in `default/` directory
2. Each branch gets its own directory as a worktree
3. SSH config managed per-profile in `~/.ssh/config.d/`
4. Supports multi-user GitHub accounts with SSH key management

### Theme Management
- Global theme variable: `THEME=tokionight` (or gruvbox)
- Theme files in respective app directories:
  - `tmux/themes/`
  - `fzf/themes/`
  - `bat/themes/`
- Neovim uses LazyVim's colorscheme system

### Cross-Platform Compatibility
- Use Handlebars templates in `dot.yaml` files for conditional logic
- Test environment variables: `IS_WSL`, `IS_ANDROID`, `IS_LINUX`
- Path handling: Windows uses backslashes in gwt branch names
- Home directory detection: `$env.HOME` vs `$env.USERPROFILE`

## Key Directories Not to Modify

- `nvim.bckp/` - Backup of old Neovim config
- `nix-config.bckp/` - Backup of Nix configuration
- `rotz-test/` - Testing area for rotz configurations

## Directories to Ignore

- `archive/` - Archived/deprecated configurations. **Do not reference, modify, or include in searches unless explicitly mentioned by the user.**

## Adding New Configurations

1. Create `dot.yaml` in the application directory
2. Define platform-specific sections: `global`, `windows`, `linux`
3. Specify `links` with Handlebars conditionals if needed
4. Add `installs.cmd` for installation commands
5. Test with rotz before committing

## Notes

- PowerShell profile is synced to OneDrive for work integration (see `dtlf.sh:113-114`)
- Carapace completions cached in `~/.cache/carapace/init.nu`
- Nushell history: 100k max, plaintext format, shared across sessions
- SSH config uses include pattern for modular per-user configs


<!-- BEGIN BEADS INTEGRATION v:1 profile:minimal hash:ca08a54f -->
## Beads Issue Tracker

This project uses **bd (beads)** for issue tracking. Run `bd prime` to see full workflow context and commands.

### Quick Reference

```bash
bd ready              # Find available work
bd show <id>          # View issue details
bd update <id> --claim  # Claim work
bd close <id>         # Complete work
```

### Rules

- Use `bd` for ALL task tracking — do NOT use TodoWrite, TaskCreate, or markdown TODO lists
- Run `bd prime` for detailed command reference and session close protocol
- Use `bd remember` for persistent knowledge — do NOT use MEMORY.md files

### Sync setup (Dolt-canonical, manual jsonl)

`.beads/config.yaml` has `no-auto-flush` and `no-auto-import` enabled. **bd auto-hooks are uninstalled by `akm bd init`** — git pull no longer touches Dolt and git commit no longer rewrites the jsonl. This eliminates the merge-clobber loop where a peer's older `.beads/issues-snapshot.jsonl` would silently revert locally-closed issues after `git pull`.

State model:
- **bd Dolt = source of truth** on each machine. Live issues (open/in_progress) exist ONLY in Dolt.
- **`.beads/issues-snapshot.jsonl` = closed-issue archive** committed to git, rewritten only by `akm bd export` or `akm bd archive create`. Closed issues only — human-readable, tool-independent history diffable next to code. Named off bd's default `.beads/issues.jsonl` watch path so bd's auto-import-on-startup doesn't fire (`export.path` config pins this).
- **Cross-machine state sync = `bd dolt push/pull`** (db-to-db; Dolt chunks ride the same GitHub repo under `refs/dolt/data`, invisible to normal git clones).

Workflow:
- After closing issues and before `git commit`: run `akm bd export` to refresh the closed-issue jsonl.
- `akm bd import` = recovery only — replays closed history into Dolt. It cannot restore live issues; those sync exclusively via `bd dolt push/pull`.
- For cross-machine sync: `bd dolt push` / `bd dolt pull` (separate from git). Pull requires a clean Dolt working set; bd's config-table churn can block it — if so, commit + pull in one SQL session against the shared server.

`.beads/interactions.jsonl` (bd's always-on audit log, no config key to disable) is symlinked to `/dev/null` by `akm bd init` — gitignored, never synced, and redundant with Dolt history + issue `close_reason`.

**Run `akm bd init` after `rotz link` on a fresh clone** (or after `bd hooks install` re-installs auto-hooks). Idempotent.

## Session Completion

**When ending a work session**, you MUST complete ALL steps below. Work is NOT complete until `git push` succeeds.

**MANDATORY WORKFLOW:**

1. **File issues for remaining work** - Create issues for anything that needs follow-up
2. **Run quality gates** (if code changed) - Tests, linters, builds
3. **Update issue status** - Close finished work, update in-progress items
4. **PUSH TO REMOTE** - This is MANDATORY:
   ```bash
   git pull --rebase
   bd dolt push
   git push
   git status  # MUST show "up to date with origin"
   ```
5. **Clean up** - Clear stashes, prune remote branches
6. **Verify** - All changes committed AND pushed
7. **Hand off** - Provide context for next session

**CRITICAL RULES:**
- Work is NOT complete until `git push` succeeds
- NEVER stop before pushing - that leaves work stranded locally
- NEVER say "ready to push when you are" - YOU must push
- If push fails, resolve and retry until it succeeds
<!-- END BEADS INTEGRATION -->
