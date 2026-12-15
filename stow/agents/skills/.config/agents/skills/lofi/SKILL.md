---
name: lofi
description: >
  toggle the lofi personal writing style (lowercase, en-GB, ascii only, casual
  short forms). on by default via SessionStart / UserPromptSubmit hooks. this
  skill turns it off / on. use when the user invokes /lofi or says "lofi off",
  "lofi on", "stop lofi", "normal capitalisation".
argument-hint: "[on|off|status]"
---

lofi is the personal writing style (`~/.config/agents/styles/lofi.md`, per-turn digest `lofi-reminder.md`), injected by the claude, codex, copilot and kimi adapters. on by default, no levels.

state is the marker file `${AGENT_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/agents/state}/lofi-off` (present = off, claude / kimi badge `[x]`, absent = on, badge `[L]` when style hooks are configured).

run the matching command **before** replying -- the marker file is the toggle, and saying lofi is off without creating it changes nothing:

- `off` (`"lofi off"`, `"stop lofi"`, `"normal capitalisation"`) -- `sh -c 'd="${AGENT_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/agents/state}"; mkdir -p "$d" && touch "$d/lofi-off"'`, then stop applying lofi (normal capitalisation etc.) until turned back on.
- `on` or bare (`"lofi on"`) -- `sh -c 'rm -f "${AGENT_STATE_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/agents/state}/lofi-off"'`, then apply lofi from the next reply on (read `~/.config/agents/styles/lofi.md` if the session started with lofi off).
- `status` -- report on / off from the marker file, changing nothing.

for a standalone toggle, confirm in one short line after the command runs. if the prompt also asks another question or task, continue immediately in the newly selected style. hooks and statusline pick up the marker automatically.
