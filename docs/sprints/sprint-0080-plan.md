# Sprint 80 — Check the Data of a `gen_statem`

**Target Version**: v0.5.17
**Phase**: Tooling
**Status**: Complete. Released in v0.5.17

## Goal

`TLX.Conformance` checks the data of a `gen_statem` against its spec, and not only the
name of its state.

This comes before part 2 of Sprint 44, the list of actions that no test reached.

## Why now

On 2027-01-02, v0.5.16 was tried on three processes of a real application that already
had specs.

| Process                               | Result                                          |
| ------------------------------------- | ----------------------------------------------- |
| A mode switch, `GenServer`            | Follows its spec. Two planted bugs, both found. |
| A VM coordinator, `gen_statem`        | Follows its spec. Two planted bugs, one found.  |
| A firmware orchestrator, `gen_statem` | Passes, but the code and the spec differ.       |

The orchestrator keeps an approval after a rollback, and its spec clears it. So a second
attempt needs no new approval. The planted bug that was missed was of the same kind: both
are in the data, which v0.5.16 does not see.

## What was measured

With a prototype, on OTP 29.

**Tracing shows the data.** `:sys.install/2` reports only state names. A trace session
(`:trace`, OTP 27) on the callbacks gives the state and data before each one, and what it
returns. Together they give the state after it.

- It gave the right states for `next_state`, `keep_state`, `keep_state_and_data`, a thrown
  result, a postponed event, an internal event, `state_enter` calls, `stop_and_reply`, and
  a callback that calls another callback. In 3000 runs, the last state was the one that
  `:sys.get_state/1` gives.
- Two sessions on one process both got all 20,000 events, and the default trace session
  was not touched.
- A call took 2.7 µs with two sessions and 0.6 µs without, in one run.
- The `gen_state_machine` package (3.0.0) starts `:gen_statem` with the user's own module.
  So the same callbacks can be traced.

**It finds the fault.** With the approval visible, the step from `rolling_back` to `idle`
is forbidden, because the approval is still there. With only the approval visible, and not
the state, the same run is allowed.

**It also refuses a correct run.** In the code, one call approves and activates. The spec
has `approve` and then `activate_after_approval`. With only the state name visible, the
first one was an action that nobody sees. With the data visible, the callback does two
actions at once. All six runs of the VM coordinator were allowed with its data.

## Design

The number of arguments of the function says what it gets:

```elixir
# The name of the state, as today
TLX.Conformance.watch(pid, FirmwareSpec, fn name -> %{state: name} end)

# The name and the data
TLX.Conformance.watch(pid, FirmwareSpec, fn name, data ->
  %{state: name, approved: data.approval_token != nil}
end)
```

Tests written for v0.5.16 do not change, and nothing is traced for them.

**One callback stays one action of the spec** (ADR-0023). An option to allow two would also
allow two that are a bug. When a change is forbidden but two actions in a row would explain
it, the message says so and names them. Then the reader can join the two actions in the
spec, or split the callback.

## Scope

1. `watch/4` takes a function with two arguments for a `gen_statem`. For a `GenServer` it is
   an error that says to use one argument.
2. A process of its own collects the trace, so that the mailbox of the test stays clean. It
   ends with the test, and the trace session with it.
3. Only the outermost call of a callback counts. A callback is a function with the name of
   the current state and three arguments, or `handle_event/4`. The mode is not asked from
   the module, because a module may compute it in its own process.
4. Before checking: wait until the process answers, then `:trace.delivered/2`.
5. On OTP 26, a clear error for the function with two arguments. The rest keeps working.
6. The hint about two actions in a row, for every kind of process.
7. The guide, the module documentation and the two skills. ADR-0023 gets an amendment: how
   the data is read, and why the rule of one action stays.

## Left out

- Data by default. It would break tests written for v0.5.16, and need OTP 27 for everyone.
- Tracing a `GenServer`. `:sys.install/2` already shows its whole state, except for one that
  stops without a reply.
- `change_callback_module` and `push_callback_module`. A watch raises an error when it sees
  one, so that it does not pass by mistake.

## How it will be checked

- Each return value that OTP documents for a state callback, in both callback modes, gives
  the same last state as `:sys.get_state/1`. An unknown one raises an error.
- The door of Sprint 44 gets a `gen_statem` that counts wrong codes in its data. Each bug is
  found with two arguments. The bug in the data passes with one.
- The approval case, as a small spec and process: the fault is found, and the correct run
  gives the hint with the names of both actions.
- No message reaches the mailbox of the test. After the test ends, the process is no longer
  traced and goes on.
- Each rule of the design has a test that fails when the rule is removed.
- The two processes of the application are checked again with their data, before release.
