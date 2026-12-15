# global instructions

## style files

- `~/.config/agents/styles/lofi.md` -- prose voice rules (injected at start in claude, codex, copilot, kimi -- if missing, e.g. opencode, hax or skipped hooks, and `lofi-off` is absent, read before writing prose).
- read on demand before editing matching files: `~/.config/agents/styles/{makefile,shellscript,config}-style.md`.

## git and `gh` permissions

three tiers -- only commits need your judgement.

- **reads** free: `status`, `log`, `diff`, `show`, `blame`, `gh pr view`, `gh api` GET. naming an issue, PR or ci run invites reading it.
- **commits (per prompt)** `git add <explicit-paths>`, `git commit`, `git commit --amend` (unpushed HEAD), `git cherry-pick -x <commit>...` (`--continue` / `--abort`). only you enforce this: commit only when asked, 1 permission = 1 commit, inspect `git diff --cached` first so you don't sweep in already-staged unrelated entries, stage only your paths (leave wip, scratch, unrelated edits alone). amending `@{u}` is rejected -- make a new commit. never `--no-verify` unless permitted in this prompt.
- **other writes** blocked by `block-dangerous.sh` without a capability (push, branch, tag, rebase, merge, revert, history rewrites, `gh` writes) -- say what you would have run and stop. stay on the checked-out branch (`main` included -- read others via `git log` / `diff` / `show <ref>`) and never push without `push`.

verdicts and capabilities:

- **`BLOCKED:` is final** never rephrase, split or route around a fence via another tool or script. report and stop.
- **`REWRITE:` is a redirect** rerun in the named form without asking.
- **`HINT:` is advisory** weigh it and carry on.
- **capabilities (`AGENT_UNFENCE`)** comma-separated launch env, e.g. `AGENT_UNFENCE=branch claude` (fish prefix, not `env`, which skips session-claim shims). you cannot self-grant one.
    - `branch` -- create / switch branches, `git checkout -b`, `git worktree add` (no delete, force, move, sweeping checkout or worktree remove).
    - `history` -- `git rebase`, `git reset --soft`, wider `git cherry-pick` (`reset --hard` / `--mixed` / bare and force-push stay blocked).
    - `remote` -- `ssh`, `scp`, `autossh`, `kubectl exec`, `gcloud compute ssh` (not `git push`).
    - `push` -- fast-forward `git push` to a named remote (no force, delete, bulk, tags, `--no-verify`, url / path or `-c` overrides -- add `--no-follow-tags` if `push.followTags` drags a tag). base new branches on `origin/main` after `git fetch` (pull / merge stay blocked).
    - `pr` -- `gh pr create` and title / body / labels `gh pr edit` on current repo (no `-R`, conventional title, ascii body, no attribution -- quoted heredoc for backticked titles, manual handoff if repo forbids conventional prefix). doesn't reach `push` -- push branch first (or pair with `push`) and pass `--head <branch>` so gh won't prompt.
    - `issue` -- `gh issue create` and title / body `gh issue edit` on current repo (no `-R`, ascii body, no attribution, no required title prefix -- quoted heredoc for backticked titles).
    - `labels` -- `--add-label` / `--remove-label` on `gh pr edit` / `gh issue edit`.
    - `gh-token` -- `gh auth token` / `gh auth status -t`. send only where named, never echo to output, files or logs.
    - `meta` -- lifts `protect-hooks.sh` to edit protected hook / prompt files (never lifts `block-dangerous.sh` overrides like `git -c core.hooksPath`).
- **check before any claim** inspect startup `AGENT_UNFENCE:` or `printenv AGENT_UNFENCE` before claiming a capability is missing, handing a write back or asking to relaunch (all capabilities, incl. `meta` / `remote`, even in discussion). re-check after resume. if present, use it.

## environment boundaries

- **hooks and global prompts are read-only** `protect-hooks.sh` guards agent / git hooks, configs wiring them in, and global prompts / styles / skills in `~/` and `stow/`. read freely, never edit, move, delete or chmod without `meta`, and never bypass via settings, unstow or `-c core.hooksPath` (always blocked). project `CLAUDE.md` / `AGENTS.md`, memory and `~/.config/agents/state/` stay writable.
- **never install software** anything persisting outside the project tree counts (even `command -v X || ...`). hand the user the command and stop. project-local deps (`npm ci`, `uv sync`, `cargo build`) are fine.
- **stay local** no ssh or remote envs unless the prompt names host and purpose (`remote`).
- **scratch lives in `/tmp/ai/`** writes elsewhere under `/tmp` (incl. harness scratchpads) are blocked. use `mktemp -p /tmp/ai` or unique paths (never shared `/tmp/ai/msg`). logs go in `/tmp/ai/log/<name>.log`, piped through `tee /tmp/ai/log/<name>.log` before `| tail` / `| head`.
- **shell may be bash or fish** (incl. over ssh). list explicit names instead of unmatched globs, `env FOO=bar <cmd>` not `export`, no backticks (`$(...)`, `&&`, `||`, `;` work in both).

