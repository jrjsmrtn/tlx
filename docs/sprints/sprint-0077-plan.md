# Sprint 77 — PlusCal Gives the Right Answer

**Target Version**: v0.5.10 for the importer fix, v0.5.11 for the rest
**Phase**: Model Checking Correctness
**Status**: Complete. Part 1 released in v0.5.10, part 2 in v0.5.11

## Goal

TLC gives the same answer for a spec whether it is written to TLA+ or to PlusCal,
or TLX raises an error. That includes specs with processes.

## What was measured

On v0.5.9, 2027-01-02. The 22 specs without processes in `TLX.VerdictSpecs`, and 5
written for this plan, were written to PlusCal, translated and checked with TLC.
C and P syntax gave the same results.

| Spec                                          | Expected | PlusCal      | Cause                         |
| --------------------------------------------- | -------- | ------------ | ----------------------------- |
| `BranchShared`, `PickShared`, `ConstantGiven` | violated | **no error** | A single action runs once     |
| `Once`: count to 5, invariant `x < 3`         | violated | **no error** | The same                      |
| `Swap`: `next :a, e(b)` and `next :b, e(a)`   | holds    | violated     | Assignments run in sequence   |
| `Toggle`: two actions that alternate          | holds    | deadlock     | Labels inside `either`        |
| `NilDefault`, `NilBad`                        | both     | TLC error    | Atoms are strings             |
| `Init`: an `initial` constraint               | violated | TLC error    | The constraint is not written |

The roadmap listed `Swap` and `Toggle`. The others are new:

- **A spec with one action gets no loop**, so the action happens once and the
  algorithm ends. This gives a false OK, and is the worst of these faults.
- **Atoms are strings in PlusCal and model values in the `.cfg`.** TLC cannot
  compare `"nil"` with a number. The generated `.cfg` also declares constants that
  the PlusCal module does not have.
- **Properties and fairness are left out** without a word. The `.cfg` still names
  the property, so TLC stops: `The property leaves specified in the configuration
  file is not defined in the specification`.

### A regression in v0.5.9

The PlusCal importer no longer reads a guard that compares a variable with an
atom. Writing `Examples.Mutex` to PlusCal and importing it back turns all 6 guards
and 2 invariants into comments.

The importer translates text with a few replacements, which miss `pc1 = "idle"`.
v0.5.8 wrote `e(pc1 = "idle")`, with Elixir's match operator. The simulator refused
that, but the TLA+ written from it was right. v0.5.9 accepts only known operators,
so it refuses the text. An action without its guard means something else.

## Scope

### Part 1: the importer, v0.5.10

1. The PlusCal importer uses `TLX.Importer.ExprParser`, as the TLA+ importer does.
   It already reads `x \in {1, 2}`, `\A i \in S : ...` and `f[x] = 1`, which PlusCal
   import does not.
2. `ExprParser` learns string literals. It stops at `s = "a"` today.
3. A string that is an atom in TLX output comes back as an atom.
4. The safety tests of Sprint 76 keep passing: no text becomes code.
5. Added while doing it: branches are imported. `ConnectionSpec` needs them.

### Part 2: the output, v0.5.11

1. **One step per action.** Each action becomes a macro. One label holds a loop
   that chooses between them:

   ```
   macro enter() {
       await state = idle;
       state := cs || inside := inside + 1;
   }
   ...
   process (worker \in procs)
   variables state = idle;
   {
       worker_loop:
       while (TRUE) {
           either { enter(); }
           or { leave(); }
       }
   }
   ```

   The translator copies macros in place, so there are no extra steps, and the
   action names stay in the text for the importer to read.
2. **Assignments of one action are simultaneous**, with `||`.
3. **A single action gets the loop too.**
4. **Processes**, as ADR-0018 defines them. A spec with top-level actions as well
   gets one more process for them.
5. **Atoms are model values**, declared as in TLA+.
6. **`initial`, properties and fairness**: written, or an error. See below.
7. **The importer reads the new form**, including the variables of a
   process and `with`. It loses both today.
8. **ADR-0019** records the new shape and supersedes ADR-0009.

## Evidence for the new shape

Written by hand, translated, and checked with deadlock checking on:

| Algorithm                                                      | Expected | TLC      |
| -------------------------------------------------------------- | -------- | -------- |
| C: two workers, process variable, swap in a second process     | violated | violated |
| C: the same, with an invariant that is true                    | holds    | no error |
| P: two workers, with `either` and `with` inside a macro        | violated | violated |
| C: `Once`                                                      | violated | violated |
| C: `Toggle`                                                    | holds    | no error |
| `NilBad` from TLX, with `nil` changed by hand to a model value | violated | violated |

These used strings for the atoms of a process. The combination of macros, processes
and model values in one file has not been tried.

## Open questions, for ADR-0019

All four are decided there. Fairness is left out, with a comment.

- **Fairness.** PlusCal can make a process or algorithm fair as a whole. TLX makes
  each action fair, which is stronger, and the two agree only when there is one
  action. Safety does not depend on fairness, so the proposal is to keep writing
  the algorithm without it, say so in a comment in the file, and leave out the
  properties that need it. The alternative is an error, but it would refuse
  examples such as `Mutex` that are useful for safety alone.
- **The `.cfg` for PlusCal.** It must not name a property that the module leaves
  out. This needs an option on `TLX.Emitter.Config.emit/2`.
- **`initial` constraints.** `x \in S` can be written as a PlusCal declaration. A
  general predicate cannot. Proposal: an error.
- **Name clashes.** A macro, a process, its label and the variables share names with
  the spec. `worker_loop` and `pc` need a check.

## Order

Part 1 first, released alone, because v0.5.9 made it worse. In Part 2, the output
and the importer change together, because the round-trip tests join them.

## Out of scope

- Reading a process back from TLA+.
- A map default with integer keys.
- PlusCal procedures, `goto`, and hand-written algorithms with several labels.

## Acceptance Criteria

Part 1:

- [x] `Examples.Mutex` written to PlusCal, C and P, comes back with every guard and
      invariant, and the TLA+ of both specs gives the same TLC answer
- [x] The same round trip is tested for every example spec without `with`

Part 2:

- [x] Every row of `TLX.VerdictSpecs`, processes included, gives the same answer
      through PlusCal C, PlusCal P and TLA+, or raises a documented error
- [x] `Once`, `Swap`, `Toggle` and `Init` join the table
- [x] TLC runs on PlusCal output with deadlock checking on for specs that never stop
- [x] The `.cfg` that TLX writes works with its PlusCal output unedited
- [x] TLA+ output is unchanged
- [ ] All pre-push gates and CI pass

## Risk

- All PlusCal output changes. Files generated before must be generated again.
- Files written by earlier versions have labels instead of macros. The importer
  should keep reading them, which means supporting both forms.
- Running TLC on two more outputs for each row adds time to the integration tests.
  The measurement above, 54 files with two TLC runs each, finished in under two
  minutes with five at a time.
