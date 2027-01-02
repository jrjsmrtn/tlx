# Sprint 77 Retrospective — PlusCal Gives the Right Answer

**Completed**: 2027-01-02
**Phase**: Model Checking Correctness
**Released in**: v0.5.10 (part 1), part 2 not released yet

## What landed

- Part 1: the PlusCal importer keeps guards, invariants and branches. v0.5.9 had
  broken the first two.
- Part 2: TLC gives the same answer for a spec through TLA+, PlusCal C and PlusCal P,
  processes included, or TLX raises an error (ADR-0019).
- The importer reads everything that PlusCal output writes.

## What went well

**One table for three outputs.** `TLX.VerdictSpecs` runs through TLA+ and both
PlusCal syntaxes. New rows found two faults in the new code before it was
committed: a process called `:main` clashed with the process that TLX adds, and an
`initial` set was written as Elixir terms.

**Writing, importing and writing again** compares the whole text, so it covers
names, guards, choices and sets without a list of things to look at.

**Measuring the keywords.** Each PlusCal keyword was tried as an atom and as a
macro name. `macro` and `exit` are allowed, which a list from memory would miss.

## What went wrong

- v0.5.9 broke the PlusCal importer, and no test noticed. The examples now make the
  round trip in the unit tests, which run in CI.
- The atom `nil` vanished from the `CONSTANTS` line, because `Enum.join/2` writes it
  as an empty string. The table caught it.

## Left over

- Neither importer reads `EXTENDS`.
- The importer skips `f[x] := v` in a hand-written algorithm without saying so.
- Reading a process back from TLA+.
