# 20. Brackets Do Not Rely on Precedence

Date: 2027-01-02

## Status

Accepted. Extends [ADR-0006](0006-shared-format-module-with-symbol-tables.md).

## Context

The shared formatter wrote `a op b` with brackets around only some operators. `(qty + 1) * 10` became `qty + 1 * 10`, and TLC reported no error for a spec that breaks its invariant. Of 31 nested expressions, 16 gave a different answer in TLC and in the simulator.

There are two ways to know which brackets are needed:

- **A precedence table.** It gives the fewest brackets. But TLA+ gives each operator a range, and two operators whose ranges overlap are an error: `a = b \in S` does not parse. `IF`, `CASE`, `LET`, `CHOOSE`, `\A` and `\E` have no precedence and reach as far to the right as they can. PlusCal and the readable output would use the same table.
- **Brackets by default**, left out for a short list of pairs that cannot be confused.

## Decision

1. **An operand that is an operator expression gets brackets by default.** None are written for:
   - arithmetic in a comparison, in a range, or in `and`, `or`, `=>` and `<=>`
   - a comparison in `and`, `or`, `=>` and `<=>`
   - a range, `DOMAIN`, `SUBSET` or `UNION` in a comparison
   - a chain of one operator, for `+` and `*`, such as `a + b + c`
2. **`IF`, `CASE`, `LET`, `CHOOSE`, `\A` and `\E` get brackets whenever they are an operand.**
3. **The value in `x' = value` counts as an operand of a comparison** when it is a comparison itself: `x' = (a = b)`.
4. **Elixir prints Elixir.** Quoted code in the Elixir output goes through `Code.quoted_to_algebra/1` and not through a symbol table.
5. **TLC is the judge.** The tests evaluate generated expressions with TLC and with the simulator, and compare the values.

## Consequences

- A forgotten case gives a bracket too many, not a wrong answer.
- Some output is a little harder to read: `a + (b * c)`.
- Generated files change wherever operators are nested.
- A new operator needs an entry in `kind/1` of `TLX.Emitter.Format` if it is written between or before its operands without brackets of its own, and a case in `TLX.GeneratedExpressions`.
