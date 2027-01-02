# Sprint 79 — Atom Keys Mean the Same Everywhere

**Target Version**: v0.5.14
**Phase**: Model Checking Correctness
**Status**: Complete. Released in v0.5.14

## Goal

A map with atom keys, and a `record`, can be read, changed and compared in TLC, and
TLC gives the same answer as the simulator.

## What was measured

On v0.5.13, 2027-01-02. TLX writes `%{a: 0, b: 1}` and `record(a: 0, b: 1)` as the
TLA+ record `[a |-> 0, b |-> 1]`, whose keys are the strings `"a"` and `"b"`.
Everywhere else `:a` is a model value. C-syntax PlusCal gave the same results as TLA+
in every case. `m` is `%{a: 0, b: 1}`.

| Spec                                                | Simulator | TLC today    | With model value keys |
| --------------------------------------------------- | --------- | ------------ | --------------------- |
| `at(m, :a)`                                         | holds     | error        | holds                 |
| `forall(:k, set_of([:a, :b]), at(m, k) < 5)`        | holds     | error        | holds                 |
| `at(m, k)`, where the variable `k` is `:b`          | holds     | error        | holds                 |
| `at(at(m, :a), :b)` on `%{a: %{b: 2}}`              | holds     | error        | holds                 |
| `at(record(a: 3), :a)`                              | holds     | error        | holds                 |
| `at(msg, :type)` for records in a set               | holds     | error        | holds                 |
| `except(m, :a, 7)`                                  | violated  | error        | violated              |
| `except_many(m, [{:a, 7}, {:b, 8}])`                | violated  | error        | violated              |
| `in_set(:a, domain(m))`                             | holds     | **violated** | holds                 |
| `not in_set(:a, domain(m))`                         | violated  | **holds**    | violated              |
| `fn_of(:k, set_of([:a]), 0) == record(a: 0)`        | holds     | **violated** | holds                 |
| `m == record(a: 0, b: 1)`, `cardinality(domain(m))` | holds     | holds        | holds                 |

- **No atom key can be read or changed.** TLC stops with `Attempted to apply record to
  a non-string value`. A record can only be stored and compared.
- **`domain` gives wrong answers**, including a wrong OK.
- **Nothing tested this.** No row of `TLX.VerdictSpecs` and no example has a record.
  The round trip tests compare text, so they agree with it.

The last column comes from a prototype in a scratch copy, run through TLX and TLC.

## Two ways to write it

**Model values as keys** (proposed): `(a :> 0 @@ b :> 1)`, as v0.5.13 does for other
kinds of keys. It passed every case above. Written by hand in TLC, it also works with
function sets (`m \in [{a, b} -> 0..1]`), in sets of records with different fields,
and next to `nil`. The order of the pairs makes no difference.

**Strings in the lookup**: `m["a"]`. It works when the key is written out. It cannot
work when the key is a variable or a bound name, because that holds a model value:
`m[k]` still fails. TLX would also have to know that `m` is a map with atom keys.

Speed is close. A spec with 174,437 states, whose messages are records in a set, took
1.5 s with records and 1.7 s with model values, in one run each.

## What the change costs

- **A key shares one namespace with variables.** With a variable `count`, the
  prototype wrote `record(count: 7)` as `(count :> 7)`, which means the _value_ of
  `count`. TLC then reported a violation that is not there. This must be a compile error.
  Such a record works today if it is only stored and compared, so some specs will have
  to rename a field or a variable.
- **A spec with an `atoms` list has to list its keys.** The list already needs every key
  that is read with `at(m, :a)`.
- **`at(m, "a")` stops working in TLC.** It works there today, and raises in the simulator.
- The TLA+ text changes for every spec with such a map, and it extends `TLC`.

## Scope

1. Write maps with atom keys, and `record`, with `:>` and `@@`, in TLA+ and both PlusCal
   syntaxes. The Elixir and symbols outputs keep `record(a: 1)`.
2. Keys are atoms used as values: they are declared as constants, in the `.cfg` too,
   and count for the `atoms` list and for the Credo check `ExplicitAtoms`.
3. A compile error when a key is also the name of a variable, a constant, an action, an
   invariant or a property. It says which, and that one of the two has to be renamed.
4. Add `TLC` to `EXTENDS` when an expression needs it. Today only default values are
   looked at.
5. Brackets: `:>` and `@@` get a place in `kind/1` (ADR-0020), and the generated
   expressions include records.
6. The importers read `(a :> 1 @@ b :> 2)` in expressions. `ExprParser` does not read it
   today. They still read `[a |-> 1]`, from hand-written files and from TLX 0.5.13 and
   earlier.
7. ADR-0022, "Atom Keys Are Model Values".
8. Documents: `expressions.md` says that records have string keys, and a table row there
   is cut off at a `|`. Also `tlaplus-mapping.md` and `usage-rules.md`.

## How it will be checked

- Every row of the table joins `TLX.VerdictSpecs`, so the simulator, TLA+ and PlusCal
  must all give its answer. Each row with an error or a wrong answer must fail on v0.5.13.
- The same rows go through both importers and the Elixir output, as all rows do.
- TLC and the simulator evaluate generated expressions with records, and agree.

## Open questions

- **Error or automatic rename for a taken key?** Writing the key as `count_` would keep
  more specs compiling. But `at(m, :count)` already reads the variable `count` in the
  simulator, so such a field could never be read. Proposal: an error.
- **Should the importers turn `m["a"]` into `at(m, :a)`?** In a hand-written file it may
  be a real string key. Proposal: no, and say so in the reference.

## Out of scope

- Reading `m.a`, `[m EXCEPT !.a = 1]` and `[a : S]` from hand-written TLA+. The
  importers do not parse them today, and report them.
- Reading a process back from TLA+, `LET`, and refinements.
- Sprint 44, state and transition coverage.

## Acceptance Criteria

- [x] Every row of the table gives the simulator's answer in TLA+ and both PlusCal syntaxes
- [x] A key that is also another name is a compile error that says which
- [x] Records survive both importers and the Elixir output
- [x] Generated expressions include records, and TLC agrees with the simulator
- [x] The TLC answer of every example and every existing row is unchanged
- [x] ADR-0022 accepted
- [x] All pre-push gates and CI pass

## Risk

Medium. The change is small in the code, and the prototype broke 3 of 1099 unit tests,
all about which atoms are collected. The risk is for users: some specs stop compiling,
and the changelog has to open with that.
