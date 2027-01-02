# Sprint 78 Retrospective — Brackets, and Nothing Lost in Silence

**Completed**: 2027-01-02, both parts
**Phase**: Model Checking Correctness
**Released in**: v0.5.12 (part 1), v0.5.13 (part 2)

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

## What landed in part 2

- Both importers read what TLX writes, or say what they leave out (ADR-0021).
- The Elixir output of every spec in the tests gives the same TLA+ when compiled.
- Maps with any one kind of key work in TLC. `:>` and `@@` were chosen over
  `[k \in S |-> ...]`, which needs a bound name that could be taken.
- A taken name is a compile error. TLC showed that only names defined _above_ the
  expression are refused, so the check follows the order of the file.
- `--cfg` writes the configuration. It never writes a file that was not named.

## What went wrong in part 2

- **The plan listed PlusCal losses only.** The TLA+ importer had worse ones, and on
  files that TLX wrote, which ADR-0013 promises to read without loss. It was found by
  trying one spec that uses everything, before any code was written.
- The tests of that promise compared names and single expressions. They now compare
  whole files.

## Left over

- **A map or record with atom keys cannot be read with an atom in TLC.** `%{p1: false}`
  is a TLA+ record, whose keys are strings, and `at(flags, :p1)` asks for a model
  value. TLC stops with an error, while the simulator answers.
- A PlusCal step without a loop runs once. It is imported as an action, which can run
  again. TLX 0.5.10 wrote this form itself.
- Refinements are reported, not read.
- `ExprParser` does not read `LET`. The importers report it in a comment.
