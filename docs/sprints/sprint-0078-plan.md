# Sprint 78 — Brackets, and Nothing Lost in Silence

**Target Version**: v0.5.12 for part 1, v0.5.13 for part 2
**Phase**: Model Checking Correctness
**Status**: Complete. Part 1 released in v0.5.12, part 2 in v0.5.13

## Goal

The TLA+ that TLX writes means what the spec says, whatever the nesting. The
importers say so when they leave something out.

## What was measured

On v0.5.11, 2027-01-02.

### TLX drops brackets

The formatter writes an operator between its two operands and adds brackets only
around `and`, `or`, `implies`, `equiv` and the set operators. This spec is wrong,
and TLC reports no error:

```elixir
action :add do
  guard e(qty < 3)
  next :qty, e(qty + 1)
  next :total, e((qty + 1) * 10)
end

invariant :safe, e(total < 30)
```

`total` is written as `qty + 1 * 10`, so it never reaches 30. The simulator finds
the violation.

31 invariants, each true or false in the only state of a spec, were checked with
the simulator and with TLC. 15 agree. The other 16:

| TLC answer          | Count | Example                              | Written as                      |
| ------------------- | ----- | ------------------------------------ | ------------------------------- |
| **No error, wrong** | 1     | `(if c, do: true, else: true) and d` | `IF c THEN TRUE ELSE TRUE /\ d` |
| False violation     | 6     | `(n + 2) * 3 == 9`                   | `n + 2 * 3 = 9`                 |
|                     |       | `10 - (n - 1) == 10`                 | `10 - n - 1 = 10`               |
|                     |       | `implies(forall(:p, s, p > 1), q)`   | `\A p \in s : p > 1 => q`       |
| Error               | 9     | `(if c, do: 1, else: 2) == 1`        | `IF c THEN 1 ELSE 2 = 1`        |
|                     |       | `(n > 0) == true`                    | `n > 0 = TRUE`                  |
|                     |       | `choose(:p, s, p > 0) == 1`          | `CHOOSE p \in s : p > 0 = 1`    |

Whether the answer is a wrong OK or a false violation depends on the values, not on
the operator. `-(a + b)`, `**`, `rem`, `case_of` and `exists` are affected too. So is
`div(n + 3, 2)`, which gave the right answer only because of the value of `n`.

The fault is in `TLX.Emitter.Format`, which every text output uses:

- **TLA+ and PlusCal**, so `mix tlx.check` can be wrong.
- **Elixir**, where `(a or b) and c` also becomes `a or b and c`. `div(a, b)` is
  written as `a div b`, and `if` as `IF ... THEN`, neither of which is Elixir.
- **Symbols**, for reading only.

It is at least as old as the shared formatter of 2026-03-30, so it is in every
version on Hex since then. The simulator is right about these. Part 1 found that it
was wrong about rounding and empty ranges: see the
[retrospective](sprint-0078-retrospective.md).
`ExprParser` keeps the brackets it reads, in the three expressions tried.

### TLC failures in the first state are called `unknown`

TLC has a separate message for an invariant that is false in the initial state:
`Invariant safe is violated by the initial state`. TLX does not read it, and
returns `:unknown` instead of `{:invariant, :safe}`. The measurement above had to
read the text of TLC for this reason.

### The importers leave things out in silence

| Input                                     | Imported as                      | Reported |
| ----------------------------------------- | -------------------------------- | -------- |
| `EXTENDS Sequences`, both importers       | No `extends`, so SANY rejects it | no       |
| PlusCal `f[x] := 1`                       | Nothing                          | no       |
| PlusCal `r.a := 1`                        | `next :a, 1`, another variable   | no       |
| PlusCal `if (c) { x := 1 } else { ... }`  | `next :x, 1` and `next :x, 2`    | no       |
| PlusCal `x := 1; x := x + 1`              | Two values for `x`               | no       |
| PlusCal `assert`, `print`, `goto`, `call` | Nothing                          | no       |

TLX writes none of these statements itself. They come from hand-written files.

### Errors that only SANY reports

- **Map defaults with keys that are not atoms.** `%{1 => 0}` is written as
  `[1 |-> 0]`, which does not parse. `%{"k" => 0}` and mixed keys fail too. Atom
  keys and the empty map work.
