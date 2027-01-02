# Sprint 71 Retrospective — Verify Transition Targets in Processes

**Completed**: 2027-01-02
**Phase**: Model Checking Correctness
**Released in**: not yet released (target v0.5.4)

## What landed

`TLX.Verifiers.TransitionTargets` now checks process actions instead of
crashing on them, and checks transitions inside `pick`. Valid process specs
compile without the `Exception while verifying` warning.

## What went well

Reproducing the warning before planning the Credo `NestingDepth` check changed
the sprint. Four small specs showed that the trigger was a process, not depth,
and calling the verifier directly gave the real stack trace. The check would
have flagged valid specs to work around a bug in TLX.

The tests were written first: 6 of 10 failed before the fix, all for the two
known gaps.

## What didn't

**The wrong explanation lasted from Sprint 3.** It was recorded there as a
Spark limitation, repeated in Sprint 27 and `CLAUDE.md`, and then used as the
basis for a decision in ADR-0015. Each copy made it look better established.

**The verifier had no tests of its own.** Only `EmptyAction` did. The warning
appeared in the output of a passing suite, so nothing failed.

## Key insight

A stack trace names where an exception was raised last, not where it started.
Spark rescues verifier exceptions and raises them again, so a bug in a TLX
verifier looks like a bug in Spark. To debug one, call
`Verifier.verify(Spec.spark_dsl_config())` directly.

## Next candidate

Sprint 72, the Credo plugin. Its only remaining check, `ExplicitConstants`,
needs a decision on the DSL surface for explicit declarations first.
