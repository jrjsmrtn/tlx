# DSL Reference

Complete reference for the `defspec` grammar. For the auto-generated entity listing with all options, see [DSL-TLX.md](../../documentation/dsls/DSL-TLX.md).

## Spec Structure

```elixir
import TLX

defspec MySpec do
  # Additional TLA+ modules (optional)
  extends [:Sequences]

  # Variables (state)
  variable :name, default_value

  # Atoms used as values (optional; closed when given)
  atoms [:idle, :active]

  # Constants (model parameters)
  constant :name

  # Custom initial constraints
  initial do
    constraint e(expression)
  end

  # Actions (state transitions)
  action :name do
    guard(e(condition))        # or: await(e(condition))
    fairness :weak             # or: :strong
    next :var, value
    next :var, e(expression)
    next var1: val1, var2: val2  # batch form

    # Non-deterministic branches
    branch :name do
      guard(e(condition))
      next :var, value
    end

    # Non-deterministic pick from set
    pick :var, :set do
      next :other_var, e(var)
    end
  end

  # Safety invariants
  invariant :name, e(expression)

  # Temporal properties
  property :name, always(e(expression))
  property :name, eventually(e(expression))
  property :name, always(eventually(e(expression)))
  property :name, leads_to(e(p), e(q))

  # Concurrent processes
  process :name do
    set(:constant_name)
    fairness :weak
    variable :local_var, default

    action :name do
      # same as top-level actions
    end
  end

  # Refinement
  refines AbstractSpec do
    mapping :abstract_var, e(concrete_expression)
  end
end
```

## Variables

```elixir
variable :x, 0                          # integer default
variable :state, :idle                   # atom default
variable :flag, false                    # boolean default
variable :items, [1, 2]                  # list (TLA+ sequence) default
variable :x, type: :integer, default: 0  # explicit type (documentation only)
variable :voted, nil                     # nil is a value of its own
variable :queue, default: []             # empty list: `variable :queue, []` does not work
```

Elixir passes `[]` in `variable :queue, []` as an empty list of options, so the variable gets no default. TLX warns about a variable with no initial value, unless an `initial` constraint mentions it.

`nil` is declared as a TLA+ model value when a spec uses it. It does not need listing in `atoms`.

Type annotations are for documentation — TLX doesn't enforce types. TLC uses the auto-generated `type_ok` invariant for type checking.

## Constants

```elixir
constant :max_retries
constant :nodes
```

Constants are bound at model-checking time via the `.cfg` file or `--model-values` flag.

## Atoms

```elixir
atoms [:idle, :active, :failed]
```

Lists the atoms a spec uses as values, such as its state names. TLA+ has no atoms, so TLX declares each one as a model value.

The declaration is optional. Without it, TLX finds the atoms itself, and a misspelled one silently becomes a new value:

```elixir
next :state, :actve      # a third state, and TLC may still report no error
```

With it, the list is closed. Using an atom that is not listed is a compile error:

```
Atoms used but not listed in `atoms`: :actve (did you mean :active?). Fix the name or add it to the list.
```

- An atom declared with `constant` does not need listing. The same name in both is an error.
- An atom may be listed without being used.
- A spec that `refines` another does not list the atoms and constants of that spec.
- Set names, as in `pick :node, :nodes`, are not atoms in this sense. Declare them with `constant`.

To require the list across a project, see [Require Explicit Atoms with Credo](../howto/require-explicit-atoms.md).

## Actions

```elixir
action :name do
  guard(e(condition))   # boolean guard (alias: await)
  fairness :weak        # WF_vars(name) — or :strong for SF
  next :var, value      # set next-state value
end
```

**Guards**: `guard` and `await` are interchangeable. Cannot use both on the same action.

**Fairness**: `:weak` means the action fires if it stays continuously enabled. `:strong` means it fires if it's enabled infinitely often.

## Branches

```elixir
action :provision do
  guard(e(state == :pending))

  branch :success do
    next :state, :provisioned
  end

  branch :failure do
    next :state, :failed
  end
end
```

TLC explores all branches exhaustively. A variable that a branch does not set keeps its value. A `next` outside the branches applies to all of them.

## Pick (Non-Deterministic Choice)

```elixir
action :serve do
  pick :req, :requests do
    next :current, e(req)
  end
end
```

Emits `\E req \in requests : ...` in TLA+ and `with (req \in requests) { ... }` in PlusCal.

The set can be a name, a list, or any set expression:

```elixir
pick :v, :nodes do ... end             # a constant or variable
pick :v, [1, 2] do ... end             # {1, 2}
pick :v, range(1, 3) do ... end        # 1..3
pick :v, e(range(1, x + 1)) do ... end # depends on the state
```

- The action is disabled when the set is empty.
- Several picks in one action are combined: every combination is explored.
- A `next` outside the picks applies to all of them.
- An action cannot have both `branch` and `pick`.

## Invariants

```elixir
invariant :name, e(boolean_expression)
```

Checked in every reachable state. Violation stops TLC with a counterexample trace.

## Properties

```elixir
property :name, always(e(p))                    # []P
property :name, eventually(e(p))                # <>P
property :name, always(eventually(e(p)))         # []<>P
property :name, leads_to(e(p), e(q))            # P ~> Q
```

Temporal properties are checked over infinite behaviors, not individual states.

## Processes

```elixir
process :worker do
  set(:nodes)
  fairness :weak
  variable :local_state, :idle

  action :work do
    guard(e(local_state == :idle))
    next :local_state, :working
  end
end
```

Any member of the set can act at any step, whenever a guard holds.

- **Set**: a constant (`:nodes`), a list (`[:p1, :p2]`), or a set expression (`range(1, 3)`).
- **Variables**: each member has its own copy. Inside the process, `local_state` is the value of the member that acts.
- **`self`**: the member that acts, as in `guard(e(turn == self))`. Inside a process, `self` cannot name anything else.
- **Fairness**: applies to each member. An action can set its own.
- **Names**: variables and actions need names used nowhere else in the spec.

Outside the process, read the value of one member with `at`:

```elixir
invariant :one_at_a_time,
          forall(:p, :nodes, forall(:q, :nodes,
            e(p == q or at(local_state, p) != :working or at(local_state, q) != :working)))
```

Using `local_state` there without `at` is a compile error. See [ADR-0018](../adr/0018-what-a-process-means.md).

PlusCal output does not support processes yet, and raises an error. Use `mix tlx.emit --format tla` or `mix tlx.check`.

## Refinement

```elixir
refines AbstractSpec do
  mapping :abstract_var, e(concrete_expression)
end
```

Generates TLA+ `INSTANCE AbstractSpec WITH abstract_var <- concrete_expression`. TLC checks that the concrete spec's behaviors satisfy the abstract spec's `Spec` formula.

## Custom Init

```elixir
initial do
  constraint e(x >= 0 and x <= 10)
end
```

Constraints are added to the auto-generated `Init` predicate alongside variable defaults.

## Expression Functions

For the complete list of operators, functions, and patterns valid inside `e()`, see the [Expression Reference](expressions.md).
