---
name: fizz-debug
description: debug a fizzbee spec that fails, behaves oddly, runs slow, or blows up state count. use when the checker reports FAILED, a trace stops early, state counts look wrong, or a run times out.
---

# fizz-debug

triage failing, slow or surprising model checks. references: [VERIFICATION_GUIDE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/VERIFICATION_GUIDE.md), [GOTCHAS.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/GOTCHAS.md), [PERFORMANCE_GUIDE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/PERFORMANCE_GUIDE.md). see `fizz-check` for `timeout -s KILL`, `--trace` and `--preinit-hook`, and `fizz-spec` for language gotchas.

## checker reports FAILED

1. read the counterexample trace for the failing assertion, state values and last action.
2. replay with `--trace` and `--trace-extend 1` to see which actions were enabled at each step.
3. shrink constants with `--preinit-hook "N=1"` below 250 nodes and render `out/run_<timestamp>/graph.dot` (or `error-graph.dot` on failure) to svg.

## trace stops early

`WARNING: Trace execution incomplete` means a transition was blocked by a false `require`, an exceeded symmetry `limit`, or wrong action-name casing. replay the prefix with `--trace-extend 1` to see what was enabled.

## PASSED, but behaviour looks wrong

a green run can hide an over-constrained model or vacuous assertion. simulate a few seeds (see `fizz-check`) and verify every expected action appears in `graph.dot`. if an action never fires, check its `require` guards, verify it runs at least one simple statement, check for empty `oneof`, and probe it directly with `--trace "<Action>"`.

## state count too large

check symmetry first: symmetric role instances must live in `bag()` (lists break symmetry), set `limit` to max _coexisting_ values, and clean up dead symmetric values.

then cut unnecessary yield points:

- replace list-building `for` loops with comprehensions (35-45% fewer nodes, single yield point): `result = [item for item in items if item.active]`
- replace loop + `require` with `require all([...])`: `require all([not (a.slot == slot and a.day == day) for a in appointments])`
- shrink constants with `--preinit-hook "N=2"`.

## timeouts and memory

1. shrink constants to the bare minimum (`--preinit-hook-file small.cfg` or a multiline `--preinit-hook` with one assignment per line, e.g. `N=1`, `SLOTS=1`, `WINDOW=1`).
2. check state-explosion causes: non-atomic loops (use comprehensions or `atomic for`), loose symmetry limits, unbounded concurrency (`max_concurrent_actions: 1` for single-user models), uncleaned symmetric values.
3. switch to `--exploration_strategy dfs` when bfs blows memory (traces won't be minimal).
4. profile: baseline with `-x --max_runs 1`, comment out assertions one by one to isolate a slow one, or run `timeout -s KILL 60 fizz --internal_profile spec.fizz`.

## quick symptom lookup

symptom | likely cause | fix
---|---|---
`fizz functions can only be called...` | `self.x = role.fn()` | bind local on previous line (`tmp = role.fn()`, then `self.x = tmp`)
action never fires | empty `oneof` or tight `require` | probe with `--trace`, check guards
symmetry not reducing states | symmetric roles in a `list` | store in `bag()`
role `Init` misses a global | global defined after role | define globals first
transition assertion fails at start | missing stutter branch | return `True` when unchanged
`for k, v in d.items()` error | no tuple unpacking | `for k in d: v = d[k]`
passes when it shouldn't | `require` used as invariant | use `always assertion`
`--preinit-hook` ignored in helper | top-level starlark `def` | pass constant as arg or use fizz `func`
