---
name: fizz
description: model, check and debug designs with fizzbee. runs the whole model-and-check method for `/fizz <target>`, handles a narrower request (write or review a .fizz spec, run the checker or simulator, debug a failing or slow run), or prints usage when the intent is unclear. use when the user runs /fizz (with a target, a request, or bare), says "fizz help", works on a .fizz file, or wants to model, formally specify, prove, model-check or "reason about" a design, invariants, liveness, races, caches, retries, polling loops, lifecycles, or asks what a fizzbee / tla+ style spec would catch -- even if they never say "fizzbee". not for pure functions or parsers (table tests) and not for crashes (plain tests).
---

# fizz

`/fizz` does one of three things:

- **method** for `/fizz <target>` (component, file, feature or sentence), run the 7-step process below.
- **request** for a narrower ask, go straight to the part that covers it: [language](#language) for writing or reviewing a spec, [running](#running) for checks, simulations and traces, [debugging](#debugging) for failures, timeouts and state explosions.
- **usage** for no args, "help" or unclear intent, print this block verbatim and stop (don't guess):

```
fizz -- fizzbee formal modelling

usage:
  /fizz <target>          model a component, file, feature or sentence:
                          requirements, spec, check, mutate
  /fizz <request>         "review cache.fizz", "run spec.fizz",
                          "why does this spec fail", "model the retry loop"

docs: https://github.com/fizzbee-io/fizzbee (language reference, gotchas, examples)
```

model-based tests that drive a real system from a spec (`fizz mbt-scaffold`, `fizzbee-mbt-server`) aren't covered here. start from the [examples](https://github.com/fizzbee-io/fizzbee-mbt-examples).

## the method

treat formal modelling as a working step, not a paper (blog.fizzbee.ai: "your .md file is not a specification").

**this skill is written for fizzbee 0.6** check the installed version first (`brew list --versions fizzbee`). below 0.6, temporal formulas, `possibly`, `fair<fault>`, `@assume`, `import`, `threads`, `cardinality` and fizz funcs inside assertions are missing, so ask the user to upgrade rather than work around them. read the docs at the matching tag, e.g. [LANGUAGE_REFERENCE.md at v0.6.1](https://github.com/fizzbee-io/fizzbee/blob/v0.6.1/examples/references/LANGUAGE_REFERENCE.md), since `main` is already on 2.0.

### when it earns its keep

worth modelling when behaviour depends on **interleaving or time**: multiple actors or events (user, timer, disk, network, retries, signals), a cache tracking ground truth, mode switches, or lifecycles.

skip modelling, and say why, when the target is a **pure function** (write exhaustive table / bounded tests -- still ok if the user explicitly wants to _reason through_ a rule set, just say so), a **crash / panic** (plain test), or an invariant that merely restates one line of code.

### 1. boundary

read the code first, then fix:

- **system** state persisting across steps, and actions at chokepoints (tick, reload, handler, lock sections) -- not every helper.
- **environment** everything changing underneath (disk, command output, clock, peers, user input, signals) as nondeterministic actions doing anything not forbidden.
- **roles** only when actor identity matters (two customers, `n` workers). a single actor type is simpler as global state.
- **abstraction** smallest domain exercising every branch (version int for file content, `None` for unavailable, bool for critical-section write).

### 2. requirements first

put a numbered ears list in the spec's header comment before modelling:

```
# R1:  THE SYSTEM SHALL fetch the value once at startup.
# R3:  WHILE caching is enabled, WHEN the cached entry expires,
#      THE SYSTEM SHALL refetch the value.
# R7:  IF the backend is unavailable, THEN THE SYSTEM SHALL keep the
#      stale value and mark it stale.
```

`WHILE` = state, `WHEN` = event, `IF ... THEN` = unwanted condition. a `WHEN ... SHALL` that takes time maps to `P leadsto Q`. separate **invariants** (every state) from **pre / postconditions** (one action). write observable behaviour, not mechanism, and tag each assertion with its id (`# R6`).

### 3. model

one `<component>.fizz` file: frontmatter, header comment (scope, run command, requirements, design decisions), constants, funcs, roles, `action Init`, actions, assertions. see [language](#language) for the syntax.

#### modelling habits

- **bound the environment, not the system** per-action `max_actions` on user / env actions, unbounded system tick (global caps get eaten by env spam and cause bogus liveness failures).
- **keep deadlock detection on** give only genuine terminal states a guarded stutter action (`require <done-condition>` + `pass`) -- an unguarded `NoOp` hides real deadlocks.
- **match lock granularity** one mutex section = one `atomic:` block. lock drop + retake = two blocks with a yield between them.
- **disable `crash_on_yield` for in-process code** goroutines / threads don't vanish mid-call. enable only for process crashes.
- **mark modelled faults `fair<fault>`** drops, partitions and spurious timeouts then happen any number of times but not forever, so liveness can outlast them without a `max_actions` cap.
- **ask where threads are, don't shadow it** label the block and use `threads.inside("Action.cs")` instead of an `in_cs` variable.
- **keep dead processes dead** `alive` flag + `require alive` at the top of each later block in a multi-step action (parks that thread without false deadlock).
- **snapshots lag** assert snapshot properties on the refreshing transition and document the lag.
- **document merged steps** note in the header what each atomic action collapses and why it's safe (single lock, single goroutine, disjoint state) -- otherwise split it. a read (incl. clock read) and acting on it are two steps unless one lock covers both.
- **counters for "only via"** e.g. `fetches <= requests + 1` avoids naming actions.
- **don't mistake the model for the code** note abstractions in the header and cover real code with tests.

#### quirks

both undocumented and still there in 0.6.0:

- **`oneof` over a list returns a copy** mutating `r.status` after `r = oneof [x for x in runs if ...]` mutates a copy and silently stalls (tell: tiny state count). pick an index (`i = oneof [j for j in range(len(runs)) if ...]`) and mutate `runs[i]`.
- **top-level `def` cannot read state and ignores `--preinit-hook` overrides** it keeps the spec's original constants, while actions, assertions and fizz `func`s see the override. pass state and overridable constants as args, or use an `atomic func`.

### 4. properties

- **`always assertion`** state invariants.
- **`transition assertion Name(before, after)`** single-step rules -- return `True` on stutter / unrelated steps first.
- **`always eventually`** progress, paired with `fair` on the progressing action (weak `fair` by default).
- **temporal formulas** `P leadsto Q` for a request that must be served, `(not served) unless requested` for ordering, `always possibly P` for "can always get back to". see [language](#language).
- **a formula instead of a history flag** `always (P implies always not Q)` checks everything that follows any `P` state, so the model needs no `was_p` variable.
- **`@assume` for one property** when a property only holds if users or the environment behave, put `@assume(finite=["Delete"], weak_fair=["Restore"])` on that assertion rather than making the action fair for all of them.
- **`exists assertion`** reachability / coverage -- tie to a transition counter so `Init` doesn't trivially satisfy it.
- **watch for vacuity** `[A]p` passes when `A` never fires. assert required actions can fire (`exists`) and forbidden ones stay blocked.
- **witness the event, not a later state** set a flag inside the action at the moment the case happens (`removed_dead = True`) instead of checking post-hoc state conjunctions.
- **keep failing designs failing** test broken vs fixed variants via `--preinit-hook` (newline-separated assignments) and keep broken cases failing in the make target.

### 5. run and read

see [running](#running) for the commands and [debugging](#debugging) for failures or slowdowns. simulate a few seeds first, then model-check small constants. don't fan out many heavy `fizz` runs in parallel on a shared machine.

classify counterexamples as **property wrong** (over-specified assertion), **model wrong** (spec allows impossible code behaviour), or **real finding** (bug or requirement hole -- bring a two-line trace + options to the user and record the decision). a `max_actions` exhaustion looks like a liveness failure ending in `stutter` -- adjust bounds, don't weaken the property.

review is cheap and checking is slow: run spec-review rounds back to back (checking atomicity, missing actors / failures, vacuity) and fold edits in until a round finds nothing new, then rerun the checker once. rerun mid-review only when a trace is needed to settle a question.

### 6. mutation-test the spec

run mutation testing only once the spec is settled. for each property, write one mutant that should break it (drop a clamp, skip a lock, remove `fair`) and run them sequentially (or small concurrency) in one pass. a passing mutant exposes a missing or weak property. stop once every property has failed at least once and no mutant passes.

always put mutants in a unique scratch dir under `/tmp/ai/` (copying `fizz.yaml` and the `.star` files below the spec) so `out/` and `.json` sidecars stay out of the repo and concurrent runs don't collide. fail closed on setup and reject incomplete runs (`rc == 137` or `Interrupted.`) before attributing a verdict:

```sh
d=$(mktemp -d /tmp/ai/fizz-mut.XXXXXX) && cd "$d" || exit 1
python3 - <<'EOF'
import pathlib, shutil
src = pathlib.Path('/path/to/spec.fizz')
for p in [src.with_name('fizz.yaml'), *src.parent.rglob('*.star')]:
    if p.exists():
        dst = pathlib.Path(p.relative_to(src.parent))
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, dst)
pathlib.Path('mut_no_clamp.fizz').write_text(
    src.read_text().replace("    top = min(top, N)", "    pass")
)
EOF
timeout -s KILL 30 fizz mut_no_clamp.fizz >mut.log 2>&1
rc=$?
if [ "$rc" -eq 137 ] || grep -q '^Interrupted\.' mut.log; then
    echo "INCONCLUSIVE (exit=$rc)"
else
    grep -E '^(PASSED|FAILED|Invariant)' mut.log
fi
```

report results as a minimal table mapping each mutant to the property that caught it.

### 7. keep it

keeping the spec is the user's call -- never commit unless asked. if kept:

- place with docs (`doc/spec/<name>.fizz` or repo equivalent), or inside a portable component dir, keeping purpose, run line, requirements and decisions in the header.
- gitignore `out/` and `*.json` in the spec dir, add a make / just target, and add a one-line pointer from the component's doc.
- turn properties into tests (`always` -> chokepoint check, `transition` -> test case, race findings -> interleaving tests verified failing before the fix).
- commit the spec alone (`docs(<scope>): fizzbee model of ...`), separate from code fixes.

### what to hand back

- spec path and run summary (states, pass / fail)
- findings as decisions: trace, options and recc
- mutation table
- what the model leaves out (startup, torn reads, abstractions)
- whether to keep and commit the spec, unless already decided

## language

python-like, built on starlark.

```python
---
deadlock_detection: true        # false for interactive apps
options:
  max_actions: 100
  max_concurrent_actions: 2     # the default. 1 for single-user apps
  crash_on_yield: false         # true = roles may crash at any yield point
action_options:
  "Client.Send":                # or a top-level action's bare name
    max_actions: 3
---

MAX = 3
State = enum('IDLE', 'BUSY')

@state(ephemeral=['cache'])     # reset on crash, other self.* fields persist
role Server:
    action Init:
        self.data = {}
        self.cache = {}

    atomic func Read(key):      # funcs take params and return, actions don't
        return self.data.get(key, None)

role Client:
    action Init:
        self.got = None

    atomic action Send:
        v = server.Read("k")    # bind a cross-role result to a local first
        self.got = v

action Init:                    # runs once, its variables become global state
    server = Server()
    client = Client()
    queue = []

atomic fair action Produce:     # [atomic | serial] [fair | fair<strong> | fair<fault>] action
    require len(queue) < MAX    # false disables the action
    x = oneof [1, 2, 3]         # nondeterministic pick
    queue.append(x)

atomic fair action Consume:
    require len(queue) > 0
    queue.pop(0)

always assertion Bounded:
    return len(queue) <= MAX

exists assertion Fills:
    return len(queue) == MAX

transition assertion OneAtATime(before, after):
    return len(after.queue) <= len(before.queue) + 1

always eventually assertion HasRoom:    # also: eventually always
    return len(queue) < MAX

assertion Drops:                        # no prefix: returns a temporal formula
    return len(queue) == MAX leadsto len(queue) < MAX
```

- **yields** an action is serial by default and yields between statements. `atomic:`, `serial:`, `parallel:` and `oneof:` also work as blocks inside one.
- **enabled** an action counts as enabled only once it runs a simple statement (`=`, a method call, `pass`).
- **fairness** `fair` (weak) covers an action that stays enabled, `fair<strong>` one that is enabled on and off. `fair<fault>` happens only finitely often.
- **formulas** `always`, `eventually`, `until` (strong), `unless` (weak until), `leadsto`, `implies` and `possibly` (some path gets there, fair or not). one `return`, at the end. prefix operators bind tightest and the binary ones don't chain, so parenthesise: `always (x >= 0 and y >= 0)`. locals are recomputed in every state, so they can't hold an old value.
- **per value or instance** `assertion Served for c in range(N):` checks one instance per value. a formula declared inside a role is checked per role instance, with `self.__deleted__` for one that went away. `always`, `exists` and `transition` stay at the top level.
- **transition assertions** run at yield points only, with `before` at the start of the step, so they never see the middle of an atomic block.
- **funcs in assertions** fizz funcs can be called anywhere in one, if deterministic.
- **imports** come first: `import threads`, `from helpers.ring import next_slot` (`helpers/ring.star`). with no imports every sibling `.star` loads by itself, with any import only the imported ones do. `math`, `itertools`, `symmetry` and `cardinality` never need one.
- **labels** `cs:` names a block. `threads.inside("Action.cs").count()` counts the threads in it, `threads.at(...)` those about to enter, including ones blocked on its `require`. a thread blocked on the action's very first step hasn't started, so it isn't counted (put an `atomic: pass` before the label). a one-step block is never seen from inside, so give it two.
- **any number (0, 1, MANY)** `cardinality.counter(0)` with `c.inc()` / `oneof c.dec()`, `cardinality.many(Role)` for a `symmetric role`, or `max_concurrent_actions: -1` for threads. a PASS covers every count. a FAIL is only a candidate until a fixed count reproduces it. the last two can't be combined, and MANY roles don't support liveness.
- **types** `list`, `set`, `dict`, `bag`, `record(x=1)` (mutable), `struct(x=1)` (immutable), `enum`, and `genericset` / `genericmap` for non-hashable elements (local scope only).
- **symmetry** `IDS = symmetry.nominal(name="id", limit=3)`, then `IDS.fresh()` or `oneof IDS.choices()`. `limit` is the max _coexisting_ values. `symmetric role` for interchangeable actors, kept in a `bag()`.

### gotchas

- **`self.x = role.fn()` crashes** bind a local on the line before. fizz funcs are callable only from an atomic context or inside a role.
- **`require` is not an assertion** `require x >= 0` silently disables the action, so a violation never shows.
- **never `any`** it's the deprecated spelling of `oneof`, not python's. use `all([...])` or `len([x for x in xs if cond]) > 0`.
- **empty `oneof` disables the action** no length check needed.
- **a parked action can starve a fair one** a multi-step action stuck between yields holds a `max_concurrent_actions` slot, and with every slot held nothing else runs. make it atomic or raise the cap.
- **no bare `require` inside `parallel:`** put it above the block, or in an `atomic:` branch with what it guards.
- **lists break symmetry** use `bag()` for symmetric roles.
- **a `oneof` pick doesn't enable an action by itself** if nothing else runs on that path (say a false `if` follows), the path is dropped. add `else: pass`.
- **`__id__` is reused** once its instance is deleted, so it isn't a unique token over time.
- **per-action `max_concurrent_actions` can't exceed the global one** raise both, or use `-1`.
- **define globals before the roles that read them** role `Init` misses later ones.
- **no tuple unpacking in `for`** and no `is`. use `for k in d: v = d[k]` and `== None`.

## running

wrap every `fizz` call in `timeout -s KILL`:

```sh
timeout -s KILL 60 fizz spec.fizz                                # model-check (bfs)
timeout -s KILL 30 fizz -x --max_runs 1 --seed 42 spec.fizz      # simulate one path
timeout -s KILL 60 fizz --preinit-hook "NUM_CLIENTS=2
NUM_SERVERS=1" spec.fizz                                         # override constants
timeout -s KILL 30 fizz --trace "Server.Write
Any:key=1
Client.Send" --trace-extend 1 spec.fizz                          # replay a trace
```

exit 137 means the budget ran out, which is inconclusive and not a pass. `-s KILL` matters below 0.6, where the default `SIGTERM` gets a verdict over the partial graph and so a possible bogus `PASSED`. from 0.6 on an interrupted run prints `Model checker stopped` and no verdict. either way, treat exit 137 or `Interrupted.` as no result before grepping for `PASSED` / `FAILED`.

- **output** each run writes `out/run_<timestamp>/` and a `<spec>.json` next to the spec. `graph.dot` is only there under 250 nodes, `error-graph.dot` on failure. render with `dot -Tsvg`.
- **traces** one transition per line, without `Init` or `[fn.call]` suffixes, with `Any:var=value` for picks. `--trace-extend N` shows what is enabled `N` steps past the end.
- **strategies** `--exploration_strategy dfs` or `random` saves ram, but under a `max_actions` cap only bfs covers the whole bounded prefix.
- **simulation proves nothing** it skips liveness, only warns on an unseen `exists`, and turns symmetry reduction off.
- **`--experimental_incremental_liveness`** checks liveness as the graph grows and stops at the first violation. same verdict, sooner on a big failing model. bfs only.
- **symmetry can hide liveness violations** when fair actions sit on symmetric roles. fizz warns, so rerun with `--no-symmetry-reduction`.
- **state counts moved in 0.6** soundness fixes add nodes, so don't compare against older baselines.

## debugging

- **FAILED** read the counterexample, replay it with `--trace` and `--trace-extend 1`, then shrink constants until the graph renders.
- **trace stops early** `Trace execution incomplete` means a false `require`, a full symmetry `limit` or a misspelt action name.
- **PASSED, but it shouldn't** look for an action that never fires (simulate, then grep its name in `graph.dot`), a `require` standing in for an assertion, or an overridden constant read inside a top-level `def`.
- **transition assertion fails at the start** it's missing the stutter case.
- **too many states** put symmetric roles in a `bag()`, tighten `limit`, drop dead symmetric values, and set `max_concurrent_actions: 1` for single-user models. replace list-building `for` loops with comprehensions and loop + `require` with `require all([...])`, since each iteration yields.
- **slow** shrink constants, comment out assertions one at a time to find a slow one, or run with `--internal_profile`.
