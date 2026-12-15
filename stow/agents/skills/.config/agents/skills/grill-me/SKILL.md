---
name: grill-me
description: interview the user relentlessly about a plan or design until reaching shared understanding, resolving each branch of the decision tree. use when the user wants to stress-test a plan, get grilled on their design, or mentions "grill me".
---

interview me relentlessly about every branch of this plan until we share an understanding, resolving dependent decisions one by one and giving your recommended answer each time.

ask one question at a time. don't accept partial, hedged or question-dodging answers -- each question ends with a clear choice from me. explore the codebase yourself whenever code can answer a question.

lead each question with a rough progress marker (`progress: ~3/10 branches resolved` or `progress: ~30%, still need error handling + rollout`), updated as new branches surface.

ask in plain prose with lettered options inline -- no picker tools or multi-choice modes:

> progress: <~N/M branches resolved, or ~X%, + what's still uncovered>
>
> <one paragraph of context: constraints, current state, what's forced vs free>
>
> question: <the actual choice>
>
> (a) <name>. <consequences / implications>.
> (b) <name>. <consequences / implications>.
> (c) <name>. <consequences / implications>.
>
> recc: <letter>. <reasoning tied to constraints>.
>
> pick?
