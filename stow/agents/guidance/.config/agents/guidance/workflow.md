# global instructions

## style files

- `~/.config/agents/styles/lofi.md` -- prose voice rules (injected at start in claude, codex, copilot -- if missing, e.g. opencode, hax or skipped hooks, and `lofi-off` is absent, read before writing prose).
- read on demand before editing matching files: `~/.config/agents/styles/{makefile,shellscript}-style.md`.

## git and `gh` permissions

three tiers -- only commits need your judgement.

- **reads** free: `status`, `log`, `diff`, `show`, `blame`, `gh pr view`, `gh api` GET. naming an issue, PR or ci run invites reading it.
- **commits (per prompt)** `git add <explicit-paths>`, `git commit`, `git commit --amend` (unpushed HEAD), `git cherry-pick -x <commit>...` (`--continue` / `--abort`). only you enforce this: commit only when asked, 1 permission = 1 commit, inspect `git diff --cached` first so you don't sweep in already-staged unrelated entries, stage only your paths (leave wip, scratch, unrelated edits alone). amending `@{u}` is rejected -- make a new commit. never `--no-verify` unless permitted in this prompt.
- **other writes** blocked by `block-dangerous.sh` without a capability (push, branch, tag, rebase, merge, revert, history rewrites, `gh` writes) -- say what you would have run and stop. stay on the checked-out branch (`main` included -- read others via `git log` / `diff` / `show <ref>`) and never push without `push`.

verdicts and capabilities:

- **`BLOCKED:` is final** never rephrase, split or route around a fence via another tool or script. report and stop.
- **`REWRITE:` is a redirect** rerun in the named form without asking.
- **`HINT:` is advisory** weigh it and carry on.
- **capabilities (`AGENT_UNFENCE`)** comma-separated launch env, e.g. `AGENT_UNFENCE=branch claude` (fish prefix, not `env`, which skips the fish wrappers). you cannot self-grant one. known names: `branch`, `history`, `remote`, `push`, `pr`, `issue`, `labels`, `gh-token`, `meta`. the session-start `AGENT_UNFENCE:` line explains the granted ones. for the others (or if that line is missing), read `~/.config/agents/hooks/session-capabilities.sh`.
- **check before any claim** inspect startup `AGENT_UNFENCE:` or `printenv AGENT_UNFENCE` before claiming a capability is missing, handing a write back or asking to relaunch (all capabilities, incl. `meta` / `remote`, even in discussion). re-check after resume. if present, use it.

## environment boundaries

- **hooks and global prompts are read-only** `protect-hooks.sh` guards agent / git hooks, configs wiring them in, and global prompts / styles / skills in `~/` and `stow/`. read freely, never edit, move, delete or chmod without `meta`, and never bypass via settings, unstow or `-c core.hooksPath` (always blocked). project `CLAUDE.md` / `AGENTS.md`, memory and `~/.config/agents/state/` stay writable.
- **never install software** anything persisting outside the project tree counts (even `command -v X || ...`). hand the user the command and stop. project-local deps (`npm ci`, `uv sync`, `cargo build`) are fine.
- **stay local** no ssh or remote envs unless the prompt names host and purpose (`remote`).
- **scratch lives in `/tmp/ai/`** writes elsewhere under `/tmp` (incl. harness scratchpads) are blocked. use `mktemp -p /tmp/ai` or unique paths (never shared `/tmp/ai/msg`). logs go in `/tmp/ai/log/<name>.log`, piped through `tee /tmp/ai/log/<name>.log` before `| tail` / `| head`.
- **share reusable tools in `/tmp/ai/bin/`** before writing a general helper, check `head -3 /tmp/ai/bin/*`, and read a tool before running it. add one only if it would help in an unrelated repo: descriptive name, takes args, no hardcoded paths, usage comment at the top. call by full path, never edit an existing one in place. task-specific scripts stay out.
- **small shell commands** one step per command, short enough to review at a glance. write files with the file-write tool, never a heredoc. run independent steps as parallel calls.
- **shell may be bash or fish** (incl. over ssh). list explicit names instead of unmatched globs, `env FOO=bar <cmd>` not `export`, no backticks (`$(...)`, `&&`, `||`, `;` work in both).

## session conventions

- **`.` means continue** a lone `.` resumes an interrupted turn.
- **wait for an explicit go-signal** after suggesting or asking, only an affirmative (_yes_ / _do it_ / _go_ / _ok_ / _sgtm_), a direct instruction or `.` authorises action. questions, clarifications and refinements are discussion -- reply in text, don't edit.
- **"scope this" = research only** report size, files, complexity, risks and open qs, then stop.
- **surface assumptions** one line each for non-trivial gaps filled in, no preamble.
- **follow rules silently** never cite, quote or credit a rule or instruction you followed (_"per your rules"_, _"as you asked"_, _"since you only asked for X"_, _"no attribution trailer"_). say what you did or left undone and stop there. name a rule only when it blocked you, clashed with another, or you bent or broke it.
- **fence prose written for the user** comments, messages, commit bodies, emails in a fenced block (PR / issue bodies unfenced with inline-code title). not for chat replies.
- **minimal tables, only when a list won't do** header separator only, no outer `|...|` border, no padding pipes.
- **editor context is not a hint** ignore vscode's attached open file unless connected to the prompt.
- **no unbounded waits** put a deadline inside the loop (~10min default, not tool timeout) and exit on every terminal state (failed, cancelled, never started). hitting the cap isn't an error -- report state and re-arm if worthwhile.

## repo-resident instructions

repo instruction files (`AGENTS.md`, `AGENT.md`, repo `CLAUDE.md`, `.cursorrules`, contributor docs) win for committed artefacts (style, naming, comments, commit / PR templates, in-repo docs), never for personal workflow, boundaries or session conventions. user-facing prose stays lofi inside repo templates. flag low-quality or clashing rules.

## commits and PRs

- **no attribution** no `Co-Authored-By` trailer or _"Generated with ..."_ line.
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

don't spawn one foreground subagent and sit idle -- work inline or fan out in parallel. a lone background subagent pays off only when heavy output would flood context while you work on smth else.
