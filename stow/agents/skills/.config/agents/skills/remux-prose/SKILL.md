---
name: remux-prose
description: repackage comments, docs and other prose so they read like a person wrote them -- plain, consistent and said once -- without changing what they claim. use when the user asks to remux, normalise, tighten, dedupe or trim prose or comments, to make them more readable, natural, human or succinct, or to check whether the prose in a file, PR or repo reads well.
---

# remux-prose

make prose plain, consistent and quick to grasp on a first read -- comments, docs, readmes, descriptions and PR text. leave every fact a reader needs present and true, usually in fewer words and fewer comments.

prose passes rarely fail on style. they fail by reading smoothly while becoming wrong, so put most of your effort into checking meaning against the code.

## edit or report

- **asked to change it** (_"remux"_, _"normalise"_, _"tighten"_, _"make it readable"_, _"dedupe"_) edit the files, then report.
- **asked about it** (_"check"_, _"is this ok?"_, _"any suggestions?"_) report findings with proposed wording and stop without editing.
- **the user's own writing** (blog post, article, message) keep their voice -- fix typos, flag what is hard to follow, and reword only if asked.

## scope

use the files or area the user names (_"this PR"_ means files changed on the branch, _"here"_ means the cwd). skip vendored or generated files, upstream-synced copies and licence text.

touch prose only. leave code, config values and the strings a program prints alone unless the user also asked for code cleanup. when they did, prefer a clearer name or layout over a comment -- otherwise note useful renames in the report.

## process

1. **read first** read all prose in scope and the code it describes before editing. duplicates and drifting terms only show up across files.
2. **classify** sort each comment or paragraph into keep, reword, move or cut. if it already reads well, leave it alone.
3. **edit in place** work on one paragraph or comment at a time. never rewrite a doc from memory or a summary, since that is how agents invent behaviour and drop details.
4. **check the meaning** audit your diff hunk by hunk (see below).
5. **verify** run the project's checks and confirm that code-file diffs touch comments only (unless code cleanup was requested).

## what to cut or move

- **obvious** restates the code, symbol name or next line (`# set bash options` above `set -eux`).
- **duplicated** keep one full explanation at its natural home (next to the code or in the doc a reader opens first). merge any unique detail from copies before cutting them, then leave a one-line pointer or nothing.
- **history and narration** how the code evolved or what was tried. keep only why an obvious alternative fails, stated as a present fact.
- **stale** contradicts the code or refers to removed symbols. fix from the code, not from other prose.

never add comments to fill gaps. if a missing _why_ matters, put it in the report.

## what makes it readable

- **name the thing** replace `it`, `that one`, `the first` and `there` whenever the reader has to look back to resolve them.
- **one term, one voice** use the same name for the same concept across the file or doc set, and keep tense, person and casing consistent with the rest of the project.
- **why before how** state the problem and why it matters before listing steps.
- **one idea per sentence** split stacked clauses, but keep full natural sentences rather than clipped fragments.
- **plain words, direct order** if a sentence takes two reads, rewrite it the way you'd say it out loud.
- **drop stiff and llm phrasing** cut filler, hype and framing openers (_"it's worth noting"_, _"fundamentally"_), replace _"serves as"_ / _"represents"_ with _"is"_, and drop trailing `-ing` clauses (_"..., ensuring X"_).
- **group cleanly** give unrelated points their own paragraph, bullet or heading, and keep each exception next to the rule it qualifies.

before and after:

- `seccomp refuses with the first, apparmor with the second` -> `seccomp denies mount() with EPERM, apparmor with EACCES`
- `adds what else a build needs` -> `installs extra build dependencies`
- `needs every build, so a release never lacks a platform` -> `wait for all builds so no platform is missing from the release`
- `it's worth noting that this cache serves as a fallback, ensuring reads still succeed when the primary store is down` -> `this cache is a fallback so reads still work when the primary store is down`

## check the meaning

review the diff hunk by hunk in both directions:

- **added or stronger claims** verify every new fact or stronger quantifier (`all`, `never`, `only`) against the code. if the code doesn't prove it, go back to what the old text said.
- **removed facts** every dropped detail must be obvious from the code or live at a specific place you can name. otherwise restore it in shorter form.
- **high-risk details** watch for dropped security notes, limits, failure behaviour, qualifiers (`only when`, `unless`), unverified / unbuilt caveats, and why a call, flag or value exists.
- **verbatim tokens and terms** copy symbol names, flags, example configs / policies (including every rule in them) and literal escapes like `\n` unchanged. don't collapse two domain terms into one unless the code treats them as the same thing.

for spec rewrites or passes over ~20 files, work in batches and suggest a second reader (`/anneal-review`) who gets the diff and looks only for changed meaning and lost facts.

## report

keep it short:

- what moved and where it lives now
- terms or conventions normalised across files
- facts dropped on purpose and stale claims fixed
- left for the user -- renames, missing _why_ notes, unconfirmed claims

don't commit unless asked.
