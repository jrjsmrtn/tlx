# How to Upgrade from 0.5.7

Versions 0.5.8 to 0.5.14 fix many cases where TLX gave a wrong answer. Version 0.5.7 was
the last one on Hex before them, so you get all the changes at once.

Expect three things:

1. Some specs stop compiling, with a message that says what to rename.
2. **Some specs that passed now fail.** They were broken before, and TLX did not say so.
3. Generated files look different.

With `{:tlx, "~> 0.5.0"}`, run `mix deps.update tlx`. Then follow the steps in order.

## Step 1: Compile, and fix the errors

```bash
mix compile --force
```

### A name that is used twice

TLA+ has one namespace for variables, constants, atoms, actions, invariants and
properties. TLX now checks it. Rename one of the two.

**An action, an invariant or a property with the name of an atom:**

```elixir
# Before
defspec Door do
  variable :door, :closed

  action :open do
    next :door, :open
  end
end
```

```text
:open is the name of an action and also a value.
```

```elixir
# After
defspec Door do
  variable :door, :closed

  action :open_door do
    next :door, :open
  end
end
```

**A key of a map or a record with the name of a variable or a constant:**

```elixir
# Before
defspec Sender do
  variable :count, 0
  variable :last, nil

  action :send do
    guard e(count < 3)
    next :count, e(count + 1)
    next :last, e(record(count: count))
  end
end
```

```text
:count is the name of a variable and also a key of a map or a record.
```

```elixir
# After
defspec Sender do
  variable :count, 0
  variable :last, nil

  action :send do
    guard e(count < 3)
    next :count, e(count + 1)
    next :last, e(record(number: count))
  end
end
```

**A bound name that is already taken:**

```elixir
# Before
defspec Bound do
  variable :n, 0

  action :go do
    next :n, 1
  end

  invariant :positive, e(forall(:n, set_of([1, 2]), n > 0))
end
```

```text
invariant :positive binds :n, which is also a variable.
```

```elixir
# After
defspec Bound do
  variable :n, 0

  action :go do
    next :n, 1
  end

  invariant :positive, e(forall(:i, set_of([1, 2]), i > 0))
end
```

### A process variable used outside its process

Each member of a process now has its own copy of the variables. Outside the process, say
whose copy you read.

```elixir
# Before
defspec Pool do
  constant :workers

  process :worker do
    set :workers
    variable :state, :idle

    action :start do
      guard e(state == :idle)
      next :state, :busy
    end
  end

  invariant :known, e(state == :idle or state == :busy)
end
```

```text
:known uses :state, which has one value for each member of process :worker.
```

```elixir
# After
defspec Pool do
  constant :workers

  process :worker do
    set :workers
    variable :state, :idle

    action :start do
      guard e(state == :idle)
      next :state, :busy
    end
  end

  invariant :known, forall(:p, :workers, e(at(state, p) == :idle or at(state, p) == :busy))
end
```

Variables and actions of a process also need names that the rest of the spec does not use.

### An `atoms` list without the keys

If a spec lists its `atoms`, the keys of its maps and records belong in the list.

```elixir
# Before
defspec Flags do
  atoms [:idle]

  variable :state, :idle
  variable :flags, %{ready: false}
end
```

```text
Atoms used but not listed in `atoms`: :ready.
```

```elixir
# After
defspec Flags do
  atoms [:idle, :ready]

  variable :state, :idle
  variable :flags, %{ready: false}
end
```

### Less common errors

| Message                              | What to do                                                            |
| ------------------------------------ | --------------------------------------------------------------------- |
| `has a map that mixes kinds of keys` | Use one kind of key in a default map: atoms, integers or strings      |
| `has the key :a more than once`      | Remove the repeated key from the `record`                             |
| `uses both branch and pick`          | Split the action in two. This one appears when you check, not compile |
| `has no initial value` (a warning)   | Give the variable a default. For an empty list, write `default: []`   |

## Step 2: Check every spec again

```bash
mix tlx.check MySpec
```

Do this for every spec, also those that compiled without a change. On 0.5.7, TLC reported
no error for each of these broken specs:

| A spec with                                | What 0.5.7 did                                    |
| ------------------------------------------ | ------------------------------------------------- |
| nested operators, such as `(qty + 1) * 10` | Left out the brackets, and checked `qty + 1 * 10` |
| a `process`                                | Checked one worker, whatever the set              |
| `next` beside a `branch` or a `pick`       | Left out that `next`                              |
| `domain` of a map with atom keys           | Did not find the keys                             |
| `in_set(not x, s)`                         | Checked `not in_set(x, s)`                        |

If a check fails now, read the trace. The fault is probably in the spec, and was there
before the upgrade.

## Step 3: Simulate again

```bash
mix tlx.simulate MySpec
```

- The simulator now runs `branch`, `pick` and processes, and uses the value of
  `constant :limit, 3`. It used to ignore them, so it can find new violations.
- It rounds `div` and `rem` down for negative numbers, as TLA+ does.
- It stops with an error for what it cannot run, such as an `initial` constraint. Use
  `mix tlx.check` for those specs.

## Step 4: Write generated files again

Do this if you keep generated files in your repository.

- **PlusCal: always.** On 0.5.7, TLC could report no error for a broken spec, for
  instance one with a single action. The `.cfg` changes too:

  ```bash
  mix tlx.emit MySpec --format pluscal-c --output my_spec.tla --cfg my_spec.cfg
  ```

  PlusCal output leaves out fairness, and the properties that can depend on it. A comment
  in the file names them.
- **TLA+:** the meaning changes where step 2 says so. Elsewhere, expect more brackets.
- **Elixir:** the output is now valid Elixir.

## Step 5: Import again

Do this if you used `mix tlx.import`. The importers left out parts of actions without
saying so, such as the guard of a branch. Import the original files again, and compare the
result with your spec.

What an importer cannot read is now a comment that starts with `not imported`. Search for
it in the new file.

**If you imported a file from someone you do not trust with 0.5.7 or earlier**, read the
generated spec before you compile it. Text in the file could become Elixir code. This is
fixed since 0.5.9.

## If you call TLX from code

- The function `pluscal_symbols` of `TLX.Emitter.Format` is gone. PlusCal uses `tla_symbols`.
- For PlusCal, `TLX.Emitter.Config.emit/2` needs `format: :pluscal`.

The [changelog](https://github.com/jrjsmrtn/tlx/blob/main/CHANGELOG.md) has every change, by version.
