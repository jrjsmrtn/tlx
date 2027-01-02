# Sprint 76 — Processes, and Code from Imported Files

**Target Version**: v0.5.9
**Phase**: Model Checking Correctness
**Status**: Complete

## Goal

A spec with processes gets the right answer from TLC and from the simulator, or
an error. Importing a file cannot put runnable code in the generated spec.

## What was reproduced

Measured on v0.5.8, 2027-01-02.

### Processes

Two workers, each with its own `state`, enter and leave a critical section with
no lock. Both can be inside at once, so `inside <= 1` must be violated.

| Output     | Result                                                                              |
| ---------- | ----------------------------------------------------------------------------------- |
| TLA+       | **TLC reports no error**                                                            |
| PlusCal, C | **TLC reports no error**                                                            |
| PlusCal, P | Does not translate: there is a `begin` before the processes. TLC then cannot run it |

The causes:

- The TLA+ has one `enter` and one `leave`, and never mentions `procs`. It
  describes a single worker, whatever the set.
- `state` belongs to the process, but is emitted as one variable that all workers
  share, in TLA+ and in PlusCal.
- In PlusCal each worker runs its actions once, in the order written, and stops.
  Elsewhere in TLX an action can happen whenever its guard holds.

Also:

- A spec with both top-level actions and a process loses the process in PlusCal.
  TLC reports no error on a spec whose process breaks the invariant.
- `set [:p1, :p2]` and `set range(1, 2)` crash the Elixir and symbols emitters.

### The importer

v0.5.8 stopped initial values from becoming code. Other text still can. This
invariant in a `.tla` file:

```
inv == x) ; System.halt(1) ; (x
```

is imported as the following, which runs when the spec is compiled:

```elixir
invariant(:inv, e(x))
System.halt(1)
x
```

When an expression does not parse, `TLX.Importer.Codegen` copies its text. This
happens for guards, `next`, invariants and properties. Text that stays inside
`e(...)` is quoted and does not run, but it is not valid TLX either.

## Scope

1. **Importer.** An expression that does not parse becomes a comment holding the
   escaped text, as initial values do. Names are checked before they are written.
   The TLA+ and PlusCal importers get the same tests.
2. **ADR-0018: what a process means.** See the proposal below.
3. **TLA+ emitter.** Emit processes as decided.
4. **Simulator.** Run processes, instead of refusing them.
5. **PlusCal.** Raise an error for a spec with processes, until Sprint 77. An
   error is better than a false OK.
6. **Elixir and symbols emitters.** Write any process set.
7. **Name clashes.** An action, invariant or property with the name of an atom is
   a compile error. Today only SANY reports it.

## Proposal for ADR-0018

- A variable declared in a process belongs to each member of its set. It becomes
  a function: `state = [self \in procs |-> idle]`.
- Inside the process, `state` means the member's own value, `state[self]`.
- An action takes the member as a parameter: `enter(self) == ...`, and `Next` has
  `\E self \in procs : enter(self) \/ leave(self)`.
- Fairness is per member: `\A self \in procs : WF_vars(enter(self))`.
- Outside the process, an invariant reads the value with `at(state, p)`.

TLC finds the violation in the example above when the TLA+ is written by hand in
this form.

## Order

The importer first: it is small, and it is the security fix. Then the ADR, the
TLA+ emitter and the simulator together, then the rest.

## Open questions, for the ADR

- **How an action names its own member.** `self` is the TLA+ and PlusCal word. In
  a guard such as `e(turn == self)` it would be a new reserved name.
- **Invariants that use a process variable directly**, such as
  `e(state == :idle)`. They would compare a function with an atom. A compile error
  that suggests `forall(:p, :procs, at(state, :p) == ...)` looks right. The
  generated `type_ok` needs the same change.
- **Two processes with a variable or action of the same name.** An error is the
  simplest answer.

## Out of scope: Sprint 77, PlusCal

Three faults share one cause, the shape of the emitted algorithm, so they belong
together:

- **False deadlocks.** With two or more actions, each branch of `either` starts
  with a label. Choosing a branch is then a step of its own, taken before the
  guard is checked. TLC reports a deadlock on a two-action toggle that never stops
  in TLA+. The existing PlusCal tests turn deadlock checking off.
- **Assignments run in sequence.** `next :a, e(b)` with `next :b, e(a)` swaps the
  values in TLA+ and not in PlusCal, where TLC reports a violation.
- **Processes**, as above.

By hand, branches without labels and `a := b || b := a` gave the right answer for
all three. The labels carry the action names, which the importer reads back, so
Sprint 77 must find them another place.

## Acceptance Criteria

- [x] Each fault above has a test, written before the fix
- [x] Crafted text in any part of an imported file never leaves a comment, a
      string or `e(...)`, for TLA+ and PlusCal
- [x] `TLX.VerdictSpecs` has process specs: a shared variable, a variable of the
      process, two processes, and a process beside top-level actions. The
      simulator and TLC agree on all of them
- [x] A process spec is checked with a set of one, two and three members
- [x] PlusCal raises an error for every spec with processes
- [x] Specs without processes emit the same output as before
- [ ] All pre-push gates and CI pass

## Risk

- Specs with processes change meaning. Some that TLC accepted will now fail, which
  is the purpose. The changelog must say so at the top.
- PlusCal output for processes goes away for one release. The output it replaces
  is wrong or does not translate.
