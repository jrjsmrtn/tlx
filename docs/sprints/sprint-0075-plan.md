# Sprint 75 — Wrong Results from the Simulator and the Emitters

**Target Version**: v0.5.8
**Phase**: Model Checking Correctness
**Status**: Complete

## Goal

TLX must not report "OK" for a spec it did not check, and must not emit TLA+
that TLC cannot run. This started as four small fixes recorded in Sprints 72 to
74. Reproducing them showed that three are symptoms of larger faults.

## What was reproduced

Measured on v0.5.7, 2027-01-02.

### The simulator

Each spec below breaks its invariant, except where noted.

| Spec                                              | `TLX.Simulator.simulate` returns                                  |
| ------------------------------------------------- | ----------------------------------------------------------------- |
| Plain `next` breaks the invariant                 | Violation, correct                                                |
| `branch` breaks it                                | **OK**. Branches are ignored                                      |
| `pick` breaks it                                  | **OK**. Picks are ignored                                         |
| A process breaks it                               | **OK**. Processes are ignored                                     |
| `constant :max, 3`, and the invariant holds       | **Violation**. The value is ignored unless passed in `constants:` |
| `initial` sets the state, and the invariant holds | **Violation**. `initial` is ignored                               |

### Defaults

| Declaration                | Result                               |
| -------------------------- | ------------------------------------ |
| `variable :q, []`          | No default, and nothing in `Init`    |
| `variable :v, nil`         | Nothing in `Init`                    |
| `variable :q, default: []` | Correct                              |
| `e(v == nil)`              | Emits `nil`, which is never declared |

A variable missing from `Init` makes TLC stop with "current state is not a legal
state". **`Examples.RaftLeader` and `Examples.TwoPhaseCommit` both fail this way**,
so neither can be model-checked. SANY accepts them, and no test runs TLC on them.

### `pick`

Only a set name works. Every other set is written as Elixir, in TLA+ and in
PlusCal:

| Set              | Emitted                      |
| ---------------- | ---------------------------- |
| `:nodes`         | `\E v \in nodes`, correct    |
| `[1, 2]`         | `\E v \in [1, 2]`            |
| `set_of([1, 2])` | `\E v \in {:set_of, [1, 2]}` |
| `range(1, 2)`    | `\E v \in {:range, 1, 2}`    |

### `mix tlx.watch`

It calls `FileSystem` without checking that the optional dependency is present.

## Scope

1. **Simulator.**
   - Support `branch` and `pick`, with the meaning the TLA+ emitter gives them.
   - Use the values bound by `constant`. The `constants:` option overrides them.
   - Raise an error that names the construct for processes, `initial`, and a
     `pick` from a constant that has no set. An error is better than a false OK.
2. **Defaults.** Tell "no default" apart from `nil` and `[]`, and write both to
   `Init`.
3. **`nil` as a value.** Declare it as a model value, `CONSTANT nil = nil`, when
   a spec uses it. It does not need listing in `atoms`. This needs an ADR, which
   also decides what PlusCal emits, since atoms are strings there.
4. **`pick` sets.** Format them like any other expression, in the TLA+ emitter
   and both PlusCal emitters. A plain list means a set.
5. **`mix tlx.watch`.** Stop with a message that says which dependency to add.
6. **Examples.** Run TLC on every example in the integration tests.

## Order

Simulator first, because a false OK is the most harmful. Then defaults and `nil`
together, then `pick`, then the rest.

## Open questions

- **`TwoPhaseCommit` may have a real fault.** With `nil` declared by hand, TLC
  runs it and reports that a temporal property is violated. The cause is not
  known yet: the spec, its fairness, or the emitter.
- **`RaftLeader` has a large state space.** With `nil` declared by hand, TLC had
  found no error after 55 seconds and 1.3 million states, and had not finished.
  The test needs a smaller bound.

## Out of scope

- Simulating processes. They need state per process, so they get an error now
  and their own sprint later.
- **Processes in the TLA+ emitter.** A process with `set :procs` was emitted as
  one ordinary action, with no mention of `procs`. That looks wrong for more than
  one process. PlusCal output was not checked. It needs its own investigation.

## Acceptance Criteria

- [x] Each row marked wrong above has a test, written before the fix
- [x] For a set of small specs, the simulator and TLC agree on whether the
      invariant holds
- [x] No construct is skipped silently by the simulator
- [x] TLC runs every example to the end, with the expected result
- [x] SANY accepts each `pick` form, and translated PlusCal too
- [x] Specs that do not use these constructs emit the same TLA+ as before
- [ ] All pre-push gates and CI pass

## Risk

Specs that the simulator called OK may now fail or raise an error. That is the
purpose, but the changelog must say so at the top.
