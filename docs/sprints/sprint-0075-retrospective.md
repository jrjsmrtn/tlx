# Sprint 75 Retrospective — Wrong Results from the Simulator and the Emitters

**Completed**: 2027-01-02
**Phase**: Model Checking Correctness
**Target Version**: v0.5.8

## What landed

- The simulator runs `branch` and `pick`, uses constant values, and raises an
  error for anything it cannot run.
- `nil` and empty-list defaults reach `Init`, and `nil` is a model value
  (ADR-0017).
- `pick` and the quantifiers accept any set.
- TLC runs on all nine examples in the integration tests.

## What went well

**One table of specs with known answers, run through both the simulator and
TLC.** `TLX.VerdictSpecs` has 22 small specs. Before the fix, 19 of the 31
simulator tests built on it failed. Adding a construct to the table now tests
both sides.

**Running TLC on every example.** SANY had accepted specs that cannot work:

| Example             | Fault                                                                           |
| ------------------- | ------------------------------------------------------------------------------- |
| `TwoPhaseCommit`    | Liveness property without fairness. This answers the plan's open question       |
| `Mutex`             | The same                                                                        |
| `ProducerConsumer`  | Counters grow without end, so TLC never finishes                                |
| `RaftLeader`        | Terms grow without end. Now bounded by `max_term`                               |
| `DoorLock`          | An event and a state share a name, which TLA+ does not allow                    |
| `ConnectionSpec`    | The same, and a liveness property without fairness                              |
| `AppSupervisorSpec` | The pattern counted crashes as restarts, so its own invariant could be violated |

**Comparing the output of every spec before and after.** It showed an unintended
change to the `symbols` format, which was reverted.

## What the plan missed

Found while writing the tests, and fixed here:

- A `next` beside `branch` or `pick` was dropped from the TLA+, and its variable
  marked `UNCHANGED`. Two picks in one action contradicted each other.
- A list as a value in `next` was written as Elixir.
- `type_ok` ignored values assigned in `pick`, so it could report a violation
  that was not there.
- PlusCal output ignored `extends`.

The plan also promised to write `variable :q, []` to `Init`. That is not
possible: Spark receives `[]` as an empty list of options. It is a compile-time
warning instead.

## Left for Sprint 76

- Processes, in the TLA+ emitter and the simulator.
- **PlusCal assigns in sequence.** `next :a, e(b)` and `next :b, e(a)` swap the
  two values in TLA+, but become `a := b; b := a` in PlusCal, which does not.
- An action or invariant with the name of an atom is only reported by SANY. The
  `StateMachine` pattern now rejects it, but a hand-written spec does not.
- The `.tla` and `.pluscal.tla` files in `examples/` are old output. Nothing
  regenerates them.
