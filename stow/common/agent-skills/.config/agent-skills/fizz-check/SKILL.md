---
name: fizz-check
description: run the fizzbee model checker or simulator on a .fizz spec. use when the user wants to verify a spec, run the model checker, simulate behaviour, replay a guided trace, or read model checker output.
---

# fizz-check

run `fizz` (or `./fizz` when built from source) to model-check, simulate, or replay traces on a `.fizz` spec. reference: [VERIFICATION_GUIDE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/VERIFICATION_GUIDE.md).

## always run under `timeout -s KILL`

wrap every invocation -- checker, simulator, guided trace, mutant -- in `timeout -s KILL`:

```sh
timeout -s KILL 30 fizz spec.fizz
timeout -s KILL 30 fizz -x --max_runs 1 --seed 42 spec.fizz
```

exit 137 = budget ran out (inconclusive, not a pass). never use default `SIGTERM` (even with `-k`): on `SIGTERM`, fizzbee prints `Interrupted. Stopping state exploration`, evaluates a verdict over the partial graph, and leaves an orphan process after `timeout` exits 124, risking a bogus `PASSED` or false `exists` failure. treat any output with `Interrupted.` as invalid, and check exit 137 / `Interrupted.` before grepping for `PASSED` / `FAILED`.

every run writes `out/run_<timestamp>/` and a `<spec>.json` sidecar next to the spec.

## flags

flag | default | meaning
---|---|---
`-x` / `--simulation` | off | single random path, fast
`--seed N` | 0 | seed for simulation or random exploration
`--max_runs N` | 0 (unlimited) | number of simulation runs (always pass explicitly in scripts)
`--exploration_strategy` | `bfs` | `bfs`, `dfs`, or `random`
`--trace "<multiline>"` | -- | follow a specific action sequence (one transition per newline)
`--trace-file FILE` | -- | load guided trace from file
`--trace-extend N` | 0 | explore `N` steps past the end of a trace
`--preinit-hook "<multiline>"` | -- | override constants before `Init` (newline-separated assignments)
`--preinit-hook-file FILE` | -- | load preinit hook from a `.cfg` file (not `.star`)
`--output-dir DIR` | auto-timestamped | output directory
`--no-copy-ast` | off | skip copying ast to output dir
`--experimental_processed_queue` | off | queue processed yield-points (~10x less peak queue ram on bfs, ~3x on dfs -- see gotchas)

## reading output

```
Model checking specs/counter.json
StateSpaceOptions: options:{max_actions:100 max_concurrent_actions:2}
Nodes: 12, queued: 0, elapsed: 2.1ms
Valid Nodes: 12  Unique states: 8
IsLive: true
PASSED: Model checker completed successfully
```

- **Nodes** total graph nodes explored, **Valid Nodes** passed safety assertions, **Unique states** distinct after symmetry reduction, **IsLive** liveness result.
- **failed `exists`** prints `FAILED: Expected states never reached` followed by `Invariant 0: <Name>`.
- `out/run_<timestamp>/` includes `graph.dot` (auto-generated under 250 nodes, or `error-graph.dot` on failure) and `communication.dot`. render the target run with `dot -Tsvg out/run_<timestamp>/graph.dot -o graph.svg && open graph.svg`.

## modes

mode | exhaustive | ram | speed | trace length | liveness | `exists`
---|---|---|---|---|---|---
bfs (default) | yes | high | slower on large graphs | shortest | yes | yes
dfs | yes* | low | fast on large graphs | not minimal | yes | yes
random traversal | yes* | medium | varies | not minimal | yes | yes
simulation (`-x`) | no | negligible | fastest | not minimal | skipped | warn if unseen

\* dfs and random are exhaustive only without a `max_actions` cap -- under a cap, traversal order affects pruning and can miss reachable states. bfs covers the full bounded prefix.

## simulation

```sh
for seed in 1 2 3 7 13 42; do
    timeout -s KILL 30 fizz -x --max_runs 1 --seed $seed spec.fizz
done
```

extract executed transitions from a run: `grep -o 'label="[^"]*"' out/run_<timestamp>/graph.dot | sed 's/.*label="//;s/"//'`.

## guided traces

```sh
timeout -s KILL 30 fizz --trace "Server.Write
Any:key=1
Client.Read" spec.fizz
```

one transition per line (`#` comments and blank lines ignored, omit `Init`, drop `[fn.call]` suffixes, use `Any:varname=value` for nondeterministic choices). `--trace-extend N` shows enabled actions `N` steps past the trace. `WARNING: Trace execution incomplete` means a `require` guard or symmetry limit blocked a step.

## configuration overrides

put options in yaml frontmatter or shared `fizz.yaml`. override constants via `--preinit-hook` (newline-separated assignments, with builtins `symmetry`, `record`, `enum`, `bag`, `math` available) or `--preinit-hook-file small.cfg` (never `.star`, which auto-imports as a module):

```sh
timeout -s KILL 60 fizz --preinit-hook "NUM_CLIENTS=2
NUM_SERVERS=1" spec.fizz
```

## gotchas

- **top-level `def` ignores `--preinit-hook`** starlark `def`s keep the spec's original constant values even when overridden by `--preinit-hook` (actions, assertions and fizz `func`s see the override). pass overridable constants as args to `def` or use a fizz `func`.
- **dfs / random + `max_actions` is not exhaustive** use bfs under a cap.
- **`--experimental_processed_queue` shifts dfs / random order** identical counts under bfs, different pruning under dfs / random + `max_actions` (raise `max_actions` above diameter when comparing baselines).
- **simulation limits** liveness is skipped, `exists` only warns when unseen across runs, symmetry reduction is off, traces are not minimal, and passing N seeds is not a proof. narrow failing seeds with `--trace` or a smaller model-checked config.
- **`crash_on_yield: true` multiplies state count** leave off for happy-path checks.
- **`--seed`** affects only simulation and `--exploration_strategy random` (ignored by bfs / dfs).

## verification workflow

1. simulate 3-5 seeds (`-x --max_runs 1 --seed N`) as a sanity check.
2. run guided traces for key scenarios (happy path, races, edge cases).
3. model-check with small `--preinit-hook` configs and confirm `PASSED` plus sensible state counts.
4. on failure, shrink constants below 250 nodes and render `graph.dot` to svg.
5. compare `Nodes`, `Valid Nodes` and `Unique states` against `baseline.txt` when present.
