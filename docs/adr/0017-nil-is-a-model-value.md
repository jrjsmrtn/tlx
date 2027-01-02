# 17. `nil` Is a Model Value

Date: 2027-01-02

## Status

Accepted. [ADR-0019](0019-pluscal-macros-in-one-loop.md) replaces point 2.

## Context

Elixir specs use `nil` for "nothing yet": `variable :voted, nil`, then `guard e(voted == nil)`. TLA+ has no such value.

Until v0.5.7, TLX treated `nil` as if it were absent:

- `variable :v, nil` was the same as `variable :v`, so `v` was missing from `Init` and TLC stopped before the first state.
- `e(v == nil)` was emitted as `v = nil`, with `nil` never declared.

Two of the five hand-written examples, `RaftLeader` and `TwoPhaseCommit`, could not be model-checked for this reason.

## Decision

`nil` is a model value, like any other atom.

1. **TLA+ and `.cfg`**: a spec that uses `nil` declares it (`CONSTANTS nil`, `CONSTANT nil = nil`). A spec that does not use it is emitted as before.
2. **PlusCal**: `nil` is the string `"nil"`, because PlusCal output writes every atom as a string.
3. **Defaults**: an explicit `nil` is an initial value and is written to `Init`. `TLX.Variable` has a `has_default?` field, because `default: nil` alone cannot say which case it is.
4. **`atoms` lists** (ADR-0016) do not need `nil`. It is part of Elixir, so it cannot be a misspelled state name. The Credo check does not report it either.
5. **No initial value** is a warning at compile time, unless an `initial` constraint mentions the variable. The simulator refuses such a spec.

## Alternatives considered

- **Reject `nil`** and ask for an atom such as `:none`. Simple, but it refuses a natural Elixir idiom that already appears in the examples and in extracted GenServer fields.
- **Emit the string `"nil"` in TLA+ too.** TLC raises an error when it compares a string with an integer, so `v == nil` would fail once `v` holds a number. A model value can be compared with anything.
- **Require `nil` in `atoms`.** It adds a word to every such list and catches no mistake.

## Consequences

**Positive**: specs that use `nil` can be model-checked, and the simulator and TLC read them the same way.

**Negative**:

- In PlusCal, comparing `"nil"` with a number is an error in TLC. This already applied to every other atom.
- `variable :q, []` still gives no default. Elixir passes `[]` as an empty list of options, and Spark cannot tell the two apart. The warning names the form that works, `default: []`.

## References

- [ADR-0007](0007-auto-declare-atom-model-values.md) — automatic declaration of atoms
- [ADR-0016](0016-explicit-atoms-closed-declaration.md) — the closed `atoms` list
