---
name: anneal-review
description: get a second opinion on your work from another model -- once, in a loop, or annealed with one stronger pass. use only when the user asks for a second opinion, a review loop or review annealing.
---

# anneal-review

ask a second model to look for things you missed. it is another set of eyes, not an oracle. it might have less context than you do, and it may be confidently wrong. treat every finding as a lead. check it against the work, validate it when you can, and reject it when it doesn't hold up.

repeated passes from a cheaper model usually catch most blind spots. in an annealed review, one pass from a stronger model helps break the loop out of whatever assumptions the cheaper rounds settled on.

## concepts

- **you** are the agent using this skill. you own the work, have the most context, and decide which findings are real.
- a **weak reviewer** is a cheaper second model used for repeated passes. its value is a different perspective, not automatic correctness.
- a **strong reviewer** is a more capable, more expensive second model. it gets one pass per <ANNEAL> to challenge whatever the weak rounds converged on.
- a **round** is one call to a reviewer with the current prompt, followed by your assessment of its findings.
- **<CHECK>** runs one weak round, weighs the findings, and stops.
- **<LOOP>** runs weak rounds until one produces nothing new.
- **<ANNEAL>** runs weak rounds until one produces nothing new, adds one strong round, then resumes weak rounds until one produces nothing new again.

choose <CHECK>, <LOOP> or <ANNEAL> from the user's wording. if they give a round count or stop rule, use that instead of the defaults below.

## the reviewers

the user may tell you how to call the reviewer, which model to use, and what settings it needs. <ANNEAL> requires both a weak and a strong reviewer. if the user doesn't say how to call one, ask before the first round rather than guessing a tool. if they leave the model open, choose one that fits the role and name it in the final report.

however the reviewer is called, every round follows four rules:

- **read only** the reviewer may inspect files and run read-only commands, but must never edit anything.
- **fresh** start a new session with no memory of earlier rounds.
- **saved** write the prompt and reply to files so the rounds can be compared and the user can inspect them.
- **bounded** a round may take several minutes, so run it in the background with a timeout and keep working while it runs.

if a call fails, tell the user and ask what to do instead of silently switching reviewers. separate pieces of work may run side by side, each with its own prompt and loop.

## the prompt

keep one prompt per piece of work and update it between rounds. this order tends to work well:

- **context** say what is under review, describe the project in one line, and include _"read only, do not edit any file"_.
- **reading order** list the files under review first, followed by the files they depend on.
- **the job** say _"you are a blind spot detector"_, then spell out which findings matter here: something false, ambiguous or contradictory; an unhandled case; a security or correctness hole; something that won't work as written; or a simpler way to get the same result.
- **scope** ask first whether this is the smallest thing that does the job. constraints already stated by the work are accepted limits, not gaps to fill.
- **settled decisions** list the choices the user has already made, followed by _"these are settled. do not argue with them. only flag places where the work fails to carry them out"_.
- **output** ask for _"a numbered list, most severe first. for each finding, give its location, the concrete failure, and the smallest fix. no style notes and no praise. say `no findings` if there are none."_

## weigh, don't obey

treat findings as leads, not instructions. for each one:

1. check what it cites. if the cited material doesn't support the claim, reject the finding.
2. validate it with a test or command where possible instead of relying on reasoning alone.
3. if the finding is real, look for the smallest clean fix rather than automatically taking the reviewer's suggestion.

then either fix it or reject it. if it would change a settled decision or widen the scope, take it to the user instead of folding it into the work.

don't let the review grow the work. a missing limit usually needs one line, not new machinery. if a round's fixes add more than they tighten, stop and say so.

## when to stop

a round brings nothing new when none of its findings survives your assessment. a round containing only nits, already-fixed issues or previously rejected claims therefore counts as nothing new.

- **<CHECK>** stops after its single round.
- **<LOOP>** stops at the first weak round that brings nothing new.
- **<ANNEAL>** stops if the strong round brings nothing new, or at the first weak round after it that brings nothing new. use only one strong round unless the user asks for another.
- **cap** stop after about 10 weak rounds regardless, and report the review as unfinished.

## commits

the review doesn't authorise a commit. follow the user's prompt, and put fixes to already-committed work in new commits.

## report

when the review ends, give the user a short summary covering:

- the mode, the reviewers and the number of rounds -- if you chose a model yourself, say which one
- what changed, grouped by theme rather than finding by finding
- what you rejected and why, so the user can overrule you
- anything left for the user: scope questions, conflicts with settled decisions, and unvalidated findings marked as speculative
