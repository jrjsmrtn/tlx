# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.ConformanceStatemTest do
  use ExUnit.Case, async: true

  alias TLX.Conformance
  alias TLX.Conformance.ForbiddenError
  alias TLX.Conformance.StatemTrace

  # An event is a function from the data to the result of the callback.
  defmodule Steps do
    @behaviour :gen_statem
    def start(mode), do: :gen_statem.start(__MODULE__, mode, [])

    @impl true
    def callback_mode, do: [Process.get(:mode, :handle_event_function), :state_enter]

    @impl true
    def init(mode) do
      Process.put(:mode, mode)
      {:ok, :a, 0}
    end

    @impl true
    def handle_event(:enter, _old, :c, data), do: {:keep_state, data + 100}
    def handle_event(:enter, _old, _name, _data), do: :keep_state_and_data
    def handle_event({:call, from}, run, _name, data), do: run.(data, {:reply, from, :ok})
    def handle_event(_type, run, _name, data), do: run.(data, [])

    def a(type, event, data), do: handle_event(type, event, :a, data)
    def b(type, event, data), do: a(type, event, data)
    def c(type, event, data), do: handle_event(type, event, :c, data)

    @impl true
    def terminate(_reason, _name, _data), do: :ok
  end

  defmodule Firmware do
    @moduledoc "Keeps its approval after a rollback, when it is started with `:keeps`."
    @behaviour :gen_statem
    def start_link(bug), do: :gen_statem.start_link(__MODULE__, bug, [])

    @impl true
    def callback_mode, do: :state_functions

    @impl true
    def init(bug), do: {:ok, :staged, %{bug: bug, token: nil}}

    def staged({:call, from}, {:approve, token}, data),
      do: {:next_state, :active, %{data | token: token}, {:reply, from, :ok}}

    def staged({:call, from}, :approve_only, data),
      do: {:keep_state, %{data | token: "token"}, {:reply, from, :ok}}

    def staged({:call, from}, :activate, %{token: token} = data) when token != nil,
      do: {:next_state, :active, data, {:reply, from, :ok}}

    def active({:call, from}, :rollback, data) do
      token = if data.bug == :keeps, do: data.token
      {:next_state, :staged, %{data | token: token}, {:reply, from, :ok}}
    end
  end

  [{firmware_spec, _}] =
    Code.compile_string("""
    defmodule #{inspect(__MODULE__)}.FirmwareSpec do
      use TLX.Spec
      variable :state, :staged
      variable :approved, false
      action :approve do
        guard e(state == :staged and not approved)
        next :approved, true
      end
      action :activate do
        guard e(state == :staged and approved)
        next :state, :active
      end
      action :roll_back do
        guard e(state == :active)
        next :state, :staged
        next :approved, false
      end
    end
    """)

  @firmware_spec firmware_spec

  defp traced(pid) do
    table = :ets.new(:traced, [:ordered_set, :public])
    record = &:ets.insert(table, {:erlang.unique_integer([:monotonic]), &1})
    {StatemTrace.start(pid, record), table}
  end

  defp states({trace, table}) do
    StatemTrace.sync(trace)
    entries = for {_, entry} <- :ets.tab2list(table), do: entry
    for {:statem, name, data} <- StatemTrace.states(entries), do: {name, data}
  end

  defp watch(pid, function), do: Conformance.watch(pid, @firmware_spec, function)
  defp both(name, data), do: %{state: name, approved: data.token != nil}

  defp forbidden(watch),
    do: assert_raise(ForbiddenError, fn -> Conformance.assert_allowed(watch) end).message

  for mode <- [:state_functions, :handle_event_function] do
    describe "with #{mode}" do
      @describetag mode: mode

      test "each result of a callback gives the state that the process has", %{mode: mode} do
        results = [
          {&{:next_state, :b, &1 + 1, &2}, {:b, 1}},
          {&{:keep_state, &1 + 1, &2}, {:a, 1}},
          {&{:repeat_state, &1 + 1, &2}, {:a, 1}},
          {fn _, reply -> {:keep_state_and_data, reply} end, {:a, 0}},
          {fn _, reply -> {:repeat_state_and_data, reply} end, {:a, 0}},
          {&throw({:keep_state, &1 + 1, &2}), {:a, 1}},
          # The callback for entering `c` adds 100.
          {&{:next_state, :c, &1 + 1, &2}, {:c, 101}}
        ]

        for {run, expected} <- results do
          {:ok, pid} = Steps.start(mode)
          traced = traced(pid)
          :gen_statem.call(pid, run)
          assert List.last(states(traced)) == expected
          assert :sys.get_state(pid) == expected
        end
      end

      test "the results without actions", %{mode: mode} do
        results = [
          {fn data, _ -> {:next_state, :b, data + 1} end, {:b, 1}},
          {fn data, _ -> {:keep_state, data + 1} end, {:a, 1}},
          {fn data, _ -> {:repeat_state, data + 1} end, {:a, 1}},
          {fn _, _ -> :keep_state_and_data end, {:a, 0}},
          {fn _, _ -> :repeat_state_and_data end, {:a, 0}}
        ]

        for {run, expected} <- results do
          {:ok, pid} = Steps.start(mode)
          traced = traced(pid)
          :gen_statem.cast(pid, run)
          assert :sys.get_state(pid) == expected
          assert List.last(states(traced)) == expected
        end
      end

      test "the state that it stops with is seen", %{mode: mode} do
        results = [
          {&{:stop_and_reply, :normal, &2, &1 + 1}, {:a, 1}},
          {fn _, reply -> {:stop_and_reply, :normal, reply} end, {:a, 0}},
          {fn data, _ -> {:stop, :normal, data + 1} end, {:a, 1}},
          {fn _, _ -> {:stop, :normal} end, {:a, 0}},
          {fn _, _ -> :stop end, {:a, 0}}
        ]

        for {run, expected} <- results do
          {:ok, pid} = Steps.start(mode)
          monitor = Process.monitor(pid)
          traced = traced(pid)
          :gen_statem.cast(pid, run)
          assert_receive {:DOWN, ^monitor, _, _, _}, 5_000
          assert [{:a, 0}, ^expected] = states(traced)
        end
      end

      @tag :capture_log
      test "a crash and a wrong result", %{mode: mode} do
        for {run, check} <- [
              {fn _, _ -> raise "crash" end, &assert(states(&1) == [{:a, 0}])},
              {fn _, _ -> :nonsense end,
               fn traced ->
                 assert_raise ArgumentError, ~r/not a result .* :nonsense/, fn ->
                   states(traced)
                 end
               end}
            ] do
          {:ok, pid} = Steps.start(mode)
          monitor = Process.monitor(pid)
          traced = traced(pid)
          :gen_statem.cast(pid, run)
          assert_receive {:DOWN, ^monitor, _, _, _}, 5_000
          check.(traced)
        end
      end

      test "every callback is seen once, in order", %{mode: mode} do
        {:ok, pid} = Steps.start(mode)
        traced = traced(pid)
        internal = {:next_event, :internal, fn data, _ -> {:keep_state, data + 10} end}
        :gen_statem.call(pid, &{:next_state, :b, &1 + 1, [&2, internal]})
        :gen_statem.call(pid, &{:next_state, :a, &1 + 1, &2})

        # Entering a state is a callback too.
        assert states(traced) == [{:a, 0}, {:b, 1}, {:b, 1}, {:b, 11}, {:a, 12}, {:a, 12}]
      end

      test "a postponed event, and a change from outside", %{mode: mode} do
        {:ok, pid} = Steps.start(mode)
        traced = traced(pid)
        test = self()

        :gen_statem.cast(pid, fn
          0, _ -> {:keep_state_and_data, :postpone}
          data, _ -> send(test, :again) && {:keep_state, data + 1}
        end)

        :gen_statem.cast(pid, &{:next_state, :b, &1 + 10, &2})
        assert_receive :again, 5_000
        :sys.replace_state(pid, fn {_, data} -> {:c, data + 50} end)
        :gen_statem.cast(pid, &{:keep_state, &1 + 1, &2})

        assert Enum.dedup(states(traced)) == [a: 0, b: 10, b: 11, c: 61, c: 62]
      end

      test "a change of the callback module is an error", %{mode: mode} do
        for action <- [{:change_callback_module, Steps}, {:push_callback_module, Steps}] do
          {:ok, pid} = Steps.start(mode)
          traced = traced(pid)
          :gen_statem.call(pid, &{:keep_state, &1, [&2, action]})

          assert_raise ArgumentError, ~r/changes its callback module/, fn -> states(traced) end
        end
      end
    end
  end

  test "a fault in the data is found with two arguments, and not with one" do
    for {bug, function, found?} <- [
          {:keeps, &both/2, true},
          {:keeps, &%{state: &1}, false},
          {nil, &both/2, false}
        ] do
      {:ok, pid} = Firmware.start_link(bug)
      watch = watch(pid, function)
      for event <- [:approve_only, :activate, :rollback], do: :gen_statem.call(pid, event)

      if found? do
        message = forbidden(watch)
        assert message =~ "does not allow step 3"
        assert message =~ "after:  approved: true, state: :staged"
        assert message =~ "roll_back: approved: false, state: :staged"
      else
        assert :ok = Conformance.assert_allowed(watch)
      end
    end
  end

  test "a callback that does two actions is refused, and the message names them" do
    {:ok, pid} = Firmware.start_link(nil)
    watch = watch(pid, &both/2)
    :gen_statem.call(pid, {:approve, "token"})

    assert forbidden(watch) =~ """
             The spec needs two actions for it:
               approve, then activate
             Either the code skips a step, or the two should be one action in the spec.
           """
  end

  test "a change that two actions do not explain gets no such hint" do
    watch = Conformance.new(@firmware_spec)
    Conformance.observe(watch, %{state: :active, approved: true})
    Conformance.observe(watch, %{state: :active, approved: false})
    refute forbidden(watch) =~ "two actions"
  end

  test "nothing reaches the mailbox of the test, and two watches do not disturb each other" do
    {:ok, pid} = Firmware.start_link(:keeps)
    first = watch(pid, &both/2)
    :gen_statem.call(pid, :approve_only)
    second = watch(pid, &both/2)
    :gen_statem.call(pid, :activate)
    assert :ok = Conformance.assert_allowed(first)
    assert :ok = Conformance.assert_allowed(second)
    :gen_statem.call(pid, :rollback)
    assert forbidden(first) =~ "step 3"
    assert forbidden(second) =~ "step 2"
    assert {:messages, []} = Process.info(self(), :messages)
  end

  test "the trace ends with the test, and the process goes on" do
    {:ok, pid} = Firmware.start_link(nil)

    {collector, session} =
      Task.await(
        Task.async(fn ->
          watch = watch(pid, &both/2)
          :gen_statem.call(pid, :approve_only)
          {watch.trace.collector, watch.trace.session}
        end)
      )

    monitor = Process.monitor(collector)
    assert_receive {:DOWN, ^monitor, _, _, _}, 5_000
    assert_raise ArgumentError, fn -> :trace.info(session, pid, :flags) end
    assert :ok = :gen_statem.call(pid, :activate)
  end

  test "the trace ends in silence when the process goes on after the record is gone" do
    log =
      ExUnit.CaptureLog.capture_log(fn ->
        {:ok, pid} = Firmware.start_link(nil)
        watch = watch(pid, &both/2)
        monitor = Process.monitor(watch.trace.collector)
        :ets.delete(watch.table)
        :gen_statem.call(pid, :approve_only)
        assert_receive {:DOWN, ^monitor, _, _, :normal}, 5_000
      end)

    refute log =~ "StatemTrace"
  end

  test "misuse" do
    {:ok, agent} = Agent.start_link(fn -> 0 end)
    {:ok, pid} = Firmware.start_link(nil)

    for {call, message} <- [
          {fn -> watch(agent, &both/2) end, "needs a function with one argument"},
          {fn -> pid |> watch(&both/2) |> Conformance.observe(%{state: :staged}) end,
           "already records the data"},
          {fn -> pid |> watch(&both/2) |> Conformance.assert_allowed() end, "no callback of"}
        ] do
      assert assert_raise(ArgumentError, call).message =~ message
    end
  end
end
