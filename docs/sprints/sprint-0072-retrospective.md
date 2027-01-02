# Sprint 72 Retrospective — Make the SANY Tests Able to Fail

**Completed**: 2027-01-02
**Phase**: Model Checking Correctness
**Released in**: not yet released (target v0.5.5)

## What landed

The SANY tests read SANY's output instead of its exit code. That exposed 14
specs whose TLA+ was invalid, and all 14 are resolved: atoms are collected from
every expression, `Init` and `Next` always exist when `Spec` needs them, and
`until` raises a clear error because TLA+ has no such operator.

## What went well

The problem surfaced while drafting ADR-0016, when two probe specs gave exit
code 0 next to the text "Errors: 2". Running a module known to be wrong settled
it in one command.

The helper now has control tests. They paid off at once: the first version of
the new check matched SANY's `******` banner and rejected every module, and the
"accepts a valid module" test showed the fault was in the check.

## What didn't

**The tests could not fail for semantic errors.** They were added in Sprint 22
to check TLX's output against the real tools, but the suite had no test showing
that a bad module is rejected.

**Tests and docs had settled on the wrong behaviour.** One unit test required
that a spec without actions has no `Next`. Two asserted the text `\U` and
`\W`. The reference docs listed both operators as supported. Each described what
TLX emitted, not what TLA+ accepts.

## Key insight

A test of generated code should ask the tool that consumes it, and should be
shown rejecting a bad input before its passes count.

## Next candidate

Sprint 73, the `atoms` declaration. The collector it relies on is now complete.
