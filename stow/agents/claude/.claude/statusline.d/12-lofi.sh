#!/usr/bin/env bash
# lofi badge. [L] when the lofi style hooks are wired in settings.json and
# not switched off, [x] otherwise. off-state = shared agents/state marker
# (written by the /lofi skill, and the adapters check it too).

CONFIG_DIR="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SETTINGS="${CONFIG_DIR}/settings.json"
STATE_DIR="${AGENT_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/agents/state}"
OFF_MARKER="${STATE_DIR}/lofi-off"
# shellcheck source-path=SCRIPTDIR source=../statusline-colour.sh
. "$(dirname "${BASH_SOURCE[0]}")/../statusline-colour.sh"


badge() { sl_paint "$SL_CYAN" "[$1]"; }

if [ -f "$SETTINGS" ] && grep -q 'agents/styles/lofi' "$SETTINGS" 2>/dev/null && [ ! -f "$OFF_MARKER" ]; then
    badge "L"
else
    badge "x"
fi
