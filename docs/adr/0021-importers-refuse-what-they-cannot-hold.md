# 21. Importers Refuse What They Cannot Hold

Date: 2027-01-02

## Status

Accepted. Extends [ADR-0013](0013-importer-scope-lossless-for-tlx-output.md).

## Context

ADR-0013 promises that TLA+ written by TLX comes back the same. It did not. Two branches of an action came back as two values for one variable. The guard of a branch, a `pick`, an `initial` constraint and the fairness of an action were lost, with no comment in the source. The tests compared lists of names and single expressions, not whole specs.

The PlusCal importer had the same habit with hand-written files. From `if (c) { x := 1 } else { x := 2 }` it took both assignments and left out the condition.

An action without one of its conditions is a different action. A checker then gives an answer about something the author did not write.

## Decision

1. **An action is imported whole or not at all.** When any part of it cannot be held by a TLX action, the whole text becomes a comment. This covers two values for one variable, a PlusCal assignment that reads what an earlier one has set, `if`, loops, `goto`, `call`, and anything before or after an `either` or a `with`.
2. **Statements with no effect on the variables are reported, and the action is kept.** These are `print` and `assert`.
3. **Everything else that is not read is reported**, each with what it is: the order of labels, a part of `Next`, fairness that is not about one action, a definition.
4. **TLA+ lists are read by column.** In TLA+ the indentation of `/\` and `\/` carries the meaning.
5. **Whole specs are compared.** Every row of `TLX.VerdictSpecs`, and every example, is written, imported and written again, and the two texts must be the same.

Processes are still not read from TLA+ (ADR-0018), and refinements are reported.

## Consequences

- Some files that gave an action before now give a comment. Those actions were wrong.
- A single expression that cannot be parsed is still a comment in place of the expression, as before.
- PlusCal from v0.5.10 and earlier wrote atoms as strings, and it has no macros. Strings are read as atoms only in files without macros.
