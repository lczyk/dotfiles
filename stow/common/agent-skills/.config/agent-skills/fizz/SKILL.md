---
name: fizz
description: entry point for fizzbee work. routes a plain-language request to the right fizz skill (fizz-spec, fizz-check, fizz-debug, fizz-mbt), runs the whole model-and-check method for `/fizz <target>`, or prints usage when the intent is unclear. use when the user runs /fizz (with a target, a request, or bare), says "fizz help", or wants to model, formally specify, prove, model-check or "reason about" a design, invariants, liveness, races, caches, retries, polling loops, lifecycles, or asks what a fizzbee / tla+ style spec would catch -- even if they never say "fizzbee". not for pure functions or parsers (table tests) and not for crashes (plain tests).
---

# fizz

entry point for fizzbee work. the four sibling `fizz-*` skills are vendored from the [fizzbee repo](https://github.com/fizzbee-io/fizzbee) (see `NOTICE-fizz.md`) and cover the language, cli, debugging and mbt. this skill routes to them and adds the workflow they leave out: scoping the boundary, writing requirements, mutation-testing the spec, and deciding whether to keep it.

`/fizz` does one of three things:

- **route** when the request maps cleanly to one sibling skill, load its `SKILL.md` (e.g. `../fizz-spec/SKILL.md`) and follow it with the request as plain language. writing, editing or reviewing a spec goes to `fizz-spec`. running the checker, simulator or a guided trace goes to `fizz-check`. a FAILED run, wrong state count or timeout goes to `fizz-debug`. model-based tests against a real system go to `fizz-mbt`.
- **method** for `/fizz <target>` (a component, file, feature or sentence), run the 7-step process below and load the sibling skills as each step needs them.
- **usage** for no args, "help", or an unclear intent, print the usage block verbatim and stop. don't guess.

```
fizz -- fizzbee formal modelling

skills:
  /fizz <target>          model a component: requirements, spec, check, mutate
  /fizz-spec <request>    write, edit or review a .fizz spec
  /fizz-check <spec>      run the checker or the simulator, read the output
  /fizz-debug <spec>      a run that fails, is slow or has the wrong state count
  /fizz-mbt <spec>        model-based tests against a real system

usage:
  /fizz <path>            (a component, file, feature or sentence)
  /fizz-check spec.fizz
  or plain language: "model the retry loop", "why does this spec fail"

docs: https://github.com/fizzbee-io/fizzbee (language reference, gotchas, examples)
```

## the method

treat formal modelling as a working step, not a paper. write down what the component must do, model it small, let the checker argue, and put the spec where the next reader will find it. the workflow comes from blog.fizzbee.ai ("your .md file is not a specification").

**docs run ahead of releases.** `main`'s [LANGUAGE_REFERENCE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/LANGUAGE_REFERENCE.md) documents features not yet in the latest release. check the installed tag (`brew info fizzbee`) and read `.../blob/v<version>/examples/references/LANGUAGE_REFERENCE.md` instead. in 0.5.4, `possibly` / `always possibly`, `fair<fault>`, `@assume`, and calling fizz `func`s inside assertions are all missing and cause a parse error or an `undefined` panic. without `fair<fault>`, cap modelled failures with `max_actions` so liveness can outlast them.

### when it earns its keep

a model pays off when behaviour depends on **interleaving or time**: multiple actors or events (user, timer, disk, network, retries, signals), a cache that must track ground truth, a mode switch, or a lifecycle. the checker explores orderings no test author would write.

skip modelling, and say why, when:

- the target is a **pure function** (parser, formatter, arg rewrite), since the model only restates the code. write an exhaustive table or bounded test against the real function instead. a model is still fine if the user explicitly wants to _reason through_ a rule set -- state which one you're doing.
- the bug is a **crash or panic**, where a plain test is the oracle.
- the invariant would just restate a single line of code.

### 1. boundary

read the code before modelling, then fix four things:

- **system** the component under analysis. its state is what persists across steps, and its actions are its chokepoints (tick, reload, handler, lock sections of an api call), not every helper function.
- **environment** everything that can change underneath it -- files on disk, command output, clock, peers, user input, signals. model each as an action that nondeterministically does what it is allowed to do, since a spec permits anything it does not forbid.
- **roles** use roles only when actor identity matters (two customers, `n` workers). a single actor type is simpler as plain global state.
- **abstraction** replace rich values with tiny domains (a version int for file content, `None` for unavailable, a bool for a write inside a critical section). pick the smallest domain that exercises every branch.

### 2. requirements first

before writing the model, put a numbered ears list in the spec's header comment:

```
# R1:  THE SYSTEM SHALL fetch the value once at startup.
# R3:  WHILE caching is enabled, WHEN the cached entry expires,
#      THE SYSTEM SHALL refetch the value.
# R7:  IF the backend is unavailable, THEN THE SYSTEM SHALL keep the
#      stale value and mark it stale.
```

`WHILE` marks state, `WHEN` marks an event, and `IF ... THEN` marks an unwanted condition. keep **invariants** (true in every state) separate from **pre / postconditions** (what one action does). write them in observable behaviour rather than mechanism so they survive a refactor, and tag each assertion with its requirement id (`# R6`). a later counterexample is as often a gap in this list as a bug in the code.

### 3. model

keep everything in one `<component>.fizz` file: frontmatter, header comment (scope, run command, requirements, design decisions), constants, funcs, `action Init`, actions, and assertions. `fizz-spec` covers the language itself.

#### modelling habits

- **bound the environment, not the system** put per-action `max_actions` on user and environment actions, and leave the system's tick unbounded. a global cap gets eaten by environment spam, starving a fair tick and causing bogus liveness failures.
- **keep deadlock detection on** give terminal states a stutter successor (`atomic action NoOp: pass`) instead of disabling deadlock detection, which hides real stuck states.
- **match lock granularity** one mutex section is one `atomic:` block. a call that drops and retakes a lock is two blocks with a yield between them -- that gap is where races live.
- **disable `crash_on_yield` for in-process code** the checker injects crashes at yield points when enabled, but goroutines and threads don't vanish mid-call. leave it off unless modelling process crashes.
- **keep dead processes dead** add an `alive` flag and `require alive` at the top of each later block of a multi-step action. a failed mid-action `require` parks that thread without triggering a false deadlock.
- **snapshots lag** when a cache or marker is a snapshot, assert its property on the transition that refreshes it and record the lag in the header.
- **document merged steps** every atomic action that collapses several code steps hides interleavings, and reviewers almost always find bugs there. note in the header what each action merges and why it is safe (single lock, single goroutine, disjoint state). if it isn't safe, split it. a read and the act on it are two steps unless one lock covers both, and a clock read counts as a read (sampling `now` before reading a lease is safe, while sampling after is not).
- **use counters for "only via"** properties like `fetches <= requests + 1` say "never fetches on its own" without naming an action.
- **don't mistake the model for the code** transcribing `main()` only proves the transcription. note what was abstracted in the header and cover the real code with tests.

#### 0.5.4 quirks

- **`oneof` over a list returns a copy** writing `r = oneof [x for x in runs if ...]` then `r.status = "done"` mutates the copy, not `runs`, and the model silently stalls (a suspiciously tiny state count is the tell). pick an index and mutate through it: `i = oneof [j for j in range(len(runs)) if runs[j].status == "pending"]`, then `runs[i].status = "done"`.
- **top-level `def` cannot read state** a plain `def` only sees constants, so referencing a state variable fails with `undefined`. pass state in as arguments (`def spent_of(finished, live)`), or use an `atomic func` -- which sees state, must be called as `x = f(...)`, and cannot be called from assertions in 0.5.4.

### 4. properties

- **`always assertion`** for state invariants.
- **`transition assertion Name(before, after)`** for single-step rules. return `True` on the stutter / unrelated case first.
- **`always eventually`** for progress, paired with `fair` on the action that must keep running (weak `fair` by default). without fairness, liveness is vacuous or false.
- **`exists assertion`** for coverage, proving every interesting state or outcome is reachable. an `exists` already true in `Init` proves nothing, so tie it to a transition counter.
- **watch for vacuity** `[A]p` passes when `A` is never enabled. assert that required actions can fire (`exists`) and that forbidden ones stay blocked.
- **witness the event, not a later state** `exists ... return removed and proc == "dead"` is satisfied by "removed while alive, then died". set a flag inside the action at the moment the case occurs (`removed_dead = True` only when `proc == "dead"` during removal) and assert the flag.
- **keep failing designs failing** when the header compares a broken design against a fixed one, test both via `--preinit-hook` (newline-separated assignments in one quoted string) and keep the broken cases failing in the make target so a later edit can't make them pass by accident.

### 5. run and read

use `fizz-check` to run and read output, and `fizz-debug` when a run fails or slows down. every fizzbee invocation -- checker, simulator, guided trace, mutant -- must run under `timeout -s KILL` (see `fizz-check` for why `SIGTERM` is unsafe and how to check for `Interrupted.` / exit 137).

the first run is usually red. classify each counterexample as:

- **property wrong** the assertion asked for more than the requirement. fix the assertion and note why.
- **model wrong** the spec allowed something the code cannot do. fix the model.
- **real finding** the requirements have a hole or the code has a bug. bring it to the user with a two-line trace and options, then record the decision in the header.

iterate until green. a `max_actions` cap running out looks like a liveness failure ending in `stutter` -- adjust the bounds instead of weakening the property.

when reviewing a spec, check action atomicity against the code, look for missing actors or failures, and hunt for vacuous properties. review is cheap and checking is slow, so run review rounds back to back and fold edits into the spec until a round finds nothing new, then rerun the checker once. only rerun mid-review if a question needs a trace to settle.

### 6. mutation-test the spec

a green spec can still be vacuous. mutation testing checks that every property actually fires, not that you built the cleverest mutant. for each property, write one mutant that should break it (drop a clamp, skip a lock, remove `fair`), run them in one pass, and read the results.

a mutant that passes exposes a missing or weak property. one mutant tripping several properties is fine, since each of them still fires. stop once every property has failed at least once and no mutant passes.

always put mutants in a scratch dir, never beside the spec, since every run drops `out/` and a `.json` file next to the target:

```sh
mkdir -p /tmp/ai/fizz-mut && cd /tmp/ai/fizz-mut
python3 - <<'EOF'
s = open('/path/to/spec.fizz').read()
open('mut_no_clamp.fizz', 'w').write(s.replace("    top = min(top, N)", "    pass"))
EOF
timeout -s KILL 30 fizz mut_no_clamp.fizz 2>&1 | grep -E '^(Interrupted|PASSED|FAILED|Invariant)'
```

report the results as a table mapping each mutant to the property that caught it.

### 7. keep it

keeping the spec is the user's call, not automatic. don't commit it unless asked -- at hand-back, ask whether they want to keep it. if they do:

- place it with the docs (`doc/spec/<name>.fizz` or repo equivalent), or inside the component dir if the component might move repos. keep purpose, run line, requirements and decisions in the header.
- gitignore `out/` and `*.json` in the spec dir, add a make / just target for the run, and add a one-line pointer from the component's doc.
- turn the properties into tests: `always` becomes a chokepoint check, `transition` a test case, and each race finding a test that injects the interleaving (verified to fail on unfixed code first).
- commit the spec alone (`docs(<scope>): fizzbee model of ...`), separate from any code fixes it turned up.

### what to hand back

- spec file path and run summary (states, pass / fail)
- findings as decisions: what the trace showed, options, and your recc
- mutation table
- one list of what the model leaves out (startup, torn reads, abstractions)
- whether to keep and commit the spec, unless already decided
