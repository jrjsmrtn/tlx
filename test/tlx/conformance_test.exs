# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.ConformanceTest do
  use ExUnit.Case, async: true

  alias TLX.Conformance
  alias TLX.Conformance.ForbiddenError
  alias TLX.Door
  alias TLX.DoorSpec
  alias TLX.DoorStatem
  alias TLX.Simulator
  alias TLX.VerdictSpecs

  @normal [:open, :close, :lock, {:unlock, 1}, {:unlock, 42}]

  defp both(s), do: %{state: s.status, tries: s.wrong}
  defp state(s), do: %{state: s.status}

  defp run(bug, calls, function) do
    door = start_supervised!({Door, bug}, id: make_ref())
    watch = Conformance.watch(door, DoorSpec, function)
    Enum.each(calls, &GenServer.call(door, &1))
    watch
  end

  defp record(spec, observations, opts \\ []),
    do: Enum.reduce(observations, Conformance.new(spec, opts), &Conformance.observe(&2, &1))

  defp forbidden(watch),
    do: assert_raise(ForbiddenError, fn -> Conformance.assert_allowed(watch) end).message

  describe "a GenServer" do
    test "that follows its spec passes" do
      assert :ok = Conformance.assert_allowed(run(nil, @normal, &both/1))
      assert :ok = Conformance.assert_allowed(run(nil, @normal, &state/1))
    end

    test "that opens when locked fails, with the step and what is allowed" do
      message = forbidden(run(:opens_locked, @normal ++ [:lock, :open], &both/1))

      assert message == """
             TLX.DoorSpec does not allow step 7.

               before: state: :locked, tries: 0
               after:  state: :open, tries: 0

               The spec allows these changes there:
                 wrong_code: state: :locked, tries: 1
                 right_code: state: :closed, tries: 0

               The spec needs two actions for it:
                 right_code, then open_door
               Either the code skips a step, or the two should be one action in the spec.

               Steps so far:
                 0. state: :closed, tries: 0
                 1. state: :open, tries: 0
                 2. state: :closed, tries: 0
                 3. state: :locked, tries: 0
                 4. state: :locked, tries: 1
                 5. state: :closed, tries: 0
                 6. state: :locked, tries: 0
             """
    end

    test "fails only on what the function shows" do
      calls = [:lock | List.duplicate({:unlock, 1}, 4)]
      assert :ok = Conformance.assert_allowed(run(:counts_on, calls, &state/1))

      message = forbidden(run(:counts_on, calls, &both/1))
      assert message =~ "does not allow step 5"
      assert message =~ "The spec allows no change there."
      assert message =~ "In the spec, tries is never 4. Its values: 0, 1, 2, 3."
    end

    test "is followed through casts and handle_continue" do
      door = start_supervised!({Door, nil})
      watch = Conformance.watch(door, DoorSpec, &both/1)
      for call <- [:open, :close, :lock], do: GenServer.cast(door, call)
      assert :ok = Conformance.assert_allowed(watch)

      assert run(nil, [:lock_and_open], &state/1) |> forbidden() =~ "before: state: :locked"
    end

    test "can be checked again, and watched twice" do
      door = start_supervised!({Door, :opens_locked})
      first = Conformance.watch(door, DoorSpec, &both/1)
      GenServer.call(door, :lock)
      second = Conformance.watch(door, DoorSpec, &state/1)
      GenServer.call(door, {:unlock, 1})

      assert :ok = Conformance.assert_allowed(first)
      assert :ok = Conformance.assert_allowed(second)
      GenServer.call(door, :open)
      assert forbidden(first) =~ "step 3"
      assert forbidden(second) =~ "step 2"
    end

    test "can be watched from any reachable state" do
      door = start_supervised!({Door, nil})
      for call <- [:lock, {:unlock, 1}, {:unlock, 1}], do: GenServer.call(door, call)
      watch = Conformance.watch(door, DoorSpec, &both/1)
      for call <- [{:unlock, 1}, {:unlock, 42}], do: GenServer.call(door, call)
      assert :ok = Conformance.assert_allowed(watch)
    end

    test "that stopped is checked up to there" do
      assert :ok = Conformance.assert_allowed(run(nil, [:lock], &both/1))
      assert forbidden(run(nil, [:lock, :stop], &both/1)) =~ "step 2"

      # Without a reply, OTP does not show the state that it stopped with.
      watch = run(nil, [:lock], &both/1)
      monitor = Process.monitor(watch.pid)
      GenServer.cast(watch.pid, :stop)
      assert_receive {:DOWN, ^monitor, _, _, _}, 5_000
      assert :ok = Conformance.assert_allowed(watch)
    end

    test "goes on after the test that watched it is over" do
      door = start_supervised!({Door, nil})

      Task.await(
        Task.async(fn ->
          Conformance.watch(door, DoorSpec, &both/1)
          GenServer.call(door, :open)
        end)
      )

      assert :ok = GenServer.call(door, :close)
      assert :ok = GenServer.call(door, :lock)
      assert {:status, _, _, [_, _, _, [], _]} = :sys.get_status(door)
    end
  end

  for mode <- [:state_functions, :handle_event_function] do
    describe "a gen_statem with #{mode}" do
      test "is checked on the name of its state" do
        for {bug, last} <- [{nil, :ok}, {:opens_locked, :forbidden}] do
          {:ok, door} = DoorStatem.start_link(unquote(mode), bug)
          watch = Conformance.watch(door, DoorSpec, &%{state: &1})
          for call <- [:open, :close, :lock, :open], do: :gen_statem.call(door, call)

          if last == :ok,
            do: assert(:ok = Conformance.assert_allowed(watch)),
            else: assert(forbidden(watch) =~ "does not allow step 4")
        end
      end

      test "is followed through a postponed event" do
        {:ok, door} = DoorStatem.start_link(unquote(mode))
        watch = Conformance.watch(door, DoorSpec, &%{state: &1})
        :gen_statem.call(door, :open)
        waiting = Task.async(fn -> :gen_statem.call(door, :lock) end)
        :gen_statem.call(door, :close)
        assert :ok = Task.await(waiting)
        assert :ok = Conformance.assert_allowed(watch)
      end
    end
  end

  describe "observations by hand" do
    test "are checked in the same way" do
      assert :ok =
               Conformance.assert_allowed(record(DoorSpec, [%{state: :closed}, %{state: :open}]))

      assert forbidden(record(DoorSpec, [%{state: :open}, %{state: :locked}])) =~ "step 1"
    end

    test "fail at the start when no state of the spec fits" do
      message = forbidden(record(DoorSpec, [%{state: :opened}, %{state: :closed}]))
      assert message =~ "TLX.DoorSpec has no state with state: :opened."
      assert message =~ "state is never :opened. Its values: :closed, :locked, :open."

      # Each value is fine, the combination is not.
      assert forbidden(record(DoorSpec, [%{state: :open, tries: 2}, %{state: :closed, tries: 0}])) =~
               "has no state with state: :open, tries: 2."
    end

    test "an action that changes nothing observed can happen in between" do
      # Two wrong codes are not seen before the right one.
      watch = record(DoorSpec, [%{tries: 0}, %{tries: 1}, %{tries: 0}, %{tries: 1}])
      assert :ok = Conformance.assert_allowed(watch)
      assert forbidden(record(DoorSpec, [%{tries: 3}, %{tries: 0}])) =~ "step 1"
      assert forbidden(record(DoorSpec, [%{tries: 0}, %{tries: 2}])) =~ "step 1"
    end
  end

  test "several unseen actions in a row, and a change that another action explains" do
    [{spec, _}] =
      Code.compile_string("""
      defmodule #{inspect(__MODULE__)}.Unseen do
        use TLX.Spec
        variable :shown, 0
        variable :n, 0
        action :begin do
          guard e(shown == 0)
          next :shown, 1
        end
        action :tick do
          guard e(shown == 1 and n < 2)
          next :n, e(n + 1)
        end
        action :finish do
          guard e(n == 2)
          next :shown, 2
        end
      end
      """)

    assert :ok = Conformance.assert_allowed(record(spec, for(n <- 0..2, do: %{shown: n})))
    observed = for {shown, n} <- [{0, 0}, {1, 0}, {2, 0}], do: %{shown: shown, n: n}
    assert forbidden(record(spec, observed)) =~ "step 2"

    # A wrong code that unlocks: the state alone looks like the right code.
    assert :ok =
             Conformance.assert_allowed(record(DoorSpec, [%{state: :locked}, %{state: :closed}]))

    wrong = [%{state: :locked, tries: 1}, %{state: :closed, tries: 1}]
    assert forbidden(record(DoorSpec, wrong)) =~ "step 1"
  end

  describe "misuse" do
    test "is an ArgumentError that says what to do" do
      for {observations, message} <- [
            {[], "call `observe` before the first action"},
            {[%{state: :open}], "nothing to check against TLX.DoorSpec"},
            {[%{state: :open}, %{}], "expected a map of variables of TLX.DoorSpec"},
            {[:open, :closed], "got: :open"},
            {[%{status: :open}, %{status: :open}],
             "TLX.DoorSpec has no variable :status. It has :state, :tries."},
            {[%{state: :open}, %{tries: 0}], "needs the same variables. The first has :state"}
          ] do
        watch = record(DoorSpec, observations)
        error = assert_raise ArgumentError, fn -> Conformance.assert_allowed(watch) end
        assert error.message =~ message
      end
    end

    test "of watch" do
      for {call, message} <- [
            {fn -> Conformance.assert_allowed(run(nil, [], &both/1)) end, "no callback of #PID"},
            {fn -> Conformance.watch(:no_such_door, DoorSpec, &both/1) end, "no process for"},
            {fn -> Conformance.watch(event_manager(), DoorSpec, &both/1) end,
             "cannot watch a :gen_event"}
          ] do
        assert assert_raise(ArgumentError, call).message =~ message
      end
    end

    test "of a spec with a constant without a value, or with too many states" do
      spec = VerdictSpecs |> Module.concat(PickConstant)
      error = assert_raise ArgumentError, fn -> Conformance.new(spec) end
      assert error.message =~ "needs a value for :nodes. Give it with `constants: %{nodes: ...}`"
      assert %Conformance{} = Conformance.new(spec, constants: %{nodes: [1, 2]})

      error = assert_raise ArgumentError, fn -> Conformance.new(DoorSpec, max_states: 3) end
      assert error.message =~ "more states or steps than `max_states` allows"
    end
  end

  # The walk comes from `explore`, which an integration test compares with TLC.
  test "every spec allows its own steps, and no other" do
    :rand.seed(:exsss, {44, 44, 44})

    checked =
      for {spec, _verdict, constants} <- VerdictSpecs.all(),
          {:ok, steps} <- [
            Simulator.explore(spec, constants: constants, max_states: 2_000, max_steps: 20_000)
          ],
          reduce: 0 do
        checked ->
          walk = walk(steps, steps |> Map.keys() |> Enum.random(), 20)
          names = Conformance.new(spec, constants: constants).variables
          seen = Enum.map(walk, &Map.take(&1, names))
          if length(seen) > 1, do: assert(:ok = check(spec, seen, constants))

          for name <- names, length(seen) > 1 do
            assert :ok = check(spec, Enum.map(seen, &Map.take(&1, [name])), constants)
          end

          last = List.last(walk)
          next = for {_, state} <- steps[last], do: state
          wrong = Map.keys(steps) -- [last | next]

          for state <- Enum.take(wrong, 5) do
            assert_raise ForbiddenError, fn ->
              check(spec, seen ++ [Map.take(state, names)], constants)
            end
          end

          checked + length(Enum.take(wrong, 5))
      end

    assert checked > 50
  end

  defp check(spec, observations, constants),
    do: spec |> record(observations, constants: constants) |> Conformance.assert_allowed()

  defp walk(_steps, state, 0), do: [state]

  defp walk(steps, state, left) do
    case steps[state] do
      [] -> [state]
      next -> [state | walk(steps, next |> Enum.random() |> elem(1), left - 1)]
    end
  end

  defp event_manager do
    {:ok, pid} = :gen_event.start_link()
    pid
  end
end
