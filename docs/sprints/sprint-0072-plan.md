# Sprint 72 — Make the SANY Tests Able to Fail

**Target Version**: v0.5.5
**Phase**: Model Checking Correctness
**Status**: Complete, not yet released

## Context

SANY is TLA+'s parser and semantic checker. TLC runs it first, so a spec that
SANY rejects cannot be model-checked.

The integration tests run SANY on the TLA+ that TLX emits, but judged the
result by exit code. SANY exits 0 even when it reports semantic errors such as
unknown operators. Reading its output instead made 14 of 91 integration tests
fail on v0.5.4:

| Cause                                                       | Specs | Fault     |
| ----------------------------------------------------------- | ----- | --------- |
| Atoms the collector did not see, so never declared          | 5     | TLX       |
| `Spec` refers to `Init` or `Next`, which were not emitted   | 9     | TLX       |
| `variable :x, []` loses its default (`[]` reads as options) | 4     | Test spec |
| `Append` and `Len` used without `extends [:Sequences]`      | 1     | Test spec |
| `\U` and `\W` do not exist in TLA+                          | 1     | TLX       |

Some specs have more than one cause.

## Goal

A SANY test passes only if SANY accepted the module, and every spec in the
suite is accepted.

## Scope

1. **SANY helper**: require a zero exit code, no error markers, and evidence
   that the module was processed. Test the helper itself with one valid and two
   invalid modules.
2. **Atom collector**: cover guards, invariants, properties, initial
   constraints, `pick` sets, collection defaults and every expression
   construct. Skip names: bound variables, set names, variables and constants.
   ADR-0016 needs this too.
3. **`Init` and `Next`**: emit `Init == TRUE` and `Next == UNCHANGED vars` when
   a spec leaves them out. Emit no `Spec` for a spec without variables.
4. **Test specs**: use the block form for empty list defaults, and add the
   missing `extends`.
5. **`until` and `weak_until`**: raise an error naming the property when TLA+ is
   emitted, and stop documenting them as supported. TLA+ has no such operators.
   Removing them would give users a less helpful error. Supporting them needs an
   extra tracking variable in the emitted spec, which would be its own feature.

## Acceptance Criteria

- [x] The helper rejects a module with an unknown operator and one with a
      syntax error, and accepts a valid one
- [x] The collector tests fail before the change and pass after it
- [x] 13 of the 14 specs are accepted by SANY
- [x] `LivenessSpec` no longer uses `until`, and using it raises a clear error
- [x] The full suite passes, including `:integration`
- [ ] All pre-push gates and CI pass (pending the push)

## Follow-ups

- Sprint 73: the `atoms` declaration (ADR-0016). Sprint 74: the Credo plugin
  (ADR-0015).
- `variable :x, []` silently leaves the variable without an initial value.
- `pick :v, [1, 2]` emits `\E v \in [1, 2]`, which is not a TLA+ set.
- The PlusCal tests stop at `pcal.trans`. The translated module is never
  checked with SANY.
