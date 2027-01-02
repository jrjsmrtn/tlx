# 22. Atom Keys Are Model Values

Date: 2027-01-02

## Status

Accepted. Extends [ADR-0016](0016-explicit-atoms-closed-declaration.md) and [ADR-0017](0017-nil-is-a-model-value.md).

## Context

TLX wrote `%{a: 0}` and `record(a: 0)` as the TLA+ record `[a |-> 0]`. The keys of a TLA+ record are strings. Everywhere else in the output, `:a` is a model value.

So no atom key could be read or changed in TLC: `at(m, :a)` stopped with an error. `in_set(:a, domain(m))` was false, and its negation held, which is a wrong OK. The simulator gave the right answers.

## Decision

1. **A key is the same atom as any other.** Maps with atom keys, and `record`, are written as `(a :> 0 @@ b :> 1)`, with the operators of the standard `TLC` module. The module is extended when a spec needs it.
2. **Keys are declared like other atoms**: as constants, in the `.cfg`, and in the `atoms` list when a spec has one.
3. **A key that is also the name of something else is a compile error.** With a variable `count`, `(count :> 7)` has the _value_ of `count` as its key. TLX does not rename such a key, because `at(m, :count)` already reads the variable, so the field could never be read.
4. **A record cannot have a key twice.** Elixir would keep the last one, and `@@` keeps the first.
5. **The importers read both forms.** A constant that is used as a key becomes an atom, unless it is also used as a number or a set. `m["a"]` stays a string key.

## Alternatives

**Write the lookup as a string**, `m["a"]`. It cannot work when the key is in a variable or is a bound name, as in `forall(:k, set, at(m, k) > 0)`.

**Write every atom as a string.** TLC cannot compare a string with a number, so `nil` could not be a default for one (ADR-0017).

## Consequences

- The simulator and TLC agree on maps and records, in TLA+ and PlusCal.
- A spec with a record field named like one of its variables has to rename one of them.
- `at(m, "a")` worked in TLC for a map with atom keys, and no longer does. The simulator always refused it.
- The symbols output keeps `[a |-> 0]`, which is for people to read.
