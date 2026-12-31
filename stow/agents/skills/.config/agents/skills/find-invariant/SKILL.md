---
name: find-invariant
description: look for an invariant (a property no transition can break) or a monovariant (a measure that only moves one way) before tracing paths or patching symptoms. use when checking whether a state is reachable or impossible, whether a loop, retry, rewrite or migration terminates or converges, or why state drifted or went out of sync (counts, balances, indices, refs, caches, lifecycles) -- even if nobody says "invariant". not for one-off lookups, routine refactors, config edits, concurrency races or crashes with an obvious cause.
---

# find-invariant

reasoning over every execution path is hopeless, but a system only has a handful of state transitions. find a property or quantity `f` that every transition preserves (or moves strictly one way), and one check per transition covers every path.

treat this as a fast probe, not a ritual. if two or three candidates fail and the failures teach you nothing, drop it and carry on with your normal approach. don't force an invariant onto code with no repeated transitions.

## finding one

1. **map every transition from the code** read the code and locate every write path that mutates the state, not just the happy path. include error handlers, timeouts, retries, cleanups, migrations, restarts and direct store writes. an uninspected writer breaks the argument.
2. **inspect one transition at a time** ignore full paths. ask what a single transition can never change, or which direction it must always move.
3. **try the common software shapes**
    - conservation -- totals that move between buckets without vanishing (`idle + in_use == open`, debits == credits, `enqueued - dequeued == len(queue)`).
    - coupling -- two representations that must stay in sync (index matches rows, cache matches versioned source, lock owner matches holder).
    - lifecycle -- fields and states locked together (`status == closed` iff `conn == nil`, terminal states never exit, `lo <= target < hi`).
    - monotonic measure -- a counter, offset, version or remaining-work bound that only moves one way. for nested loops or multi-stage retries, try a lexicographic tuple `(outer, inner)` where `outer` strictly drops, or stays fixed while `inner` strictly drops.
4. **probe a tiny case if stuck** run a small script or trace a minimal input to enumerate reachable states, then look for what they share and what the bad state breaks.
5. **try to break it, and strengthen if needed** verify `f` holds at init, then check each transition assuming only `f(before)` -- not the history of how you got there. if a transition can break `f` from some state that satisfies `f` (e.g. `x >= 0` broken by `x -= y`), strengthen `f` until it is self-sustaining (`x >= y >= 0`) and recheck every transition.

## using it

- **impossibility** `f(start) != f(goal)` proves the goal can't be reached. stop searching and state the proof. if the goal needs to be reachable, identify which new or changed transition would break `f`, since that is the design change required.
- **termination** a non-negative integer (or lexicographic tuple of them) that strictly drops on every transition proves the loop or retry finishes. "never increases" isn't enough, and neither is a float that shrinks without a floor.
- **debugging drift** state the invariant the bad state violates, then audit each transition against it. the first transition that can break `f` is the root cause -- fix that transition, not where the damage surfaces.
- **locking it in** once you have the invariant, enforce it at the single write chokepoint or assert it in a property test over random transition sequences rather than adding one more narrow unit test.

## limits

- **one-directional** `f(a) != f(b)` proves `b` is unreachable from `a`. `f(a) == f(b)` proves nothing -- your invariant may be too coarse, so show an actual path before claiming reachability.
- **exhaustive or conjectured** passing sample inputs or checking only the functions you happened to open makes `f` a conjecture, not a proof. call it conjectured until every write path has been checked.
- **non-vacuous** if `f` holds for both good and bad states, it is true and useless.
- **concurrency and timing** when transitions interleave across threads, processes or network messages, checking transitions one by one misses race schedules. state that limit clearly and reach for a state-space checker or stress harness instead of claiming a hand proof.

## reporting

when an invariant helps, state `f` in one sentence, list the transitions checked (and whether `f` is proved across all write paths or conjectured), then state what follows. if no candidate panned out, skip the narration and carry on.

## examples

**drift bug** a connection pool leaks sockets under load. the invariant is `idle + in_use == open`. auditing every transition (`acquire`, `release`, `timeout`, `close`), `timeout` drops the entry from `in_use` without closing the socket or returning it to `idle`. that pinpoints the bug without reproducing the load.

**termination** a worker attempts batches from a queue. a batch that fails is retried until its attempts run out, then split into two smaller non-empty batches with fresh attempts, or dropped if its size is 1. `len(queue)` can grow on a split, so it isn't a monovariant. use the lexicographic tuple `(sum(b.size - 1), sum(b.remaining_attempts))` and take one attempt, with whatever it leads to, as the transition. every attempt uses one up, so the second component drops unless a split refills it, and a split strictly drops the first. success and a drop only remove terms, so the first never rises. both stay non-negative integers, so the worker terminates.
