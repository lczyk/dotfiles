# hax harness bridge

`~/.config/agents/guidance/workflow.md` is injected via hax's `system_prompt_append` and stays the shared workflow source of truth.

- `Bash` -> hax's shell-command tool. `Write` / `Edit` -> hax's file-edit tools.
- hax has no pre-tool hook api, so shared safety policy is instruction-only here (`agents/hooks/evaluate.sh` cannot run).
- hax system and developer instructions win where they conflict with a harness-specific mechanism.
