# TLX Usage Rules

TLX is a Spark DSL for writing TLA+/PlusCal specifications in Elixir with TLC model checking. It includes extractors for auto-generating specs from existing code, OTP verification patterns, diagram emitters, and AI agent skills.

## Core Concepts

- Specs are defined with `defspec Name do ... end` after `import TLX`
- `extends [:Sequences]` adds extra TLA+ modules (Integers + FiniteSets always included)
- Use `e(expr)` to capture Elixir expressions as TLA+ AST
- Variables: `variable :name, default_value` (empty list: `variable :name, default: []`, because `variable :name, []` sets no default)
- Constants: `constant :name` (uninterpreted model value, e.g. node names) or
  `constant :name, value` to bind a scalar. Use the scalar form whenever the
  spec compares against the constant or does arithmetic on it — TLC can neither
  order nor add a model value. Override at check time with
  `mix tlx.check Spec --constant 'name=value'`.
- Atoms: `atoms [:idle, :active]` optionally lists the atoms used as values. When
  present it is closed: an unlisted atom is a compile error. Prefer it in specs
  you keep, because a misspelled atom otherwise becomes a new state silently.
  The opt-in Credo check `TLX.Credo.Check.ExplicitAtoms` reports specs without it
- Actions: `action :name do guard(...); next :var, value end`
- Branches: `branch :name do ... end` inside actions for non-deterministic choice
- Pick: `pick :var, :set do ... end` for non-deterministic selection. The set is a name, a list or a set expression. Do not combine with `branch` in one action
- Processes: `process :worker do set(:procs); variable :state, :idle; action ... end`. Each member of the set has its own `state`, and `self` is the member that acts. Outside the process, read one member: `forall(:p, :procs, e(at(state, p) != :bad))`. PlusCal output leaves out fairness, so check liveness with `mix tlx.check`
- Names: an action, invariant or property cannot have the name of an atom used as a value
- Invariants: `invariant :name, e(boolean_expression)`
- Properties: `property :name, always(eventually(e(...)))`
- Refinement: `refines AbstractSpec do mapping :var, e(expr) end`

## OTP Verification Patterns

Reusable macros that generate complete specs from declarative options:

```elixir
# State machine (gen_statem)
use TLX.Patterns.OTP.StateMachine,
  states: [:idle, :running], initial: :idle,
  events: [start: [from: :idle, to: :running]]

# GenServer (multi-field)
use TLX.Patterns.OTP.GenServer,
  fields: [status: :idle, deps_met: true],
  calls: [check: [next: [status: :in_sync]]],
  casts: [drift: [next: [status: :drifted]]]

# Supervisor (restart strategies)
use TLX.Patterns.OTP.Supervisor,
  strategy: :one_for_one, max_restarts: 3, children: [:db, :cache]
```

## Extractors

Auto-generate spec skeletons from existing code:

| Source                    | Command                                     | Method                |
| ------------------------- | ------------------------------------------- | --------------------- |
| Elixir gen_statem         | `mix tlx.gen.from_state_machine Module`     | Source AST            |
| Elixir GenServer          | `mix tlx.gen.from_gen_server Module`        | Source AST            |
| Phoenix LiveView          | `mix tlx.gen.from_live_view Module`         | Source AST            |
| Erlang gen_server/gen_fsm | `mix tlx.gen.from_erlang :module`           | BEAM abstract_code    |
| Ash.StateMachine          | `mix tlx.gen.from_ash_state_machine Module` | Runtime introspection |
| Reactor workflow          | `mix tlx.gen.from_reactor Module`           | Spark introspection   |
| Broadway pipeline         | `mix tlx.gen.from_broadway Module`          | Source AST            |

All extraction tasks accept `--output file.ex` and `--format pattern|codegen`.

## Expression Helpers

