# Sprint 80 — Retrospective

**Delivered**: v0.5.17
**Phase**: Tooling

## What was delivered

`TLX.Conformance.watch/4` checks the data of a `gen_statem`, and the message names the two
actions when a callback does two at once. All seven points of the scope are done.

## What went well

- **The sprint came from use.** v0.5.16 was tried on three processes of a real application
  on the day of its release. It passed a process whose code and spec differ.
- **The prototype changed the design before any code.** It showed that a correct run would be
  refused, which the message now explains.
- On the same application, the fault is now found. With the two actions joined in the spec,
  a correct update passes. The VM coordinator passes 1000 sequences of events with its data.

## What did not go well

- **A test failed on three of eight seeds, and it was right.** When a process went on after
  the test, the collector wrote to a table that was gone and crashed with an error in the
  log. It passed on the first run. Only the repeats with other seeds found it.

## Not checked

- The error on OTP 26. No OTP 26 is installed here, and CI runs OTP 28.

## Next

Part 2 of Sprint 44, the actions that no test reached, is still open. The trial did not show
a need for it.
