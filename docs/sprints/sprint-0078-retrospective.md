# Sprint 78 Retrospective — Brackets, and Nothing Lost in Silence

**Part 1 finished**: 2027-01-02. Part 2 has not started.
**Phase**: Model Checking Correctness
**Released in**: v0.5.12 (part 1)

## What landed in part 1

- Nested expressions keep their meaning in TLA+, PlusCal, Elixir and symbols
  (ADR-0020). The simulator and TLC agree on the 31 expressions of the plan.
- The Elixir output is Elixir.
- An invariant that is false in the first state is reported by name.

## What the generated expressions found

The plan listed missing brackets. Comparing generated expressions with TLC, and
compiling the Elixir output again, also found these:

- `next :ok, e(a == b)` was written as `ok' = a = b`, which TLA+ rejects.
- The **simulator** rounded `div` and `rem` towards zero. TLA+ rounds down.
- The **simulator** read `range(2, 0)` as `{0, 1, 2}`. In TLA+ it is empty.
- The set of a `forall` or `exists` written outside `e(...)` became an Elixir tuple
  in the TLA+ when it held an `e(...)`.
- In a process, `e(except(:m, self, 1))` put `{:expr, ...}` in the TLA+.
- The importer read `\o` as `seq_concat`, which is not a TLX function.
- The Elixir output left out `extends`.

In the first two simulator faults, TLC was right and the simulator was wrong. The
plan had said that the simulator is right.

## What went well

**TLC as the judge.** 900 generated expressions are in the tests, and 4,800 more
were tried once. None differ.

**Each fix was undone in a copy**, and a test failed each time. The first try at this
for rounding selected the wrong tests and passed.

## Left over

- The Elixir and symbols outputs leave out `pick`, `initial` and `refines` without
  saying so. Added to part 2.
- `ExprParser` does not read `LET`. The importers report it in a comment.
