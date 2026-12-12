#!/bin/sh
# Move Claude Code agent-team teammate panes out of window $1 into their own
# windows ("tabs"). Claude creates a teammate as `split-window ... cat`, then
# `respawn-pane -k` with the real command (carrying
# CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1), then `select-layout`; tmux has no
# after-respawn-pane hook, so tmux.conf runs this from after-select-layout.
# Only panes whose start command carries the marker move; break-pane keeps the
# pane id, which is how Claude addresses its teammates.
# Each moved pane is also pinned (@pinned 1): tmux-cleanup kills every window
# no client is viewing unless it holds a pinned pane, and a teammate's tab is
# never viewed, so without the pin the teammate dies at the next view change.
[ -n "$1" ] || exit 0
tmux list-panes -t "$1" -F '#{pane_id} #{pane_start_command}' 2>/dev/null |
  grep -F 'CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS=1' | cut -d' ' -f1 |
  while read -r p; do
    tmux set-option -p -t "$p" @pinned 1
    tmux break-pane -d -s "$p" -n agent
  done