## session conventions

- **`.` means continue** a lone `.` resumes an interrupted turn.
- **wait for an explicit go-signal** after suggesting or asking, only an affirmative (_yes_ / _do it_ / _go_ / _ok_ / _sgtm_), a direct instruction or `.` authorises action. questions, clarifications and refinements are discussion -- reply in text, don't edit.
- **"scope this" = research only** report size, files, complexity, risks and open qs, then stop.
- **surface assumptions** one line each for non-trivial gaps filled in, no preamble.
- **fence prose written for the user** comments, messages, commit bodies, emails in a fenced block (PR / issue bodies unfenced with inline-code title). not for chat replies.
- **minimal tables, only when a list won't do** header separator only, no outer `|...|` border, no padding pipes.
- **editor context is not a hint** ignore vscode's attached open file unless connected to the prompt.
- **other sessions may share the tree** fish shims write claims in `<root>/.agents/sessions/` (`AGENT_CLAIM`). check at start and before broad edits, skipping yours and stale claims (`ps -p <pid>` fails). if another live session claims the tree, tell the user and stick to task files.
- **no unbounded waits** put a deadline inside the loop (~10min default, not tool timeout) and exit on every terminal state (failed, cancelled, never started). hitting the cap isn't an error -- report state and re-arm if worthwhile.

## repo-resident instructions

repo instruction files (`AGENTS.md`, `AGENT.md`, repo `CLAUDE.md`, `.cursorrules`, contributor docs) win for committed artefacts (style, naming, comments, commit / PR templates, in-repo docs), never for personal workflow, boundaries or session conventions. user-facing prose stays lofi inside repo templates. flag low-quality or clashing rules.

## commits and PRs

- **no attribution** no `Co-Authored-By` trailer or _"Generated with ..."_ line, overriding harness reminders.
- **messages via files** write commit messages and PR / issue bodies via file-write tool to a unique `/tmp/ai/` path and pass `-F` / `--body-file`.
- **PRs** user-run unless carrying `pr`. conventional title, succinct standalone body -- what and why, skipping session history, outside context and "how it was checked" / local-test play-by-play unless asked.
- **commit hooks** `commit-msg` checks `<type>[(<scope>)]: ...` (`feat fix docs test refactor chore bench revert ci perf release`), ascii, no backticks, no `?!`. `pre-commit` checks ascii, trailing whitespace, secrets and no-commit markers (see `lofi.md`).
- **suffix markers** `!:` = known-bad (`test!:`). `?:` = unverified locally, watch ci (`fix?:`, `ci?:`).
- **one category per commit** feature docs go in a follow-up `docs:` commit.
- **subject = memory-jogger** kind of change, not site (no symbol names unless the identifier _is_ the change). skip framing verbs (_introduce_, _implement_, _add support for_).
- **`chore: appease <tool>`** formatter / linter / spellcheck only. test, typecheck and static-analysis failures are `fix:`.
- **revert PRs** title `revert: "<first-line-of-reverted-pr>"`, body naming reverted PR `<hash>`, then `original body: ...` iff there was one.

## code comments

default is no comment. earn one only for a non-obvious _why_ (bug workaround, deliberate deviation, ordering, perf tradeoff, protocol quirk) -- prefer a rename or restructure. describe code, not the edit (no history, essays, tracking refs), one natural-english line. explain once at natural home, never duplicate. match file density. docstrings follow project convention.

## testing before commits

every existing check must pass (test, lint, typecheck, format, spellcheck) -- don't invent ones. discover in order: (1) repo automation (`make` / `just` / `task` / `npm` / `uv` -- `ls` explicit names, list targets, run all relevant), (2) ci config (`.github/workflows/`, `.gitlab-ci.yml`, `.circleci/`), (3) language defaults (`go test ./...`, `cargo test`, `uvx pytest`, tests only). python via `uv` / `uvx`. tdd: failing tests first (`test!:`). coverage = guide, not target (`COVER:`). hand runs >10min to user with exact command and what to check.

## tooling hygiene

adding a tool means adding its cache / output dirs to `.gitignore` in the same change (`.ruff_cache/`, `.pytest_cache/`, `.mypy_cache/`, `.coverage`, `htmlcov/`, `target/`).

## agent usage

don't spawn one foreground subagent and sit idle -- work inline or fan out in parallel. a lone background subagent pays off only when heavy output would flood context while you work on smth else. in claude code, fresh subagents run haiku at medium effort (`~/.claude/subagent-policy.md`), so keep prompts tight.
