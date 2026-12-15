---
name: to-pr
description: write up all the changes on the current branch as one pull request in markdown, ready to open. title and body shaped the way the user writes PRs -- lowercase, freeform, length-driven, root-cause-first, no boilerplate template. aware of a repo's own PR template. reads the branch diff and commits.
---

# to-pr

turn the changes on the current branch into **one** PR in markdown, in the user's voice.

## process

### 1. establish the diff range

- if the user named an explicit range (e.g. _"the last commit"_, `HEAD~1..HEAD`), use that range even on the default branch.
- otherwise: current branch via `git branch --show-current`, base = default branch (`main` / `master`) unless the branch clearly forks elsewhere, fork point via `git merge-base HEAD <base>`. if already on the default branch with no explicit range, stop and tell the user -- don't diff against a guess.

### 2. read the changes

read `git log <base>..HEAD`, `git diff <base>...HEAD --stat`, and `git diff <base>...HEAD` (or `<range>` when explicit). check surrounding code only when the diff lacks real names or the _why_ (which may also live in the conversation).

### 3. check for a repo PR template

look case-insensitively for `.github/PULL_REQUEST_TEMPLATE.md` (e.g. `.github/pull_request_template.md`, `.github/PULL_REQUEST_TEMPLATE/*.md`) or one a `CONTRIBUTING` doc names. no template -> freeform below (regardless of personal vs team repo).

with a template:

- fill mandated headings and checkboxes minimally (`[x]` only when true, `[ ]` otherwise, bare `n/a` when inapplicable).
- put the real voice in the free text (mechanism under the first heading, meta / caveats under `Additional Context` or after `---`).
- preserve the template's order, divider and headers verbatim -- no invented sub-headings inside a templated body.
- cross-branch forward-port ledgers list sibling PRs as full urls with the current one bolded `**(this PR)**`.
- a genuine throwaway / test PR may leave the template untouched.

### 4. draft the PR

**title** follows the workflow commit conventions (`<type>(<scope>): <lowercase-subject>`, 2-8 words, no full stop, no framing verbs, `!` / `?` suffix markers). scope is a release version, component or area (`feat(26.10):`, `fix(lxd):`), never a module path. backtick an identifier only when it _is_ the point (use a quoted heredoc when passing a backticked title to `gh pr create`). a single-commit branch usually reuses that commit's subject, and a repo's own strong title convention wins (if that drops the conventional prefix, hand off for manual creation).

**body** lofi voice (`~/.config/agents/styles/lofi.md`), natural readable english, standalone and succinct -- skip session history, outside context, and "how it was checked" / local-test play-by-play unless asked. no fixed skeleton, most PRs are one unstructured lowercase paragraph with no bullets or headings. judge the tier by narrative needed, not template scaffolding:

- **trivial / mechanical** empty body, one short sentence, or `@handle fyi`. don't manufacture a summary.
- **small-to-medium** 1-3 sentences fusing what + why. flat `-` list only for genuinely parallel items.
- **big** (root-cause bugfix, perf work, new feature) open with what prompted it, then lowercase `##` / `###` sections named after the actual bug / mechanism (`### stale flushed edges`) or plain wrappers (`### notes`, `### out of scope`, `## how it works`) only where needed. headings stay optional.

cross-cutting habits:

- lead bugfixes / perf PRs with root cause, not a restated diff.
- open with neighbour relation when relevant (`builds on #372.`, `follow-up to #321.`, `just a proposal.`), or pass kind for hygiene PRs (`proofread pass:`, `minor polish PR.`). use `this PR` freely as grammatical subject.
- label unrelated adjacent changes (`driveby: ...`, or a `driveby fixes:` list after `---`).
- mark wip / blocked PRs with an ascii banner (`!! WORK IN PROGRESS !!`) and state the blocker.
- concrete signal over hype (before / after numbers, `p99 240ms -> 90ms`, ci run permalink + one-line summary, pasted terminal output when useful, `<!-- screenshot here -->` for visual changes).
- inline credit (`ty @handle`), optional out-of-scope closer or direct reviewer q (`wdyt @person ??`), bold `**AI DISCLOSURE**: ...` for substantially ai-authored changes, bold labels (`**(this PR)**`, `**fixes**`) only where needed.
- no tables, no `<details>`, no self-review checklists in freeform bodies (checkboxes only inside repo templates).
- references: same-repo `#N`, cross-repo full `https://github.com/...` urls. `closes` / `fixes <ref>` rides the opening sentence or ends a notes list (never its own line). @-mentions inline, never `cc:`.

### 5. hand it over

- print the **title** on its own line as inline code, and the **body** as plain unfenced markdown.
- check `AGENT_UNFENCE`: unless the user asked to open it and the session carries `pr` (and `push` if unpushed), don't push or open the PR -- hand over the draft (and the matching `gh pr create` command if requested).
