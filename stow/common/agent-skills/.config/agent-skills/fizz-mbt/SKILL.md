---
name: fizz-mbt
description: create model-based tests (mbt) connecting a fizzbee spec to a real system under test (sut). use when the user has a .fizz spec and wants to generate and run tests against a typescript/playwright ui, go service, rust library, or java app, or when working with fizzbee-mbt adapter code.
---

# fizz-mbt

fizzbee mbt generates exhaustive test sequences from a verified `.fizz` spec and drives them against the real system under test (sut). examples: https://github.com/fizzbee-io/fizzbee-mbt-examples.

## language support

feature | typescript | go | rust | java
---|---|---|---|---
sequential testing | yes | yes | yes | yes
concurrent testing | yes (cooperative) | yes | yes | yes
`StateGetter` / `SnapshotStateGetter` | yes | yes | yes | yes
sentinels (`IGNORE`) | yes | yes | yes | yes
`AfterActionHook` | yes | -- | -- | --
`OverridesProvider` (fuzzing) | yes | -- | -- | --
playwright utilities | yes | -- | -- | --

typescript and go have the broadest support, with typescript as the primary target for ui / e2e tests.

## workflow

1. verify the spec (`timeout -s KILL 60 fizz spec.fizz` -> `PASSED`).
2. scaffold adapters with `fizz mbt-scaffold`.
3. implement the adapter methods.
4. start the mbt server: `fizzbee-mbt-server --states_file out/run_<timestamp>/`.
5. run the test suite.

## scaffold commands

```sh
# typescript
fizz mbt-scaffold --lang typescript --gen-adapter --out-dir src/fizztests/ spec.fizz

# go
fizz mbt-scaffold --lang go --go-package myapp --gen-adapter --out-dir fizztests/ spec.fizz

# rust
fizz mbt-scaffold --lang rust --gen-adapter --out-dir src/fizztests/ spec.fizz

# java
fizz mbt-scaffold --lang java --java-package org.example.myapp --gen-adapter --out-dir fizztests/ spec.fizz
```

scaffolding creates three files per spec:

file | role | edit
---|---|---
`*_interfaces.*` | role and model interfaces from the spec | no
`*_adapters.*` | stub methods to implement | yes
`*_test.*` | test runner wiring | no

## typescript and playwright

project dep: `@fizzbee/mbt`.

### model adapter

```typescript
import { Model, Role, StateGetter, AfterActionHook, OverridesProvider,
         OverridesBuilder, FuzzOptions, Arg, IGNORE, ignored } from '@fizzbee/mbt';
import { waitForDOMSettled } from '@fizzbee/mbt/playwright';

export class MyModelAdapter implements MyModel, AfterActionHook, OverridesProvider {
  private page?: Page;

  async init(): Promise<void> {
    this.page = await browser.newPage();
    await this.page.goto('http://localhost:3000');
  }

  async cleanup(): Promise<void> {
    await this.page?.close();
  }

  async cleanupAll(): Promise<void> {
    await browser.close();
  }

  async afterAction(): Promise<void> {
    await waitForDOMSettled(this.page!, { debounceTimeout: 1 });
  }

  async getRoles(): Promise<Map<string, Role>> {
    return new Map([['MyRole#0', this.myRole]]);
  }
}
```

### playwright rules

- **wait with `waitForDOMSettled`, never `waitForTimeout` or `slowMo`** arbitrary delays flake on slow machines, while `waitForDOMSettled(page, { debounceTimeout: 1 })` waits for dom mutations to stop.
- **use role and test-id locators** prefer `getByRole` and `getByTestId` over brittle css selectors like `locator('.todo-item')`.
- **no `expect()` in adapter actions** fizzbee validates via `always assertion` and `getState()`. adapter actions should only drive the ui.
- **no parallel ui runs** playwright is not thread-safe, so set `'max-parallel-runs': 0` in `getTestOptions()` (e.g. `'max-seq-runs': 1000`, `'max-fuzz-seq-runs': 4`, `'max-actions': 10`).

### state comparison and sentinels

expose dom or storage state from `getState()`. use `IGNORE` for non-deterministic fields (like db-generated ids) and a fresh `ignored()` per entry for uncompared map keys so the map keeps its real size:

```typescript
async getState(): Promise<Record<string, any>> {
  const items = await page.evaluate(() => {
    const stored = localStorage.getItem('todos');
    return stored ? JSON.parse(stored) : [];
  });

  const todos = new Map<any, any>();
  for (const item of items) {
    todos.set(ignored(), {
      id: IGNORE,
      title: item.title,
      completed: item.completed,
    });
  }
  return { todos };
}
```

### fuzzing with `OverridesProvider`

replace top-level spec constants with seeded `fast-check` samples per fuzz run:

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
    return map[mbt.RoleId]mbt.Role{
        {RoleName: "MyRole", Index: 0}: m.role,
    }, nil
}
```

run the server in one terminal (`fizzbee-mbt-server --states_file specs/out/run_<timestamp>/`) and `go test ./fizztests` in another.

## starlark to host type mapping

starlark | typescript | go | rust
---|---|---|---
`int` | `number` (int) | `int64` | `i64`
`float` | `number` | `float64` | `f64`
`bool` | `boolean` | `bool` | `bool`
`string` | `string` | `string` | `String`
`list` / `tuple` / `set` | `any[]` | `[]any` | `Vec<Value>`
`dict` | `Map<any,any>` | `map[any]any` | `HashMap<Value,Value>`
`None` | `null` | `nil` | `None`
`record` / `struct` | `Record<string,any>` | `map[string]any` | `HashMap<String,Value>`

## implementation tips

- wire `Init()` and `getRoles()` first, run the suite, then fill in actions one by one.
- return `NotImplementedError` / `mbt.ErrNotImplemented` for unfinished actions so the runner skips them cleanly.
- keep `cleanup()` cheap since it runs between every trace, and put browser / pool teardown in `cleanupAll()`.
- set `max-parallel-runs: 0` if the sut is not thread-safe.
