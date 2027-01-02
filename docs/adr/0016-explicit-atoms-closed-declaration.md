# 16. Explicit Atoms: a Closed Declaration for Model Values

Date: 2027-01-02

## Status

Accepted

## Context

ADR-0014 allows implicit and explicit forms side by side, with the emitter checking that they agree. ADR-0015 plans a Credo check, `ExplicitConstants`, that recommends the explicit form. Neither says what that form is for atoms, which ADR-0007 declares automatically.

### What TLX does today

Measured on v0.5.4 with small specs, TLA+'s parser (SANY) and TLC:

| Spec                                                                    | Result                                                                          |
| ----------------------------------------------------------------------- | ------------------------------------------------------------------------------- |
| `constant :idle` for an atom used as a value                            | Works: declared once, not derived again                                         |
| `:idle` and `:active` declared, then `next :state, :actve`              | The typo becomes a third constant. `type_ok` includes it and TLC finds no error |
| `:broken` used only in an invariant                                     | Never declared. SANY reports `broken` as an unknown operator                    |
| `refines` a spec that uses `constant :idle`, and never mentions `:idle` | Never declared. SANY reports `idle` as an unknown operator                      |

So `constant` already works as an explicit form, but it cannot catch a mistake. TLX cannot tell a spec that declares only its parameters (`constant :max, 3`) from one that declares every atom and then misspells one. Both look like "some constants declared, some derived".

The typo is the strongest reason to want an explicit form. It yields a different state machine that checks cleanly.

## Decision

Add a top-level `atoms` declaration that lists a spec's model values. When present, it is **closed**: using an atom it does not list is a compile error.

```elixir
defmodule Door do
  use TLX.Spec

  atoms [:open, :closed]          # state symbols: closed list
  constant :max_cycles, 3         # parameters: unchanged

  variable :state, :closed

  action :open do
    guard(e(state == :closed))
    next :state, :opne            # compile error: did you mean :open?
  end
end
```

`constant` is for parameters that a model run may bind to different values. `atoms` is for symbols that only ever equal themselves.

### Rules

1. **No `atoms`**: atoms are derived as today. Existing specs are unaffected.
2. **`atoms` present**: every atom the spec uses as a value must be listed there or declared with `constant`. Otherwise compilation fails, naming the atom and the closest match.
3. **Listed but unused** is allowed. This closes the gap ADR-0007 recorded: no way to declare a model value that is not used as a literal.
4. **The same name in `atoms` and `constant`** is a compile error.
5. **Refinement**: atoms and constants of the abstract spec are declared automatically in the concrete spec and need not be listed in it. They belong to the other module.

### Enforcement

The check runs in a Spark transformer, not a verifier. An error from a transformer stops compilation, which was confirmed with a minimal extension. Errors from a verifier are only printed as warnings, and ADR-0014 requires a compile-time error here.

### Derivation must cover every expression

A closed list is only as good as the collector behind it. `TLX.Emitter.Atoms` reads defaults, transitions and refinement mappings. It must also read guards, invariants, properties and initial constraints.

The collector must skip atoms that are names rather than values, such as the `:x` bound by `forall(:x, :nodes, ...)` and the `:nodes` it ranges over. Each construct needs its own rule, with a test.

### Emitters

- **TLA+ and `.cfg`**: declared atoms are emitted as derived ones are now.
- **PlusCal**: no change. It writes atoms as strings (`"idle"`), so they need no declaration.
- **Elixir and symbols**: must write `atoms` back, or a round trip loses it. The Elixir emitter already drops constant values (`constant :max, 3` comes back as `constant :max`), to be fixed at the same time.

### Credo check

`ExplicitConstants` (renamed `ExplicitAtoms` in Sprint 74) becomes simple: report a spec that uses atom values and has no `atoms` declaration. Correctness is the compiler's job; the check only recommends opting in.

## Alternatives considered

- **Keep `constant` as the only explicit form.** No new syntax, but it cannot catch the typo, as shown above.
- **Treat the list as closed once any atom is declared with `constant`.** Breaks specs that mix declared parameters with derived atoms, and adding one constant would change how the others behave.
- **A `strict true` option.** Works, but it puts parameters and state symbols in one list and does not say which is which.
- **Infer the allowed atoms from a variable's type**, such as `variable :state, in: [:open, :closed]`. More precise, because it catches a valid atom assigned to the wrong variable. It is a larger change that overlaps with the generated `TypeOK`, and could be added later without conflict.
- **Name it `model_values`.** The exact TLA+ term, but `mix tlx.check --model-values` already means something else: binding a constant to a set.

## Consequences

**Positive**:

- Misspelled atoms fail at compile time in specs that opt in.
- A reader sees a spec's state symbols at the top, as in hand-written TLA+.
- Better derivation also fixes specs that do not opt in.

**Negative**:

- Two declarations to explain, and a list to keep up to date in specs that use it.
- Every new expression construct needs a collector rule. ADR-0007 already noted this cost, and it grows here: a missed atom now also means a missed error.
- Derivation will declare atoms that it used to miss, so the emitted `CONSTANTS` line changes for some specs.

## Not covered

- **Set names.** `set :nodes` and `pick :v, :nodes` refer to a parameter that TLX does not declare or check. They need `constant :nodes`. A similar check would help, as separate work.
- **Right atom, wrong variable.** See the typed-variable alternative.

## References

- [ADR-0007](0007-auto-declare-atom-model-values.md) — automatic declaration, which stays the default
- [ADR-0014](0014-layered-strictness-permissive-dsl-validating-emitter-prescriptive-linter.md) — the layers this design fills in
- [ADR-0015](0015-credo-plugin-opt-in-linter-for-tla-formality.md) — the check that will recommend `atoms`
