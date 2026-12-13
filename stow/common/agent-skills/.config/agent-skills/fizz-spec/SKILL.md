---
name: fizz-spec
description: write, edit or review fizzbee (.fizz) specifications for model checking distributed systems and app flows. use when the user asks to model a system, write a formal spec, define invariants or liveness properties, or work on a .fizz file.
---

# fizz-spec

fizzbee is a python-like formal spec language built on starlark. references: [LANGUAGE_REFERENCE.md](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/LANGUAGE_REFERENCE.md) (check the installed release tag -- `main` can run ahead) and [examples index](https://github.com/fizzbee-io/fizzbee/blob/main/examples/references/README.md).

## file structure

```yaml
---
# optional yaml frontmatter
options:
  max_actions: 100
  max_concurrent_actions: 2   # 1 for single-user apps
  crash_on_yield: true        # enable fault injection

action_options:
  "RoleName.ActionName":
    max_actions: 10

deadlock_detection: true      # false for interactive apps
liveness: strict
---
```

body order: top-level constants, pure helper functions, roles, top-level actions (`Init` plus others), then assertions.

## core syntax

### constants and global state

```python
MAX = 10
State = enum('IDLE', 'RUNNING')

action Init:
    counter = 0        # becomes global state
    items = []
    server = Server()  # create role instance
```

### actions

```python
# modifier order: [flow] [fairness] action Name
atomic action Increment:        # atomic = no interleaving
    counter = counter + 1

fair action Progress:           # fair = weak fairness
    require not done
    done = True

atomic fair action Produce:     # both modifiers
    require len(queue) < MAX
    queue.append(item)
```

rules: actions take no parameters. `Init` runs once and its variables become global state. `require condition` disables the action when false. an action is enabled only after executing a simple statement (`=`, method call, `pass`).

### roles

```python
@state(ephemeral=['cache'])     # resets on crash
role Server:
    action Init:
        self.data = {}          # durable role state
        self.cache = {}         # ephemeral

    atomic func Read(key):      # funcs take params and return values
        return self.data.get(key, None)

    action Write:
        key = oneof self.pending_keys
        self.data[key] = self.pending[key]
```

rules: `self.*` is role state (locals are not). `self.__id__` is auto-generated read-only. fizz funcs can only be called from an atomic context or inside roles. assigning a cross-role call directly to role state (`self.x = role.fn()`) crashes -- bind a local var on the previous line first (`tmp = role.fn()`, then `self.x = tmp`).

### flow modifiers

```python
atomic action AllAtOnce:        # one indivisible step
    x = 1
    y = 2

action SerialSteps:             # yields between statements (default)
    x = 1
    y = 2

action Concurrent:
    parallel:                   # explores all interleavings
        x = x + 1
        y = y + 1

action Choose:
    oneof:                      # nondeterministically pick one branch
        status = "success"
        status = "failure"
```

### nondeterminism

```python
x = oneof [1, 2, 3]             # pick one element
x = oneof range(10)             # pick 0..9
x = oneof items                 # empty collection disables the action

oneof x in items:               # pick one x, run body
    process(x)
```

`any` is a deprecated alias for `oneof` and collides with python's `any()`. always use `oneof`.

### assertions

```python
always assertion SafetyProp:           # holds in all states
    return counter >= 0

exists assertion Reachable:            # holds in at least one state
    return counter == MAX

transition assertion Monotonic(before, after):  # holds on every step
    if after.counter != before.counter:
        return after.counter > before.counter
    return True                        # allow stutter steps

eventually always assertion Stabilises:  # needs fairness (weak if continuously enabled)
    return done == True

always eventually assertion Progresses:  # weak fair if continuously enabled, fair+ only if intermittent
    return processed > 0
```

### symmetry reduction

use symmetry for interchangeable values or actors to shrink the state space (`limit` = max _coexisting_ values, not total ever created):

```python
IDS = symmetry.nominal(name="id", limit=3)
id = IDS.fresh()

TEXTS = symmetry.nominal(name="task", limit=3)
v = oneof TEXTS.choices()

symmetric role Worker:
    action Init:
        self.status = "idle"

workers = bag()
workers.add(Worker())   # use bag(), never list, for symmetric roles
```

## data types

type | use | example
---|---|---
`list` | ordered, mutable | `items = []`, `items.append(x)`
`set` | unordered, unique, hashable | `s = set()`, `s.add(x)`
`dict` | key-value, hashable keys | `d = {}`, `d[k] = v`
`bag` | multiset | `b = bag()`, `b.add(x)`
`record` | mutable named struct | `r = record(x=1, y=2)`
`struct` | immutable named struct | `s = struct(x=1)`
`enum` | named constants | `E = enum('A', 'B')`, `E.A`
`genericset` / `genericmap` | non-hashable elements (local scope only) | `gs = genericset()`

## fault injection

`crash_on_yield: true` under `options:` lets roles crash at any yield point. `@state(ephemeral=[...])` fields reset on crash while other `self.*` persist. cross-role calls can also drop (message loss).

## gotchas

- **cross-role returns** `self.x = role.fn()` crashes -- bind a local first: `tmp = role.fn(); self.x = tmp`.
- **no tuple unpacking in `for`** `for k, v in d.items()` fails -- use `for k in d: v = d[k]`.
- **role init order** define globals before creating roles that read them.
- **`require` is not an assertion** `require x >= 0` silently disables the action. use `always assertion`.
- **lists break symmetry** store symmetric role instances in `bag()`, not `[]`.
- **empty `oneof` disables the action** no `require len(xs) > 0` needed.
- **avoid `any`** parse error because `any` is the deprecated choice keyword. use `oneof` for choice, and `all([...])` or `len([x for x in xs if cond]) > 0` for boolean checks.
- **fizz func calls** valid only from an atomic context or inside roles. bind return value to a local before using it in expressions.
- **no `is` operator** compare with `== None`, not `is None`.

## common patterns

### server and client roles

```python
role Server:
    action Init:
        self.store = {}

    atomic func Write(key, value):
        self.store[key] = value

    atomic func Read(key):
        return self.store.get(key, None)

role Client:
    action Init:
        self.result = None

    action DoRead:
        v = server.Read("key")   # local var first
        self.result = v

action Init:
    server = Server()
    client = Client()
```

### message queue

```python
action Init:
    queue = []

atomic fair action Send:
    require len(queue) < MAX
    queue.append(record(id=next_id, body="msg"))

atomic fair action Receive:
    require len(queue) > 0
    msg = queue.pop(0)
    processed = processed + [msg.id]
```

### dynamic roles

```python
symmetric role Employee:
    action Init:
        self.active = True

action Init:
    employees = bag()

action Hire:
    employees.add(Employee())

action Fire:
    target = oneof [e for e in employees if e.active]
    employees = bag([e for e in employees if e.__id__ != target.__id__])
```

## modelling e2e behaviour and requirements

specs also model user-facing apps, ui flows and product contracts for `fizz-mbt`. `System` holds authoritative state (db, localStorage, server), user roles hold view / form state, or a single `App` role suffices when storage and ui never diverge. for interactive apps, set `liveness: "false"`, `deadlock_detection: false`, `max_concurrent_actions: 1`.

mbt-ready conventions:

- **explicit view state** store what the user sees in a field (`self.shown_todos`) updated via `refresh()`.
- **index-based picks** `idx = oneof range(len(self.shown_todos))` passes `args[0]` as a rendered-list index.
- **symmetry ids** `symmetry.nominal` (identity only, uuid v4), `symmetry.ordinal` (relative order, uuid v7), `symmetry.interval` (numeric distance, timestamps).
- **named input constants** top-level tuples (`TODO_STRINGS`) for `OverridesProvider` fuzzing, keeping edge cases (`WHITESPACE_STRINGS = (" ", "")`) separate.

```python
---
liveness: "false"
deadlock_detection: false
options:
  max_concurrent_actions: 1
---

MAX_ITEMS = 3
IDS = symmetry.nominal(name="id", limit=MAX_ITEMS)
INPUT_STRINGS = ("hello", "world", "foo")

role System:
    action Init:
        self.items = {}
        self.view = []

    atomic func refresh():
        self.view = [self.items[id] for id in self.items]

role User:
    action Init:
        self.selected = None

    atomic action AddItem:
        require len(system.items) < MAX_ITEMS
        raw = oneof INPUT_STRINGS
        id = IDS.fresh()
        system.items[id] = record(id=id, text=raw)
        system.refresh()

    atomic action SelectItem:
        require len(system.view) > 0
        idx = oneof range(len(system.view))   # adapter: args[0]
        self.selected = system.view[idx].id

action Init:
    system = System()
    user = User()

always assertion ItemsBounded:
    return len(system.items) <= MAX_ITEMS
```

## reference examples

- [01-02-atomic-action](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/01-02-atomic-action) -- init, atomic action, assertion
- [09-01-always-assertion](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/09-01-always-assertion), [09-02-exists-assertion](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/09-02-exists-assertion), [09-03-transition-assertion](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/09-03-transition-assertion) -- always, exists, transition
- [11-01-simple-role](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/11-01-simple-role) -- two-role communication
- [13-02-01-two-phase-commit](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/13-02-01-two-phase-commit) -- distributed protocol
- [14-03-role-crash-ephemeral](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/14-03-role-crash-ephemeral) -- crash-on-yield and ephemeral state
- [16-02-symmetric-roles](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/16-02-symmetric-roles), [16-05-nominal-symmetry](https://github.com/fizzbee-io/fizzbee/tree/main/examples/references/16-05-nominal-symmetry) -- symmetric roles and nominal symmetry
