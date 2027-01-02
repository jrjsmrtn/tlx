# Sprint 71 — Verify Transition Targets in Processes

**Target Version**: v0.5.4
**Phase**: Model Checking Correctness
**Status**: Complete, not yet released

## Context

This sprint was going to start the Credo plugin from ADR-0015, beginning with
`NestingDepth`. That check was meant to flag DSL nesting of three levels or
more, blamed for this warning:

```
warning: Exception while verifying `MySpec:`
** (FunctionClauseError) no function clause matching in Enumerable.List.reduce/3
```

Reproducing the warning on 2027-01-02, with Spark 2.7.12, showed that the
explanation is wrong:

| Spec shape                         | Warning |
| ---------------------------------- | ------- |
| `action > next`                    | no      |
| `action > branch > next`           | no      |
| `process > action > next`          | yes     |
| `process > action > branch > next` | yes     |
| `process` with no actions          | yes     |

The trigger is the presence of a process, not depth. The cause is in TLX:
`TLX.Verifiers.TransitionTargets.verify/1` iterates over processes with
`Enum.reduce_while/3`, but its callback returns the bare result of
`check_actions/4` instead of `{:cont, _}` or `{:halt, _}`. Spark rescues the
exception and re-raises it from its own code, so the trace points at Spark.

The warning was treated as harmless, but it hides a real gap: **in a spec with
a process, a process action that assigns an undeclared variable gets the crash
warning instead of the "references undeclared variable" message.**

A second gap in the same verifier: transitions inside `pick` are never checked.
`pick :v, [1, 2] do next :typo, e(v) end` passes without any message.

## Goal

Report every undeclared transition target, wherever it is written, and stop
warning on valid process specs.

## Scope

### 1. Process iteration

Return `{:cont, :ok}` or `{:halt, error}` from the `reduce_while` callback.
Tried in a scratch copy: all 700 tests passed, the crash warnings disappeared,
and the undeclared variable was reported properly.

### 2. Transitions inside `pick`

Include `with_choices` when collecting an action's transitions.

### 3. Correct the record

- `CLAUDE.md`: remove the note blaming Spark for the warning.
- ADR-0015: withdraw `NestingDepth` from the initial check set and say why.
  The rest of the decision (bundled, opt-in, standard categories) stands.

The Sprint 3 and Sprint 27 retrospectives repeat the wrong explanation. They
are historical records and stay as they are.

### Out of scope

- The Credo plugin, which moves to Sprint 72.
- Making undeclared targets a compile error. Spark reports verifier errors as
  warnings, and this sprint keeps that behaviour.

## Deliverables

| # | Deliverable                           | Files                                            |
| - | ------------------------------------- | ------------------------------------------------ |
| 1 | Verifier tests, written first         | `test/tlx/verifiers/transition_targets_test.exs` |
| 2 | Process iteration fix                 | `lib/tlx/verifiers/transition_targets.ex`        |
| 3 | `pick` transitions checked            | `lib/tlx/verifiers/transition_targets.ex`        |
| 4 | Corrected project notes and ADR       | `CLAUDE.md`, `docs/adr/0015-*.md`                |
| 5 | Changelog entry, sprint retrospective | `CHANGELOG.md`, `docs/sprints/`                  |

## Acceptance Criteria

- [x] The new tests fail before the fix and pass after it
- [x] An undeclared target is reported in a process action, in a second process
      after a valid one, and inside `branch` and `pick`
- [x] Process-local variables are accepted as targets in their own process only
- [x] The full suite, including `:integration`, passes with no
      `Exception while verifying` in its output
- [ ] All pre-push gates and CI pass (pending the push)

## Risks

- Existing specs may show new messages, because process and `pick` targets were
  not checked before. The process fix surfaced none in this repository's suite.
  Neither did the `pick` change.

## Follow-ups

- **Sprint 72, Credo plugin.** With `NestingDepth` withdrawn, `ExplicitConstants`
  is the only check left in ADR-0015, and it needs the DSL surface for explicit
  declarations first. Decide that surface before building the plugin.