- `e(if cond, do: x, else: y)` — IF/THEN/ELSE (natural Elixir syntax inside `e()`)
- `ite(cond, then, else)` — IF/THEN/ELSE (outside `e()`)
- `let_in(:var, binding, body)` — LET/IN local definitions
- `forall(:var, :set, expr)` / `exists(:var, :set, expr)` — quantifiers (work inside `e()`)
- `at(f, x)` — function application (`f[x]`)
- `except(f, x, v)` — functional update (`[f EXCEPT ![x] = v]`)
- `choose(:var, :set, expr)` — deterministic choice (`CHOOSE`)
- `filter(:var, :set, expr)` — set comprehension (`{var \in set : expr}`)
- `case_of([{cond, val}, ...])` — multi-way conditional (`CASE`)
- `union/2`, `intersect/2`, `subset/2`, `cardinality/1`, `set_of/1`, `in_set/2` — set operations
- `record(a: 1, b: 2)` — map with atom keys (`(a :> 1 @@ b :> 2)`). Read a field with `at(r, :a)`. A key cannot be the name of a variable, a constant or an action
- `except_many(f, [{k1, v1}, ...])` — multi-key EXCEPT
- `domain(f)` — keys of a function (`DOMAIN f`)
- `implies(p, q)` / `equiv(p, q)` — implication (`=>`) and equivalence (`<=>`)
- `range(a, b)` — integer range set (`a..b`)
- `len/1`, `append/2`, `head/1`, `tail/1`, `sub_seq/3` — sequence operations (requires EXTENDS Sequences)

## Mix Tasks

### Emit and verify

- `mix tlx.emit MySpec --format tla|pluscal-c|pluscal-p|elixir|dot|mermaid|plantuml|d2|symbols` — emit specification or diagram. `--cfg FILE` also writes the TLC configuration
- `mix tlx.check MySpec` — emit TLA+, run TLC
- `mix tlx.simulate MySpec --runs 100` — Elixir random walk simulation (refuses `initial`; bind constants with `--constant max=3`)
- `mix tlx.import spec.tla --format tla|pluscal` — import TLA+/PlusCal to TLX DSL
- `mix tlx.list` — discover spec modules in the project
- `mix tlx.watch MySpec` — auto-simulate on file changes

### Check running code against a spec

In an ExUnit test, for a `GenServer` or a `gen_statem`:

```elixir
watch = TLX.Conformance.watch(pid, MySpec, fn s -> %{state: s.status} end)
# call the process
TLX.Conformance.assert_allowed(watch)
```

- Show every spec variable that the code has a value for. What the function leaves out cannot fail.
- For a `gen_statem`, use `fn name, data -> ... end`. With one argument, a fault in the data is not found.
- One callback has to be one action of the spec. If the message names two actions and the code is right, make them one in the spec.
- Give each constant a small value: `constants: %{max: 3}`.
- For LiveView or Ash, use `TLX.Conformance.new/2`, then `observe/2` before the first action and after each one.

### Extract spec skeletons

- `mix tlx.gen.from_state_machine MyModule` — from gen_statem
- `mix tlx.gen.from_gen_server MyModule` — from GenServer
- `mix tlx.gen.from_live_view MyModule` — from Phoenix LiveView
- `mix tlx.gen.from_erlang :module` — from Erlang gen_server/gen_fsm
- `mix tlx.gen.from_ash_state_machine MyModule` — from Ash.StateMachine
- `mix tlx.gen.from_reactor MyModule` — from Reactor workflow
- `mix tlx.gen.from_broadway MyModule` — from Broadway pipeline

## Agent Skills

TLX ships 4 agent skills via [usage_rules](https://hexdocs.pm/usage_rules/):

- **`formal-spec`** — full formal specification workflow: ADR → abstract spec → extract concrete skeleton → enrich with invariants/properties → refinement check → CI integration
- **`spec-audit`** — scan a project for extractable modules, report spec coverage, prioritize verification targets
- **`visualize`** — generate state machine diagrams in DOT, Mermaid, PlantUML, or D2
- **`spec-drift`** — detect when implementation code has changed but specs haven't been updated

## Documentation Lookup

```
mix usage_rules.docs TLX.Spec
mix usage_rules.docs TLX.Temporal
mix usage_rules.docs TLX.Sets
mix usage_rules.search_docs "refinement" -p tlx
```

## Common Patterns

- Model non-deterministic outcomes (provider calls) as `branch :success / :failure`
- Use separate variables for sub-states (e.g., `:maintenance_op` alongside `:state`)
- Keep model values small for TLC (e.g., `max_concurrent = 2`)
- Empty branches cause TLC errors — always set all variables in every branch
- Atom values are auto-declared as TLA+ CONSTANTS, unless `atoms` lists them
- Start with OTP patterns for initial verification, switch to defspec when you need branches/properties/refinement
