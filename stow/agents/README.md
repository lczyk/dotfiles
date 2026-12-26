# agent harnesses

claude code is the primary harness. harness-neutral sources live in
`stow/agents/` and install under
`~/.config/agents/`. the claude, codex, copilot, hax, opencode and pi
packages sit beside them in `stow/agents/` and are thin adapters around them:

- `agents/guidance` -- workflow rules.
- `agents/styles` -- lofi and language-specific style guides.
- `agents/skills` -- portable skills and their licence notices.
- `agents/state` -- runtime state (the `lofi-off` marker), created on demand and
  not tracked.
- `agents/hooks` -- shared safety hooks.

every shared skill is symlinked into the claude, codex, copilot, hax and pi skill
dirs, and `tests/agents/shared-assets.bats` fails when one is missing.
status lines, hook definitions, and plugin implementations remain
harness-specific.

the git hooks treat agent sessions more strictly than human ones (`pre-push`
blocks agents outright unless the session carries `AGENT_UNFENCE=push`, and
then allows fast-forward branch pushes only; `pre-commit` and `commit-msg`
reject rather than warn).
they detect that via `AGENT_SESSION=1`, which the claude and codex configs
inject into spawned shells, falling back to the native `CLAUDECODE`,
`COPILOT_CLI` (copilot sets it in the shells it spawns) and `OPENCODE_PID`
markers.

`workflow.md` reaches each harness through that harness's native instruction
path: `~/.claude/CLAUDE.md`, `~/.copilot/copilot-instructions.md` and
`~/.config/opencode/AGENTS.md` are all symlinks to it. codex gets it from its
`SessionStart` hook, and `~/.codex/AGENTS.md` is only a bridge that maps tool
names and says what to read if the hook didn't run. hax takes it through
`system_prompt_append`, with a bridge of its own. the opencode link is deliberate
rather than redundant -- without it opencode falls back to reading
`~/.claude/CLAUDE.md`, a migration-compat path that
`OPENCODE_DISABLE_CLAUDE_CODE` switches off.

safety policies use a harness-neutral request/verdict contract through
`~/.config/agents/hooks/evaluate.sh`. each harness adapter normalizes its native
tool payload, invokes the evaluator, then translates a denial into that
harness's blocking mechanism. claude and codex share one bash adapter,
`agents/hooks/adapter.sh`, and the policies, git hooks and unfence badge share
their helpers through `agents/hooks/lib.sh`, which every caller loads
fail-closed. shared policies take no harness payload fields and make no
harness-specific exit-code assumptions; harness names appear in them only as
data -- the config paths `protect-hooks.sh` guards and the session markers the
git hooks read.

## claude

### settings churn

claude-code rewrites transient keys (`effortLevel`, `model`, `skipWorkflowUsageWarning`, `theme`, `tui`, `voice`, `voiceEnabled`) back into the stowed `stow/agents/claude/.claude/settings.json`, which used to cause git churn and stash conflicts. a `claudecfg` git clean filter strips those keys from the tracked version while leaving your live file untouched. per-model `effortLevel` values are also stripped, except for `claude-haiku-5-5`; `maxEffortLevel` and other per-model settings stay tracked:

- filter def: `[filter "claudecfg"]` in `stow/common/git/.config/git/config` (`jq -S`, sorted so key-reordering can't churn either).
- `.gitattributes` (repo root) maps `settings.json` to the filter.

to add a newly-discovered transient key: append it to the `del(...)` list in the
filter def, then `make normalize` and commit. the make target is idempotent --
it restages each filtered agent settings/config file whole, so unrelated
working-tree edits in them get staged too; a no-op if already clean.

caveat: needs `jq`, and the filter def must be live (`make stow`) before committing that file from a fresh machine. the filter is marked `required`, so a missing def hard-fails `git add` rather than silently staging the raw file with the transient keys still in it.

### model fallback

`switchModelsOnFlag` in `stow/agents/claude/.claude/settings.json` controls automatic model fallback when a safety classifier flags a request. `true` retries on the fallback model without asking; `false` asks first in interactive sessions. it does not affect manual `/model` switching.

## codex

the codex stow package manages `~/.codex/AGENTS.md`, `~/.codex/hooks.json`,
`~/.codex/skills/`, and `~/.codex/config.toml`. codex writes machine-local
project trust, tui onboarding state, hook trust hashes, and the `/model` picker
choice into the live config.
the `codexcfg` git clean filter (also `required`, same hard-fail guarantee as
`claudecfg`) removes those from the committed version while retaining them in
the live file. run `make normalize` after adding another transient table to the
filter. it is a denylist: a transient table codex invents later ships to the
repo by default until added to the filter.

after `make stow`, start codex and open `/hooks` to review and trust the stowed
hook definitions. codex records trust against each definition's hash, so repeat
that review after hook configuration changes.

caveat: there is no smudge filter, so any checkout that rewrites `config.toml`
(`git checkout` / `restore` / `stash pop`) replaces the live file with the
stripped version -- project trust, hook trust hashes, and the model pin are
lost. codex re-prompts for trust; harmless but noisy.

## copilot

the copilot stow package manages `~/.copilot/copilot-instructions.md`,
`~/.copilot/skills/`, `~/.copilot/hooks/`, and `~/.copilot/settings.json`.
instructions and skills are symlinks to their canonical shared sources.
copilot-specific hooks translate native `preToolUse` requests and inject lofi
and the session's capabilities at `sessionStart`.

the copilot cli documents `userPromptSubmitted` as `Output processed: No`, so
`sessionStart` is the sole context-injection point. the per-turn lofi digest
claude and codex receive has no copilot equivalent, so nothing there should emit
`additionalContext`.

copilot owns the rest of `~/.copilot`: auth and installed-plugin state in
`config.json`, permissions, sessions, logs, databases, and plugin data remain
machine-local and untracked. user-facing theme and footer preferences live in the
tracked settings file, which also disables automatic `Co-authored-by` trailers.

copilot rewrites transient and potentially machine-local keys into the live
settings file. the `copilotcfg` git clean filter (`jq -S`, also `required`, same
hard-fail guarantee as `claudecfg`) commits only the explicit `footer`,
`includeCoAuthoredBy`, and `theme` allowlist while leaving the live file
untouched. this keeps future proxy urls, commands, paths, and other unknown keys
out of git by default. run `make normalize` after adding another stable
preference to the filter's allowlist. `theme` is deliberately kept (set it off
`github` for a transparent, terminal-native background -- github theme forces
an opaque bg via OSC 11).

hook configuration is read at copilot startup; use `/restart` after hook
changes. skills can be refreshed in-session with `/skills reload`. use
`/instructions`, `/skills list`, and `/env` to inspect the loaded instruction,
skill, and hook sources.
