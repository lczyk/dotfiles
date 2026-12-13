---
name: fizz-mbt
description: create model-based tests (mbt) connecting a fizzbee spec to a real system under test (sut). use when the user has a .fizz spec and wants to generate and run tests against a typescript/playwright ui, go service, rust library, or java app, or when working with fizzbee-mbt adapter code.
---

# fizz-mbt

fizzbee mbt generates exhaustive test sequences from a verified `.fizz` spec and drives them against the real system under test (sut). examples: https://github.com/fizzbee-io/fizzbee-mbt-examples.

## language support

feature | typescript | go | rust | java
---|---|---|---|---
sequential / concurrent testing | yes (coop) | yes | yes | yes
`StateGetter` / `SnapshotStateGetter` / `IGNORE` | yes | yes | yes | yes
`AfterActionHook` / `OverridesProvider` / playwright | yes | -- | -- | --

typescript (primary for ui / e2e) and go have the broadest support.

## workflow

1. verify the spec (`timeout -s KILL 60 fizz spec.fizz` -> `PASSED`). pass `--no-symmetry-reduction` when the spec uses `symmetry.*` values or symmetric roles so persisted states keep concrete identities for mbt replay.
2. scaffold adapters with `fizz mbt-scaffold`.
3. implement only the editable adapter files (leave generated interfaces / test bases untouched):
   - typescript / go: `*_adapters.*` (not `*_interfaces.*` or `*_test.*`)
   - rust: `adapters.rs` (not `traits.rs` or `test.rs`)
   - java: `*ModelAdapter.java`, `*RoleAdapter.java`, `*Test.java` (not `*TestBase.java` or interfaces)
4. start the mbt server: `fizzbee-mbt-server --states_file out/run_<timestamp>/`.
5. run the test suite.

## scaffold commands

```sh
# typescript (plain or playwright browser scaffold -- --playwright implies --gen-adapter)
fizz mbt-scaffold --lang typescript --gen-adapter --out-dir src/fizztests/ spec.fizz
fizz mbt-scaffold --lang typescript --playwright --out-dir src/fizztests/ spec.fizz

# go
fizz mbt-scaffold --lang go --go-package myapp --gen-adapter --out-dir fizztests/ spec.fizz

# rust
fizz mbt-scaffold --lang rust --gen-adapter --out-dir fizztests/ spec.fizz

# java
fizz mbt-scaffold --lang java --java-package org.example.myapp --gen-adapter --out-dir fizztests/ spec.fizz
```

## typescript and playwright

project dep: `@fizzbee/mbt`. generate the starter adapter with `--playwright` (scaffolds browser / page lifecycle, `StateGetter`, `AfterActionHook` and `waitForDOMSettled`), then implement the action methods and `getState()`.

playwright rules:

- **wait with `waitForDOMSettled`, never `waitForTimeout` or `slowMo`** (`waitForDOMSettled(page, { debounceTimeout: 1 })`).
- **use role and test-id locators** (`getByRole`, `getByTestId`), not brittle css selectors.
- **no `expect()` in adapter actions** fizzbee validates via `always assertion` and `getState()`.
- **no parallel ui runs** set `'max-parallel-runs': 0` in `getTestOptions()` (e.g. `'max-seq-runs': 1000`, `'max-fuzz-seq-runs': 4`, `'max-actions': 10`).

state comparison and sentinels (`IGNORE` for non-deterministic fields, fresh `ignored()` per entry for uncompared map keys so map size stays real):

```typescript
async getState(): Promise<Record<string, any>> {
  const items = await page.evaluate(() => {
    const stored = localStorage.getItem('todos');
    return stored ? JSON.parse(stored) : [];
  });
  const todos = new Map<any, any>();
  for (const item of items) {
    todos.set(ignored(), { id: IGNORE, title: item.title, completed: item.completed });
  }
  return { todos };
}
```

fuzzing top-level spec constants with `OverridesProvider` + `fast-check`:

```typescript
import fc from 'fast-check';
import { OverridesBuilder, FuzzOptions, Tuple } from '@fizzbee/mbt';

provideOverrides(builder: OverridesBuilder, options: FuzzOptions): void {
  const samples = fc.sample(
    fc.string({ unit: 'grapheme', minLength: 1, maxLength: 30 }),
    { seed: options.seed, numRuns: 3 }
  );
  builder.setTuple('TODO_STRINGS', new Tuple(...samples));
}
```

## go

module dep: `github.com/fizzbee-io/fizzbee/mbt/lib/go`.

```go
type MyRoleAdapter struct { sut *MySUT }

func (a *MyRoleAdapter) ActionDoThing(args []mbt.Arg) (any, error) {
    return nil, a.sut.DoThing(context.Background())
}
func (a *MyRoleAdapter) GetState() (map[string]any, error) {
    v, err := a.sut.GetValue()
    return map[string]any{"value": v}, err
}

type MyModelAdapter struct { role *MyRoleAdapter }

func (m *MyModelAdapter) Init() error {
    m.role = &MyRoleAdapter{sut: NewMySUT()}
    return nil
}
func (m *MyModelAdapter) Cleanup() error { return m.role.sut.Close() }
func (m *MyModelAdapter) GetState() (map[string]any, error) {
    return nil, mbt.ErrNotImplemented
}
func (m *MyModelAdapter) GetRoles() (map[mbt.RoleId]mbt.Role, error) {
    return map[mbt.RoleId]mbt.Role{{RoleName: "MyRole", Index: 0}: m.role}, nil
}
```

run `fizzbee-mbt-server --states_file specs/out/run_<timestamp>/` in one terminal and `go test ./fizztests` in another.

## starlark to host type mapping

starlark | typescript | go | rust
---|---|---|---
`int` / `float` | `number` | `int64` / `float64` | `i64` / `f64`
`bool` / `string` | `boolean` / `string` | `bool` / `string` | `bool` / `String`
`list` / `tuple` / `set` | `any[]` | `[]any` | `Vec<Value>`
`dict` | `Map<any,any>` | `map[any]any` | `HashMap<Value,Value>`
`None` | `null` | `nil` | `None`
`record` / `struct` | `Record<string,any>` | `map[string]any` | `HashMap<String,Value>`

## implementation tips

- wire `Init()` and `getRoles()` first, run the suite, then fill in actions one by one (returning `NotImplementedError` / `mbt.ErrNotImplemented` for unfinished actions).
- keep `cleanup()` cheap (runs between every trace) and put browser / pool teardown in `cleanupAll()`.
- set `max-parallel-runs: 0` if the sut is not thread-safe.
