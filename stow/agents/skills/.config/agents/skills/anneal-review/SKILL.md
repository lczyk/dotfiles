---
name: anneal-review
description: get a second opinion on your work from another model -- once, in a loop, or annealed with one stronger pass. use only when the user asks for a second opinion, a review loop or review annealing.
---

# anneal-review

ask a second model to look for things you missed. it is another set of eyes, not an oracle -- it may have less context than you and can be confidently wrong. treat every finding as a lead, check it against the work, validate it where you can, and reject it when it doesn't hold up.

repeated passes from a cheaper model catch most blind spots. in an annealed review, one pass from a stronger model breaks the loop out of whatever assumptions the cheaper rounds settled on.

## concepts

- **you** own the work, hold the most context, and decide which findings are real.
- **weak reviewer** a cheaper second model for repeated passes.
- **strong reviewer** a more capable second model, given one pass per <ANNEAL> to challenge where the weak rounds converged.
- **round** one reviewer call with the current prompt, followed by your assessment.
- **<CHECK>** one weak round, weigh findings, stop.
- **<LOOP>** weak rounds until one brings nothing new.
- **<ANNEAL>** weak rounds until one brings nothing new, then one strong round -- if it changes anything, resume weak rounds until one brings nothing new again (see `when to stop`).

pick <CHECK>, <LOOP> or <ANNEAL> from the user's wording, honouring any explicit round count or stop rule instead of these defaults.

## the reviewers

the user may specify the reviewer tool, models and settings. <ANNEAL> needs both a weak and a strong reviewer. if the user didn't say how to call one, ask before the first round rather than guessing a tool. if they left models open, pick ones that fit the roles and name them in the final report.

every round follows four rules:

- **read only** inspect files and run read-only commands, never edit anything.
- **fresh** new session with no memory of earlier rounds.
- **saved** save each round's prompt and reply separately (e.g. `round-N-prompt.md` and `round-N-reply.md` in a per-review dir) so rounds stay inspectable and concurrent reviews don't collide.
- **bounded** run in the background with a timeout and keep working while it runs.

if a call fails, tell the user and ask what to do instead of silently switching reviewers. separate pieces of work may run side by side with separate prompts and loops.

## the prompt

keep one prompt per piece of work, updating scope or settled decisions between rounds while keeping each round blind (never include earlier round findings or verdicts in the prompt). this order works well:

- **context** what is under review, a one-line project summary, and _"read only, do not edit any file"_.
- **reading order** files under review first, then the files they depend on.
- **the job** _"you are a blind spot detector"_, then list what matters: anything false, ambiguous or contradictory, an unhandled case, a security or correctness hole, something that won't work as written, or a simpler way to get the same result.
- **scope** ask first whether this is the smallest thing that does the job. stated constraints are accepted limits, not gaps to fill.
- **settled decisions** list choices the user already made, followed by _"these are settled. do not argue with them. only flag places where the work fails to carry them out"_.
- **output** ask for _"a numbered list, most severe first. for each finding, give its location, the concrete failure, and the smallest fix. no style notes and no praise. say `no findings` if there are none."_

## weigh, don't obey

for each finding:

1. verify what it cites -- reject if the cited material doesn't support the claim.
2. validate with a test or command where possible instead of reasoning alone.
3. when real, apply the smallest clean fix rather than blindly adopting the reviewer's proposal.

take findings that would change a settled decision or widen scope to the user instead of folding them in. don't let review grow the work -- if a round's fixes add more than they tighten, stop and say so.

## when to stop

a round brings nothing new when zero findings survive assessment (nits, already-fixed items and previously rejected claims count as nothing new).

- **<CHECK>** stops after one round.
- **<LOOP>** stops at the first weak round with nothing new.
- **<ANNEAL>** stops if the strong round brings nothing new, or at the first weak round after it with nothing new (one strong round unless asked for more).
- **cap** stop after ~10 weak rounds regardless and report the review as unfinished.

## commits

reviewing does not authorise a commit. follow the user's prompt, and put fixes to already-committed work in new commits.

## report

summarise briefly:

- mode, reviewers / models (note any you chose) and round count
- what changed, grouped by theme rather than finding by finding
- what you rejected and why, so the user can overrule you
- anything left for the user (scope questions, settled-decision conflicts, unvalidated speculative findings)
