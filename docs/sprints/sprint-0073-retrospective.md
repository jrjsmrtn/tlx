# Sprint 73 Retrospective — The `atoms` Declaration

**Completed**: 2027-01-02
**Phase**: Model Checking Correctness
**Released in**: not yet released

## What landed

`atoms [:idle, :active]`, a closed list checked at compile time, and correct
declarations when refining a spec that uses `constant` for its model values.

## What went well

The ADR's rules translated directly into tests. Sprint 72 had made the
collector complete, so the closed check only had to compare two lists.

## What didn't

**CI failed on the Sprint 72 collector.** Dialyzer on OTP 28 rejects an empty
`MapSet` literal that it accepts on the newer local version. The local run was
clean, so only CI could show it. The fix is the first commit under this sprint.

**The Elixir output had been invalid for most specs.** Compiling it in a test
showed the generated `type_ok` invariant written as `state  {:closed, :open}`.
The existing tests only matched strings.

## Key insight

The same lesson as Sprint 72, for another emitter: compile or parse the output
with the tool that will read it. Matching strings only repeats what was written.

## Next candidate

Sprint 74, the Credo plugin.
