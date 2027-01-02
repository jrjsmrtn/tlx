# 23. Running Code Is Checked Against the States of the Spec

Date: 2027-01-02

## Status

Accepted

## Context

TLC shows that a spec is right, and refinement compares two specs. Nothing compared a spec with the code it describes. The roadmap proposed a coverage report: which states and transitions of the spec do the tests visit?

A prototype showed that such a report hides the most important fault. A door that opens while it is locked visited all 3 states and all 4 transitions of its spec.

The reference for that report would have been `TLX.Emitter.Graph`. It reads guards as text and follows one variable, and it does not know where some edges start.

## Decision

1. **A test follows the code through the states of the spec**, and fails at the first change that the spec does not allow. Coverage is a by-product: an action is reached when it explains a change.

2. **The states come from `TLX.Simulator.explore/2`**, which uses the guards and transitions of the simulator. It has limits on states and on steps, and reaching one is an error, never a pass.

3. **The test gives a function from the state of the process to values of spec variables.** It can leave variables out. The check keeps every state of the spec that still fits, and an action that changes no observed value can happen at any time. So leaving a variable out never makes correct code fail. It only hides faults.

4. **One callback is one action of the spec, or none.**

5. **The record is written in the watched process**, with `:sys.install/2`, to a table of the test. Messages to the test would mix with its own. The function of the test runs in the test, so an error in it does not reach the process.

6. **A constant without a value is an error here.** The simulator lets it stand for itself, and then `n < max` is always true.

## Consequences

**Positive**: a test fails when the code leaves the spec. LiveView and Ash need no code of their own, because a test can record values by hand.

**Negative**: every state of the spec has to fit in memory, so constants need small values. The check compares states and does not know which call caused a change. A wrong call that makes an allowed change passes. `:sys.install/2` does not show the data of a `gen_statem`, only the name of its state (see the amendment).

**Neutral**: `explore/2` does not check invariants or properties. This does not change ADR-0004: TLC remains the model checker.

## Amendment, 2027-01-02: the data of a `gen_statem`

On a real application, a `gen_statem` passed this check although its code and its spec differed. It kept an approval after a rollback, in its data.

1. **A function with two arguments gets the name and the data.** TLX then traces the callbacks with `:trace`, and works out each new state from what a callback returned. This needs OTP 27. A function with one argument works as before, without a trace.

2. **A process of its own receives the trace**, so the mailbox of the test stays clean. Both end with the test.

3. **One callback stays one action.** With the data visible, a callback that approves and activates at once is refused when the spec has two actions for it. An option to allow two would also allow a callback that skips a step. Instead, the message names both actions, and the author decides which side is wrong.