- **A bound name that is already taken.** `forall(:n, ...)` with a variable `:n` is
  rejected by SANY. The same goes for `exists`, `let_in`, `filter`, `fn_of`,
  `set_map` and `pick`, for a constant or an action of that name, and for two
  nested binders with one name.

## Scope

### Part 1: brackets and the first state, v0.5.12

1. **Brackets around an operand that needs them.** An operand that is itself an
   operator expression gets brackets, unless the two operators cannot be confused:
   arithmetic inside a comparison, and comparisons inside `and`, `or` and `not`.
   `IF`, `CASE`, `LET`, `CHOOSE`, `\A` and `\E` get brackets whenever they are an
   operand. This adds some that are not needed. It does not rely on the precedence
   table of TLA+, which allows ranges and has conflicts.
2. **The Elixir output is Elixir**: `div(a, b)`, `rem(a, b)`, `if` and brackets.
3. **Both directions of text**: `format_ast`, for quoted code, and `format_expr`, for
   the direct forms such as `ite/3`.
4. **An invariant that is false in the first state** is `{:invariant, name}`.

### Part 2: importers and early errors, v0.5.13

5. Both importers read `EXTENDS`, except for the modules that TLX always adds.
6. The PlusCal importer reports each statement it does not read, and imports
   `f[x] := v` as `next :f, except(f, x, v)`. For `if`, two assignments to one
   variable, `goto` and `call`, it reports the whole action instead of importing
   part of it.
7. A map default with other keys is written with `:>` and `@@`, from the `TLC`
   module, or as a function. To decide after trying both with TLC.
8. A bound name that is already taken is a compile error that names both.
9. `mix tlx.emit --format pluscal-c --output spec.tla` also writes `spec.cfg`, or a
   new option does. To decide: see below.

10. The Elixir and symbols outputs write `pick`, `initial` and `refines`, which they
    leave out without saying so. Found during part 1: an action with a `pick` loses
    its assignments in the Elixir output.
11. The TLA+ importer reads or reports what it lost in silence. Found when part 2
    started: it lost branches, `pick`, `initial` and fairness from TLA+ that TLX wrote.

## How it will be checked

- **Generated expressions.** A test builds random expressions, formats them, reads
  them back with `ExprParser` and compares the two. It covers TLA+. The Elixir
  output is read back with `Code.string_to_quoted/1`.
- **TLC as the judge.** The same expressions, a few hundred in one module, are
  evaluated by TLC and by the simulator, and the values are compared. Reading back
  alone would miss a fault that the writer and the reader share.
- The 31 expressions above, and the `total` spec, join the tests. Each must fail on
  v0.5.11 where this plan says it differs.

## Open questions

- **Should part 2 wait?** Part 1 can make a wrong OK right. Part 2 cannot, so it
  should not delay part 1.
- **Who writes the `.cfg`?** Writing a second file that was not asked for could
  overwrite one. Proposal: a new option, `--cfg spec.cfg`.
- **Does the bound name check break specs?** It refuses only what SANY refuses. A spec
  used with the simulator alone would stop compiling, as happened with atom names in
  v0.5.9.

## Out of scope

- Reading a process back from TLA+.
- PlusCal procedures, `goto` and algorithms with several labels, beyond reporting them.
- Sprint 44, state and transition coverage.

## Acceptance Criteria

Part 1:

- [x] The `total` spec is violated in TLC
- [x] The simulator and TLC agree on all 31 expressions, and on the generated ones
- [x] Generated expressions come back from TLA+ and from Elixir output unchanged
- [x] An invariant that is false in the first state is reported by name
- [x] The TLC answer of every example and of every row of `TLX.VerdictSpecs` is unchanged

Part 2:

- [x] A spec that uses sequences survives both importers, and SANY accepts it
- [x] Every statement in the table above is imported or reported
- [x] `%{1 => 0}` works in TLC
- [x] The Elixir output of every spec in the tests gives the same TLA+ when compiled
- [x] Each binder gives a compile error for a name that is taken

Both:

- [x] All pre-push gates and CI pass

## Risk

- **Results change.** Specs that passed may fail, and the reverse. This is the point,
  and the changelog has to say it first.
- The text of most expressions with nested operators changes, so generated files will
  show differences.
- Extra brackets make the output a little harder to read.
