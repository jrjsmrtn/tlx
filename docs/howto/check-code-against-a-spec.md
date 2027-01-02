# How to Check Running Code Against Its Spec

TLC checks that a spec is right. It says nothing about the code. `TLX.Conformance` watches
a running process in an ExUnit test, and the test fails when the process does something
that its spec forbids.

You need a spec that passes `mix tlx.check`, and a `GenServer` or a `gen_statem`.

## 1. Have the spec and the code

A locked door must be unlocked before it opens. The code has a bug.

```elixir
import TLX

defspec DoorSpec do
  variable :state, :closed

  action :open_door do
    guard e(state == :closed)
    next :state, :open
  end

  action :close_door do
    guard e(state == :open)
    next :state, :closed
  end

  action :lock_door do
    guard e(state == :closed)
    next :state, :locked
  end

  action :unlock_door do
    guard e(state == :locked)
    next :state, :closed
  end
end

defmodule Door do
  use GenServer

  def start_link(_), do: GenServer.start_link(__MODULE__, nil)
  def call(door, request), do: GenServer.call(door, request)

  def init(_), do: {:ok, %{status: :closed}}

  # The bug: nothing looks at the lock.
  def handle_call(:open, _from, s), do: {:reply, :ok, %{s | status: :open}}
  def handle_call(:lock, _from, s), do: {:reply, :ok, %{s | status: :locked}}
end
```

## 2. Watch the process in a test

```elixir
defmodule DoorTest do
  use ExUnit.Case

  test "a locked door stays locked" do
    door = start_supervised!(Door)
    watch = TLX.Conformance.watch(door, DoorSpec, fn s -> %{state: s.status} end)

    Door.call(door, :lock)
    Door.call(door, :open)

    TLX.Conformance.assert_allowed(watch)
  end
end
```

The function gives the values of spec variables for a state of the process. Here the names
differ: `status` in the code is `state` in the spec.

For a `gen_statem`, a function with two arguments gets the name of the state and the data:

```elixir
TLX.Conformance.watch(door, DoorSpec, fn name, data ->
  %{state: name, tries: data.wrong}
end)
```

It needs OTP 27, because TLX traces the callbacks to read the data. A function with one
argument gets the name only, and cannot find a fault in the data.

## 3. Read the failure

```text
DoorSpec does not allow step 2.

  before: state: :locked
  after:  state: :open

  The spec allows these changes there:
    unlock_door: state: :closed

  The spec needs two actions for it:
    unlock_door, then open_door
  Either the code skips a step, or the two should be one action in the spec.

  Steps so far:
    0. state: :closed
    1. state: :locked
```

Either the code is wrong, as here, or the spec is out of date. The check cannot know which.

Sometimes the spec has two actions for what the code does in one callback, such as `approve`
and then `activate`. The message then names both. If the callback is right, make them one
action in the spec.

## Show as much as you can

The check finds only what the function shows. Give it every spec variable that the code
has a value for.

It also compares states, and does not know which call caused a change. If a spec allows
`locked` to `unlocked` for a coin, a push that unlocks passes too. A variable that differs
between the two, such as the number of coins, makes the difference visible.

An action that changes no observed value can happen at any time. So leaving a variable out
never makes correct code fail.

## Spec with constants

Every constant needs a value. The check explores every state of the spec, so keep the
values small:

```elixir
TLX.Conformance.watch(pool, PoolSpec, &to_spec/1, constants: %{max: 3})
```

The code must then run with the same limits, such as a pool of 3.

## LiveView, Ash, and other code

Record the values by hand, once before the first action and once after each action:

```elixir
watch = TLX.Conformance.new(OrderSpec)
TLX.Conformance.observe(watch, %{state: order.state})

order = pay!(order)
TLX.Conformance.observe(watch, %{state: order.state})

TLX.Conformance.assert_allowed(watch)
```

## What it does not do

- It checks the runs that your tests make. It does not prove the code.
- It does not check the spec. Run `mix tlx.check` for that.
- It does not check `property`, because a test run ends.
- One callback has to be one action of the spec. If a callback does two at once, split the
  callback, or make the spec do both in one action.
- It does not see the state of a `GenServer` callback that returns `:stop` without a reply.
