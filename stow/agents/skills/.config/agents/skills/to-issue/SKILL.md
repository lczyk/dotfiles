---
name: to-issue
description: convert the most recent conversation subject -- a researched bug, enhancement or task -- into one well-formatted issue in markdown, ready to post. title and body shaped the way the user writes issues -- lowercase, freeform, repro-first, no boilerplate template. aware of a repo's own issue form.
---

# to-issue

turn what we just researched into **one** issue in markdown, in the user's voice.

## process

### 1. pick the subject

only the **most recent** conversation subject. if unclear or multiple distinct issues came up, ask instead of guessing. if the user passed a path, issue number or url, read it in full as the subject.

### 2. get the facts right (optional)

check the relevant code lightly if needed so names and current state are exact -- not a full audit.

### 3. check for a repo issue form

inspect `.github/ISSUE_TEMPLATE/` rather than assuming (forms are often bug-report-only).

with a form: fill required sections tersely, tick only literally true boxes, keep real voice in free text, add no invented sub-headings, and leave template html comments intact.

no form -> freeform below (regardless of personal vs upstream repo).

### 4. draft the issue

**title** lowercase, no full stop, one clause under ~10 words, symptom- or action-first. backtick commands, flags, filenames, packages and symbols.

- prefix matches the repo's recent issues: `bug:` (not `fix:`), `feat:` / `enhancement:`, `ci:`, `chore:`, `docs:`, `nit:` / `nitpick:`. optional `?:` when validity is uncertain (`bug?: ...`).
- optional scope in parens (`bug(26.10):`, `feat(testing):`) on shared / work repos, almost never on personal or upstream repos.

**body** lofi voice (`~/.config/agents/styles/lofi.md`), natural readable english, standalone and succinct (ascii applies to your prose -- pasted transcripts, logs and ui strings keep their glyphs for manual paste, or get transliterated to ascii when posting via `gh issue create`). no fixed template, default is short (2-4 lines for `nit:` / `enhancement:`, short paragraph + evidence for `bug:`, longer for `ci:` logs).

- open directly on the symptom or current behaviour (`at the moment ...`, `atm ...`), no greeting or preamble. standing ask modal: `we should ...`.
- add a provenance line when identifiable (`raised here: <url>`, `spotted while reviewing #171`).
- make evidence load-bearing:
    - fenced pasted log / error / terminal transcript, or minimal runnable repro (`mwe.py` / failing test)
    - show expected-vs-actual inline in output or a comment (`# None None, expected 512 512`), never separate expected / actual headings
    - ci run permalink + excerpt, `<!-- screenshot here -->` for visual bugs, `>` blockquote for upstream excerpts, version / env (`--version` + commit) only when relevant
- numbered repro steps only when reaching the failure takes a sequence.
- keep unverified root-cause guesses hedged (_i think_, _looks like_, _unsure_, trailing `?`).
- put fix ideas / open qs last (e.g. `## fix ??`, `possible fixes:`, or a short `diff` fence).
- links: one inline (`see https://...`), several as bare urls under `### see also` or `related to:`. bold `**(this issue)**` in sibling lists.
- headings only when the body genuinely needs sectioning (lowercase, topic-named or plain generic). never inflate one-liners into paragraphs.
- references: same-repo `#N`, cross-repo full urls, never `closes #` / `fixes #`. @-mentions inline for credit or direct asks. tables only for a real matrix, `<details>` only for long dumps in external trackers.

### 5. hand it over

- print the **title** on its own line as inline code, and the **body** as plain unfenced markdown.
- check `AGENT_UNFENCE`: unless the user asked to post it and the session carries `issue`, don't post -- hand over the draft (and the matching `gh issue create` command if requested).
