# Sprint 79 Retrospective — Atom Keys Mean the Same Everywhere

**Completed**: 2027-01-02
**Phase**: Model Checking Correctness
**Released in**: not released

## What landed

- Maps with atom keys, and `record`, work in TLC as they do in the simulator
  (ADR-0022). 14 of the 16 new rows of `TLX.VerdictSpecs` fail on v0.5.13. The other
  two only store and compare records, which already worked.
- A key that is also another name, or that is there twice, is a compile error.
- Only specs with maps or records have a different output from v0.5.13.

## What the generated expressions found

Records and negated set members joined the generator. It then found faults that are
older than this sprint:

- `in_set(not x, s)` lost its brackets and gave a wrong answer in TLC.
- `(not x) == y` was captured with a block that no output could write.
- `{x \in s, y}` is a set filter in TLA+, not a set with two members.

Eight more seeds, 1600 expressions, then agreed with TLC.

## What went wrong

- **The importer made the same mistake as the output.** It read `~x \in s` as
  `(~x) \in s`, so the round trip test passed on wrong text. Only TLC showed it. The
  negated cases now have tests against fixed text.
- Two measurements for the plan ran at the same time in one folder and overwrote each
  other. They disagreed with the plan, and were run again before it was used.

## Decisions

- A taken key is an error, and is not renamed.
- An imported constant that is used as a key becomes an atom. It stays a constant when
  it is also used as a number or a set, and the compiler then reports the clash.

## Left over

- `m.a`, `[m EXCEPT !.a = 1]` and `[a : S]` in hand-written files are reported, not read.
- Maps with keys that are not atoms can only be default values. `record` cannot hold them.
