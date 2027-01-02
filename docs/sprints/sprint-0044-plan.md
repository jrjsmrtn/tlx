# Sprint 44 — Check Running Code Against Its Spec

**Target Version**: v0.5.16 (part 1), not set (part 2, after Sprint 80)
**Phase**: Tooling
**Status**: In progress. Part 1 released in v0.5.16, part 2 is not started

## Goal

A test can watch a running process and fail when it does something its spec forbids.
The same record says which actions of the spec the tests never reached.

The roadmap planned the second half only: "do my tests exercise all the states and
transitions my spec defines?" This plan replaces it. The reasons are below.

## What was measured

On v0.5.15, OTP 29, 2027-01-02, with prototypes in a scratch copy.

**Coverage alone hides the bug that matters.** The test subject was a `GenServer` door
with a planted bug, a locked door that opens, and a spec that forbids it.

| Approach                                 | Result on the run with the bug                 |
| ---------------------------------------- | ---------------------------------------------- |
| The roadmap's report                     | States 3/3, transitions 4/4. Nothing is wrong. |
| Follow the run through the spec's states | Step 7 is forbidden: `locked` to `open`        |

The correct door passed the second check, and all five actions counted as reached.

**What the test observes decides what it can find.** The spec allows three wrong codes,
and the code counted a fourth. With `state` and `tries` observed, step 5 is forbidden.
With `state` alone, the run passes.

**`TLX.Emitter.Graph` cannot be the reference.** It reads guards as text and follows one
variable. Of the nine example specs, one has no such variable, and in four it does not
know where some edges start (`:_any`). It was made for diagrams.

**Exploring every state is possible in Elixir.** A breadth-first search that reuses the
simulator's guards and transitions found the same number of distinct states as TLC in
76 of 77 specs: the nine examples and 68 rows of `TLX.VerdictSpecs`. The largest has
231 states, so this says nothing about speed on large specs. The other, `PickExpr`, has
no end, because the comparison left the invariants out. It ran for 60 s without reaching
a limit of 20,000 states. So a limit on states is not enough: steps need one too.

**What OTP shows**, through `:sys.install/2`:

| Process                                   | After each callback                      |
| ----------------------------------------- | ---------------------------------------- |
| `GenServer`, also after `handle_continue` | The whole new state                      |
| `gen_statem`, both callback modes         | The old and new state name, not the data |

The roadmap listed `state_functions` mode as a problem. It is not one:
`:sys.get_state/1` returns `{state, data}` in both modes.

**The last event can come late.** `GenServer` replies to the caller before it reports the
new state. In one run, 3 of 3000 reports had not arrived when the call returned. In
another, 0 of 20,000. Ending the check with `:sys.get_state/1` closes the gap by design:
the process answers it after its earlier reports, and Erlang keeps the order of messages
between two processes. The runs do not prove this, because the second had no late event
to prevent.

## Design

```elixir
test "a locked door stays locked" do
  door = start_supervised!(Door)
  watch = TLX.Conformance.watch(door, DoorSpec, fn s -> %{state: s.status, tries: s.wrong} end)

  Door.lock(door)
  Door.open(door)

  TLX.Conformance.assert_allowed(watch)
end
```

The function turns the state of the process into values of spec variables. It may leave
variables out. The check keeps every spec state that fits what was seen so far:

- It starts from every reachable state that fits the first observation, because a test
  can start watching late.
- One callback is one action of the spec, or no action if nothing observed changed.
- An action that changes nothing observed may happen at any time.
- When no spec state fits, the test fails. The message gives the step, the values before
  and after, and the actions that the spec allows there.

An action counts as reached when it explains an observed change. If two actions explain
the same change, both count, and the report says so.

## Scope

**Part 1: the check**

1. Explore all states of a spec, sharing the simulator's code, with limits on states and
   on steps. Reaching a limit is an error, never a pass.
2. `watch/3` and `assert_allowed/1` for `GenServer` and `gen_statem`.
3. `observe/2`, to record a state by hand. It serves LiveView assigns and Ash records,
   so neither needs code of its own in TLX.
4. A clear error when the function returns a variable that the spec does not have, when a
   constant has no value, or when the first observation fits no state.
5. ADR-0023, "Running Code Is Checked Against the States of the Spec".
6. A how-to guide, and the `formal-spec` and `spec-drift` skills point to it.

**Part 2: the report**

7. Add up the actions reached by all tests of a spec, and print those never reached when
   the suite ends. A spec action that is not reachable at all is listed apart.

## Left out

- `mix tlx.coverage`. It would have to guess which process belongs to which spec, from
  `# Source:` comments. A test already knows.
- Automatic tracking with `use TLX.Coverage`. The function from process state to spec
  variables has to be written by hand, so there is little to automate.
- Percentages. 75% of actions does not say which one is missing. The names do.
- Liveness properties. A test run is finite, so it cannot show that something never
  happens later.
- Specs of several processes that run together. One watch follows one process.

## Limits to document

- It checks the runs that the tests make. It does not prove the code.
- A callback that does two spec actions at once is reported as forbidden.
- The check is as sharp as the function: what it leaves out cannot fail.
- `gen_statem` data is not checked. Only the state name is.
- It compares states, and does not know which call caused a change. Found while writing the
  guide: a push that unlocks a turnstile passes, because a coin may do the same.

## How it will be checked

- The number of states equals TLC's, for the examples and for each finite row of
  `TLX.VerdictSpecs`. This stays as an integration test.
- Every step of a random walk of the simulator is allowed by its own spec. The same walk
  with one value changed to a state the spec cannot reach there is refused.
- The door, right and wrong, in `GenServer` and `gen_statem`, in both callback modes.
- Each rule of the design has a test that fails when the rule is removed.
- A spec without an end stops at the limit, with an error, in less than 5 seconds.
