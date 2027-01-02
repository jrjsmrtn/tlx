# Sprint 73 — The `atoms` Declaration

**Target Version**: to be decided at release
**Phase**: Model Checking Correctness
**Status**: Implemented

## Goal

Implement ADR-0016: an optional, closed list of the atoms a spec uses as
values, so that a misspelled atom stops compilation.

## Scope

1. `atoms` option, and a transformer that enforces the five rules of ADR-0016.
   It also rejects a name that is both an atom and a variable. The ADR does not
   mention that case, and the name would otherwise be dropped without a message.
2. Atoms and constants of a refined spec are declared in the refining spec,
   with their bound values.
3. The Elixir and symbols emitters write `atoms` and constant values back.

## Acceptance Criteria

- [x] Each ADR-0016 rule has a test, written before the code
- [x] Specs without `atoms` behave as before
- [x] SANY accepts an explicit spec, and a refinement of a spec that declares
      its model values with `constant`
- [x] Elixir output for a spec with `atoms` compiles and keeps the declaration
- [ ] All pre-push gates and CI pass (pending the push)

## Follow-ups

- Sprint 74: the Credo plugin (ADR-0015), which will recommend `atoms`.
- Still open from Sprint 72: `variable :x, []`, `pick` over a plain list, and
  SANY checks on translated PlusCal.
- The Elixir emitter does not write `extends`, `initial`, `pick` or `refines`.
