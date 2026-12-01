---
name: fizz-check
description: run the fizzbee model checker or simulator on a .fizz spec. use when the user wants to verify a spec, run the model checker, simulate behaviour, replay a guided trace, or read model checker output.
---

# fizz-check

run `fizz` (or `./fizz` when built from source) to model-check, simulate, or replay traces on a `.fizz` spec. full reference: [VERIFICATION_GUIDE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/VERIFICATION_GUIDE.md).

## always run under `timeout -s KILL`

wrap every invocation -- checker, simulator, guided trace, mutant -- in `timeout -s KILL`:

```sh
timeout -s KILL 30 fizz spec.fizz
timeout -s KILL 30 fizz -x --max_runs 1 --seed 42 spec.fizz
```

exit 137 means the budget ran out, which is inconclusive, not a pass.

never use default `SIGTERM` (even with `-k`). on `SIGTERM`, fizzbee prints `Interrupted. Stopping state exploration`, evaluates a verdict over the partial graph, and exits only when done. `timeout` has already returned 124 and never sends `-k`, leaving an orphan process holding pipes open and producing a bogus `PASSED` or false `exists` failure. treat any output containing `Interrupted.` as invalid, and check exit 137 or `Interrupted.` before grepping for `PASSED` / `FAILED`.

every run writes an `out/run_<timestamp>/` directory and a `<spec>.json` sidecar next to the spec file.

## flags

flag | default | meaning
---|---|---
`-x` / `--simulation` | off | single random path, fast
`--seed N` | 0 | seed for simulation or random exploration
`--max_runs N` | 0 (unlimited) | number of simulation runs
`--exploration_strategy` | `bfs` | `bfs`, `dfs`, or `random`
`--trace "line1\nline2"` | -- | follow a specific action sequence
`--trace-file FILE` | -- | load guided trace from file
`--trace-extend N` | 0 | explore `N` steps past the end of a trace
`--preinit-hook "STMT"` | -- | override constants before `Init`
`--preinit-hook-file FILE` | -- | load preinit hook from a `.cfg` file
`--output-dir DIR` | auto-timestamped | output directory
`--no-copy-ast` | off | skip copying ast to output dir
`--experimental_processed_queue` | off | queue processed yield-points instead of unprocessed action-starts (~10x less peak queue ram on bfs, ~3x on dfs -- see gotchas for dfs/random + `max_actions`)

## reading output

```
Model checking specs/counter.json
StateSpaceOptions: options:{max_actions:100 max_concurrent_actions:2}
Nodes: 12, queued: 0, elapsed: 2.1ms
Valid Nodes: 12  Unique states: 8
IsLive: true
PASSED: Model checker completed successfully
```

- **Nodes** total graph nodes explored.
- **Valid Nodes** nodes that passed all safety assertions.
- **Unique states** distinct states after symmetry reduction.
- **IsLive** whether liveness assertions passed.
- **failed `exists`** prints `FAILED: Expected states never reached` followed by `Invariant 0: <Name>` (no colon right after `Invariant`).

output under `<spec-dir>/out/run_<timestamp>/` includes `graph.dot` (auto-generated below 250 nodes), `communication.dot`, and json files for the explorer. render the graph to svg with:

```sh
dot -Tsvg out/*/graph.dot -o graph.svg && open graph.svg
```

## modes

mode | exhaustive | ram | speed | trace length | liveness | `exists`
---|---|---|---|---|---|---
bfs (default) | yes | high | slower on large graphs | shortest | yes | yes
dfs | yes* | low | fast on large graphs | not minimal | yes | yes
random traversal | yes* | medium | varies | not minimal | yes | yes
simulation (`-x`) | no | negligible | fastest | not minimal | per-trace only | no

\* dfs and random traversal are exhaustive only without a `max_actions` cap. with a cap (global or per-action), pruning interacts with traversal order and can miss reachable states within the bound. bfs covers the full bounded prefix.

simulation uses `O(d)` memory vs `O(b^d)` for bfs, so it often surfaces bugs faster on large configs at the cost of non-exhaustiveness.

## simulation

good for quick sanity checks and exploring realistic scales:

```sh
for seed in 1 2 3 7 13 42; do
    timeout -s KILL 30 fizz -x --max_runs 1 --seed $seed spec.fizz
done
```

extract the executed transitions from the dot graph:

```sh
grep -o 'label="[^"]*"' out/*/graph.dot | sed 's/.*label="//;s/"//'
```

## guided traces

replay a fixed action sequence to test a scenario or reproduce a bug:

```sh
timeout -s KILL 30 fizz --trace "Server.Write
Any:key=1
Client.Read" spec.fizz
```

trace rules:

- one transition per line, with `#` comments and blank lines ignored.
- `Init` is automatic -- omit it.
- you can drop the `[fn.call]` suffix shown in simulation output.
- use `Any:varname=value` for nondeterministic choices.

pass `--trace-extend N` to see enabled actions `N` steps beyond the trace, or `--trace-file mytrace.txt` for longer sequences. `WARNING: Trace execution incomplete` means a `require` guard or symmetry limit blocked a step.

## configuration overrides

put checker options (`deadlock_detection`, `max_concurrent_actions`, `crash_on_yield`) in yaml frontmatter inside the `.fizz` file, or in `fizz.yaml` when shared across specs.

override constants without editing the spec via `--preinit-hook` (newline-separated assignments, all builtins like `symmetry`, `record`, `enum`, `bag`, `math` available) or `--preinit-hook-file small.cfg` (use `.cfg`, not `.star`, since `.star` auto-imports as a module):

```sh
# small config for exhaustive checking
timeout -s KILL 60 fizz --preinit-hook "NUM_CLIENTS=2
NUM_SERVERS=1" spec.fizz

# large config for simulation
timeout -s KILL 30 fizz -x --max_runs 1 --seed 42 --preinit-hook "NUM_CLIENTS=100
NUM_SERVERS=10" spec.fizz
```

## gotchas

- **dfs / random + `max_actions` is not exhaustive** use bfs when you need full coverage under a cap.
- **`--experimental_processed_queue` shifts dfs / random order** under bfs it only changes queue memory layout, leaving node and state counts identical. under dfs / random with `max_actions`, deduping before enqueue changes visit order and can prune a different subset of states. raise `max_actions` above the spec's diameter when comparing baselines across this flag.
- **`exists` is disabled in simulation** simulation only checks single traces.
- **simulation traces are not minimal** once a seed fails, narrow it with `--trace` or model-check a smaller config for the shortest counterexample.
- **simulation passing is not a proof** passing 1000 seeds raises confidence, but correctness claims require model checking.
- **`crash_on_yield: true` multiplies state count** every yield forks a crash branch. leave it off for happy-path checks and turn it on only when verifying crash recovery.
- **symmetry reduction is off in simulation** simulation state counts are not comparable to model-checker counts.
- **`--max_runs 0` runs forever** always pass an explicit `--max_runs N` in scripts.
- **`--seed` only affects randomness** it applies to simulation and `--exploration_strategy random`, and is ignored by bfs and dfs.

## verification workflow

1. simulate 3-5 seeds (`-x --max_runs 1 --seed N`) as a sanity check.
2. run guided traces for key scenarios (happy path, races, edge cases).
3. model-check with small `--preinit-hook` configs and confirm `PASSED` plus sensible state counts.
4. if a run fails, shrink constants until `< 250` nodes and render `graph.dot` to svg.
5. when reference `baseline.txt` files exist, compare `Nodes`, `Valid Nodes` and `Unique states` against them.
