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

**docs run ahead of releases** `main`'s [LANGUAGE_REFERENCE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/LANGUAGE_REFERENCE.md) documents unreleased features. check the installed tag (`brew info fizzbee`) and read `.../blob/v<version>/examples/references/LANGUAGE_REFERENCE.md`. in 0.5.4, `possibly` / `always possibly`, `fair<fault>`, `@assume`, and calling fizz `func`s inside assertions are missing (parse error or `undefined` panic). without `fair<fault>`, cap modelled failures with `max_actions` so liveness can outlast them.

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

`WHILE` = state, `WHEN` = event, `IF ... THEN` = unwanted condition. separate **invariants** (every state) from **pre / postconditions** (one action). write observable behaviour, not mechanism, and tag each assertion with its id (`# R6`).

### 3. model

one `<component>.fizz` file: frontmatter, header comment (scope, run command, requirements, design decisions), constants, funcs, roles, `action Init`, actions, assertions. see [language](#language) for the syntax.

#### modelling habits

- **bound the environment, not the system** per-action `max_actions` on user / env actions, unbounded system tick (global caps get eaten by env spam and cause bogus liveness failures).
- **keep deadlock detection on** give only genuine terminal states a guarded stutter action (`require <done-condition>` + `pass`) -- an unguarded `NoOp` hides real deadlocks.
- **match lock granularity** one mutex section = one `atomic:` block. lock drop + retake = two blocks with a yield between them.
- **disable `crash_on_yield` for in-process code** goroutines / threads don't vanish mid-call. enable only for process crashes.
- **keep dead processes dead** `alive` flag + `require alive` at the top of each later block in a multi-step action (parks that thread without false deadlock).
- **snapshots lag** assert snapshot properties on the refreshing transition and document the lag.
- **document merged steps** note in the header what each atomic action collapses and why it's safe (single lock, single goroutine, disjoint state) -- otherwise split it. a read (incl. clock read) and acting on it are two steps unless one lock covers both.
- **counters for "only via"** e.g. `fetches <= requests + 1` avoids naming actions.
- **don't mistake the model for the code** note abstractions in the header and cover real code with tests.

#### 0.5.4 quirks

- **`oneof` over a list returns a copy** mutating `r.status` after `r = oneof [x for x in runs if ...]` mutates a copy and silently stalls (tell: tiny state count). pick an index (`i = oneof [j for j in range(len(runs)) if ...]`) and mutate `runs[i]`.
- **top-level `def` cannot read state and ignores `--preinit-hook` overrides** a plain `def` only sees constants and closes over the spec's original constant values even after `--preinit-hook` overrides them (actions, assertions and fizz `func`s see the override). pass state and overridable constants as args to `def`, or use an `atomic func` (called as `x = f(...)`, not callable from assertions in 0.5.4).

### 4. properties

- **`always assertion`** state invariants.
- **`transition assertion Name(before, after)`** single-step rules -- return `True` on stutter / unrelated steps first.
- **`always eventually`** progress, paired with `fair` on the progressing action (weak `fair` by default).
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

always put mutants in a unique scratch dir under `/tmp/ai/` (copying sibling `fizz.yaml` and imported `.star` files) so `out/` and `.json` sidecars stay out of the repo and concurrent runs don't collide. fail closed on setup and reject incomplete runs (`rc == 137` or `Interrupted.`) before attributing a verdict:

```sh
d=$(mktemp -d /tmp/ai/fizz-mut.XXXXXX) && cd "$d" || exit 1
python3 - <<'EOF'
import pathlib, shutil
src = pathlib.Path('/path/to/spec.fizz')
for p in [src.with_name('fizz.yaml'), *src.parent.glob('*.star')]:
    if p.exists():
        shutil.copy2(p, p.name)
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
  max_concurrent_actions: 2     # 1 for single-user apps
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

atomic fair action Produce:     # [atomic | serial | parallel | oneof] [fair | fair+] action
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
```

- **yields** an action is serial by default and yields between statements. `atomic:`, `serial:`, `parallel:` and `oneof:` also work as blocks inside one.
- **enabled** an action counts as enabled only once it runs a simple statement (`=`, a method call, `pass`).
- **fairness** `fair` (weak) covers an action that stays enabled, `fair+` one that is enabled on and off.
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

exit 137 means the budget ran out, which is inconclusive and not a pass. never use the default `SIGTERM`, even with `-k`: fizzbee answers it with `Interrupted.` and a verdict over the partial graph, so it can print a bogus `PASSED`. check for exit 137 and `Interrupted.` before grepping for `PASSED` / `FAILED`.

- **output** each run writes `out/run_<timestamp>/` and a `<spec>.json` next to the spec. `graph.dot` is only there under 250 nodes, `error-graph.dot` on failure. render with `dot -Tsvg`.
- **traces** one transition per line, without `Init` or `[fn.call]` suffixes, with `Any:var=value` for picks. `--trace-extend N` shows what is enabled `N` steps past the end.
- **strategies** `--exploration_strategy dfs` or `random` saves ram, but under a `max_actions` cap only bfs covers the whole bounded prefix.
- **simulation proves nothing** it skips liveness, only warns on an unseen `exists`, and turns symmetry reduction off.
- **`--experimental_processed_queue`** cuts bfs queue ram ~10x.

## debugging

- **FAILED** read the counterexample, replay it with `--trace` and `--trace-extend 1`, then shrink constants until the graph renders.
- **trace stops early** `Trace execution incomplete` means a false `require`, a full symmetry `limit` or a misspelt action name.
- **PASSED, but it shouldn't** look for an action that never fires (simulate, then grep its name in `graph.dot`), a `require` standing in for an assertion, or an overridden constant read inside a top-level `def`.
- **transition assertion fails at the start** it's missing the stutter case.
- **too many states** put symmetric roles in a `bag()`, tighten `limit`, drop dead symmetric values, and set `max_concurrent_actions: 1` for single-user models. replace list-building `for` loops with comprehensions and loop + `require` with `require all([...])`, since each iteration yields.
- **slow** shrink constants, comment out assertions one at a time to find a slow one, or run with `--internal_profile`.
