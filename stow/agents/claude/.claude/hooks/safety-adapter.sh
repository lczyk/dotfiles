#!/usr/bin/env bash
# Claude PreToolUse hook. the shared adapter next to the agent policies owns
# the payload and verdict translation; found through this file's real path,
# then through the installed dir.

adapter="$(dirname "$(readlink -f "$0")")/../../../hooks/.config/agents/hooks/adapter.sh"
[ -r "$adapter" ] || adapter="$HOME/.config/agents/hooks/adapter.sh"
[ -r "$adapter" ] || { echo "BLOCKED: agents/hooks adapter.sh not found (stow agents/hooks)" >&2; exit 2; }
exec bash "$adapter" claude "$@"
