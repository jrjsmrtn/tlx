# 19. PlusCal Output: One Macro per Action, in One Loop

Date: 2027-01-02

## Status

Accepted. Supersedes [ADR-0009](0009-pluscal-multi-action-wrapping.md).

## Context

ADR-0009 gave each action a label, inside a loop when there were several. Checked with TLC on v0.5.9, that did not always mean the same as the TLA+ output:

- A spec with one action had no loop. The action ran once, and TLC reported no error for specs that break their invariant.
- A label inside `either` is a step of its own. The choice was made before the guard was tested, which gave false deadlocks.
- Assignments ran in sequence, so `next :a, e(b)` and `next :b, e(a)` did not swap.
- Atoms were strings, and the `.cfg` declared them as model values. TLC cannot compare the string `"nil"` with a number.
- `initial`, properties and fairness were left out without a word, and the `.cfg` still named the properties.
- Processes were refused (ADR-0018).

## Decision

1. **Each action is a macro, and one labelled loop chooses between them**, even when there is only one action. The translator copies macros in place, so an action is one step.
2. **The assignments of an action are simultaneous**, joined with `||`.
3. **A process has its own variables and its own loop.** In a spec that also has top-level actions, one more process, `main`, runs those.
4. **Atoms are model values**, declared in `CONSTANTS` as in TLA+.
5. **Fairness is left out**, with the properties that say something must happen (`eventually`, `leads_to`). A comment in the file names them. PlusCal can make a whole process fair, but not one action.
6. **A property is kept when no action is fair**, or when it does not say that something must happen.
7. **Refinements are left out**, with a comment.
8. **An `initial` constraint becomes a declaration**, `x = 1` or `x \in S`, for a variable without a default. One that repeats the default is accepted. Any other constraint is an error.
9. **A name that is a PlusCal keyword is an error.**
10. **`TLX.Emitter.Config.emit(spec, format: :pluscal)`** writes the `.cfg` that goes with this output.

Both syntaxes come from one module, `TLX.Emitter.PlusCal`.

```
macro enter() {
    await state = idle;
    state := cs || inside := inside + 1;
}

process (worker \in procs)
variables
    state = idle;
{
    worker_loop:
    while (TRUE) {
        either {
            enter();
        } or {
            leave();
        }
    }
}
```

## Alternatives considered

- **Raise an error for a spec with fairness.** It would refuse specs such as `Examples.Mutex`, whose invariants do not depend on fairness.
- **Make the whole process fair.** That is weaker than making each action fair, so a property could fail in PlusCal and hold in TLA+.
- **Write the actions inside the loop, without macros.** The names of the actions would be lost, for the reader and for the importer.

## Consequences

- TLC gives the same answer through TLA+, PlusCal C and PlusCal P for every spec in `TLX.VerdictSpecs`, and for the examples, whose invariants are compared.
- All PlusCal output changes. Files written by earlier versions should be written again. The importer still reads them.
- Liveness has to be checked through the TLA+ output, which is what `mix tlx.check` uses.
- A TLC trace from PlusCal does not name the action, because macros leave no trace in the translation.

## References

- [ADR-0017](0017-nil-is-a-model-value.md) — point 2 no longer applies: `nil` is a model value in PlusCal too
- [ADR-0018](0018-what-a-process-means.md) — point 9 no longer applies: PlusCal output supports processes
- Sprint 77 plan, `docs/sprints/sprint-0077-plan.md` — the measurements
