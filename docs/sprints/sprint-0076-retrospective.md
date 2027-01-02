# Sprint 76 Retrospective — Processes, and Code from Imported Files

**Completed**: 2027-01-02
**Phase**: Model Checking Correctness
**Target version**: v0.5.9

## What landed

- Text in an imported file can no longer become code. An expression that does not
  parse becomes a comment, and names are checked.
- A process has a defined meaning (ADR-0018), shared by the TLA+ emitter and the
  simulator.
- PlusCal raises an error for processes, instead of giving a false OK.
- An action, invariant or property with the name of an atom is a compile error.

## What went well

**The table of known answers again.** 15 process specs went into
`TLX.VerdictSpecs`. On the v0.5.8 code, TLC gives a false OK for 2 of them and
stops with an error for 9.

**The name check found a broken example.** `enrichment_example.ex`, shipped with
the `formal-spec` skill, had an action and a state both called `:idle`. SANY
rejects it. No test covered the skill examples. This one now has a SANY test.

**Comparing output before and after.** The order of atoms in sets changes from run
to run, in old code too, so the comparison has to ignore order.

## What the plan missed

- **The TLA+ importer stopped at the first line it could not read**, and dropped
  the rest in silence. Actions with parameters, such as `enter(self)`, triggered
  it every time. They are now reported in comments, and the import continues.
- The name check first refused a spec that refines one defined later in the same
  file. That compiled before, and does again.
- The Elixir output wrote `at(f, x)` inside `e(...)` as `f[x]`, and did not write
  list sets correctly.

## Left over

- Sprint 77: PlusCal, including processes.
- Reading a process back from TLA+.
- A map default with integer keys, `%{1 => 0}`, is written as an invalid TLA+
  record.
- A bound name that hides a variable, as in `forall(:x, ...)` with a variable
  `:x`, is only reported by SANY.
