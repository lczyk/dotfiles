---
name: fizz-debug
description: debug a fizzbee spec that fails, behaves oddly, runs slow, or blows up state count. use when the checker reports FAILED, a trace stops early, state counts look wrong, or a run times out.
---

# fizz-debug

triage failing, slow or surprising model checks. full references live in the fizzbee repo ([VERIFICATION_GUIDE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/VERIFICATION_GUIDE.md), [GOTCHAS.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/GOTCHAS.md), [PERFORMANCE_GUIDE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/PERFORMANCE_GUIDE.md)). see `fizz-check` for timeout wrapping, `--trace`, and `--preinit-hook` syntax, and `fizz-spec` for language gotchas.

## checker reports FAILED

a FAILED run means an assertion broke and prints a counterexample trace.

1. read the trace for the failing assertion, the state values at failure, and the last action that ran.
2. replay that sequence with `--trace` and `--trace-extend 1` to see which actions were enabled at each step.
3. shrink constants with `--preinit-hook "N=1"` until the graph fits under 250 nodes, then render `out/*/graph.dot` to svg to inspect the failing state and the transition into it.

## trace stops early

`WARNING: Trace execution incomplete` means a transition was blocked. common causes:

- a `require` guard evaluated false
- a symmetry `limit` was exceeded (e.g. `limit=2` with 3 live values)
- the action name in the trace didn't match exact case

run the prefix before the stuck step with `--trace-extend 1` to see what was actually enabled.

## PASSED, but behaviour looks wrong

a green run can hide an over-constrained model or a vacuous assertion. run a few simulation seeds (see `fizz-check`) and check whether every expected action appears in `graph.dot`.

if an action never fires, check its `require` guards, make sure its body executes at least one simple statement, and check whether a `oneof` is pulling from an empty collection. test it directly with `--trace "<Action>"` -- an incomplete trace confirms a guard is blocking it.

## state count too large

first check symmetry:

- symmetric role instances must live in `bag()`, never a `list` (lists break symmetry).
- set `limit` to max _coexisting_ values, not total ever created, and clean up dead symmetric values.

then cut unnecessary yield points:

- replace `for` loops that build lists with list comprehensions (35-45% fewer nodes, single yield point):

```python
result = [item for item in items if item.active]
```

- replace loop + `require` with `require all([...])`:

```python
require all([not (a.slot == slot and a.day == day) for a in appointments])
```

- model-check with smaller constants via `--preinit-hook "N=2"`.

## timeouts and memory

1. shrink constants to the bare minimum (`--preinit-hook "N=1\nSLOTS=1\nWINDOW=1"`).
2. check the usual state-explosion causes: non-atomic loops (use comprehensions or `atomic for`), loose symmetry limits, unbounded concurrency (`max_concurrent_actions: 1` for single-user models), or uncleaned symmetric values.
3. switch to `--exploration_strategy dfs` to find bugs faster when bfs blows memory (dfs traces are not minimal).
4. profile: get a baseline with `-x --max_runs 1`, comment out assertions one by one to spot a slow one, or run `timeout -s KILL 60 fizz --internal_profile spec.fizz`.

## quick symptom lookup

symptom | likely cause | fix
---|---|---
`fizz functions can only be called...` | `self.x = role.fn()` | bind a local first: `tmp = role.fn(); self.x = tmp`
action never fires | empty `oneof` or tight `require` | test with `--trace` and check guards
symmetry not reducing states | symmetric roles in a `list` | store in `bag()`
role `Init` misses a global | global defined after role | create globals first
transition assertion fails at start | missing stutter branch | return `True` when unchanged
`for k, v in d.items()` error | no tuple unpacking | `for k in d: v = d[k]`
passes when it shouldn't | `require` used as invariant | use `always assertion`
