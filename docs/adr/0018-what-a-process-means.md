# 18. What a Process Means

Date: 2027-01-02

## Status

Accepted. [ADR-0019](0019-pluscal-macros-in-one-loop.md) replaces point 9.

## Context

`process :worker do set :procs; ... end` declares one actor for each member of a set. Until v0.5.8, the output did not say so:

- The TLA+ never mentioned the set. It described a single worker, whose variables were ordinary variables of the spec.
- PlusCal shared the variables of a process between all workers, and each worker ran its actions once, in the order written, then stopped.
- The simulator refused processes.

Two workers that enter a critical section without a lock break `inside <= 1`. TLC reported no error, from the TLA+ and from the PlusCal.

## Decision

1. **Members act independently.** At each step, any member of the set can take any action of the process whose guard holds. `Next` has `\E self \in procs : enter(self) \/ leave(self)`.
2. **A variable of a process belongs to each member.** It is a function in TLA+: `state = [self \in procs |-> idle]`.
3. **Inside the process, a variable means the member's own value.** `state` is `state[self]`, and `next :state, :cs` is `state' = [state EXCEPT ![self] = cs]`.
4. **`self` is the member that acts.** In a spec with processes it cannot name a variable, a constant, an atom, or a name bound in a process action.
5. **Outside the process, `at(state, p)` reads one member.** Using `state` alone in an invariant, property or other action is a compile error, because it would compare a function with a value.
6. **Fairness is per member**: `\A self \in procs : WF_vars(enter(self))`. One worker that makes progress does not excuse another that never does.
7. **Names are unique across the spec.** Two processes cannot declare the same variable or action, because TLA+ has one namespace.
8. **The generated `type_ok` covers every member.**
9. **PlusCal raises an error** for a spec with processes, until it can express this meaning.

The TLA+ emitter and the simulator both use `TLX.Processes.expand/1`, so they cannot disagree about the rewriting.

Point 7 applies to atoms in every spec: an action, invariant or property with the name of an atom is now a compile error. Only SANY reported it before.

## Alternatives considered

- **Require `at(state, self)` inside the process.** Explicit, but it repeats `self` in every line.
- **Let an invariant use `state` to mean "for every member".** It reads well for `state != :broken`, but not when two members are compared with each other. An explicit `forall` has one meaning.
- **Prefix names with the process name** to allow duplicates. The names in a TLC trace would no longer be those in the spec.
- **Keep the PlusCal output** and document its limits. A false OK is worse than an error.

## Consequences

**Positive**: TLC and the simulator check what the spec says. `TLX.VerdictSpecs` has 15 process specs on which both must give the known answer.

**Negative**:

- Specs with processes change meaning. Some that TLC accepted will fail, and an invariant that uses a process variable directly no longer compiles.
- No PlusCal output for processes until Sprint 77.
- The importer does not read a process back from TLA+, which is an exception to ADR-0013. It lists the definitions it left out in comments.

## References

- [ADR-0009](0009-pluscal-multi-action-wrapping.md) — how PlusCal output wraps several actions
- [ADR-0013](0013-importer-scope-lossless-for-tlx-output.md) — importer scope
- [ADR-0017](0017-nil-is-a-model-value.md) — `nil` is a model value
