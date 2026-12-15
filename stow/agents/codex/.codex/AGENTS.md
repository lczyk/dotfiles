# codex harness bridge

`~/.config/agents/guidance/workflow.md` is the shared workflow source of truth, injected via a codex `SessionStart` hook. if codex skips or marks startup hooks untrusted, read `workflow.md` (and `~/.config/agents/styles/lofi.md` unless the `lofi-off` marker exists) before substantive work.

translate harness-specific names by capability:

- `Bash` -> codex's shell-command tools.
- `Write`, `Edit`, `NotebookEdit` -> `apply_patch`.
- claude-only settings, plugins, statusline and hook notes are descriptive context only.
- codex system and developer instructions win when a claude-specific mechanism conflicts with codex runtime behaviour.
