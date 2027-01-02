# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Conformance do
  @moduledoc """
  Check in a test that running code does only what its spec allows.

      test "a locked door stays locked" do
        door = start_supervised!(Door)

        watch =
          TLX.Conformance.watch(door, DoorSpec, fn state ->
            %{state: state.status, tries: state.wrong}
          end)

        Door.lock(door)
        Door.open(door)

        TLX.Conformance.assert_allowed(watch)
      end

  The function turns the state of the process into values of spec variables. It may
  leave variables out, but what it leaves out cannot fail.

  For a `GenServer` the function gets the state. For a `gen_statem` it gets the name of the
  state, or the name and the data if it has two arguments:

      TLX.Conformance.watch(door, DoorSpec, fn name, data ->
        %{state: name, tries: data.wrong}
      end)

  Two arguments need OTP 27, because the data is read by tracing the callbacks.

  ## What is allowed

  The check keeps every state of the spec that fits what was seen so far.

    * It starts from every reachable state that fits the first observation.
    * One callback is one action of the spec, or none if no observed value changed.
    * An action that changes no observed value can happen at any time.

  ## Limits

    * It checks the runs that the test makes. It does not prove the code.
    * It assumes that the spec is right. Use `mix tlx.check` for the spec.
    * It compares states. It does not know which call caused a change, so a wrong call that
      makes an allowed change passes.
    * A callback that does two actions of the spec at once is forbidden. The message names
      them, so that you can make them one action in the spec.
    * The state that a callback returns with `:stop` is seen only if it also replies.
    * It explores every state of the spec, so constants need small values.

  ## Options of `watch/4` and `new/2`

    * `:constants` - map of constant name to value, as in `TLX.Simulator.simulate/2`
    * `:max_states`, `:max_steps` - as in `TLX.Simulator.explore/2`
  """

  alias Spark.Dsl.Extension
  alias TLX.Conformance.StatemTrace
  alias TLX.Simulator

  defmodule ForbiddenError do
    @moduledoc "Raised when code does something that its spec does not allow."
    defexception [:message]
  end

  @enforce_keys [:spec, :steps, :variables, :table]
  defstruct [:spec, :steps, :variables, :table, :pid, :function, :trace]

  @opaque t :: %__MODULE__{}

  @doc """
  Watch a `GenServer` or `gen_statem` from now on. See the module documentation.

  The record of the watch ends with the process that calls this function.
  """
  @spec watch(
          GenServer.server(),
          module(),
          (term() -> map()) | (term(), term() -> map()),
          keyword()
        ) :: t()
  def watch(server, spec, function, opts \\ [])
      when is_function(function, 1) or is_function(function, 2) do
    pid = local_pid!(server)
    watch = %{new(spec, opts) | pid: pid, function: function}

    case {behaviour!(pid), function} do
      {:gen_server, function} when is_function(function, 2) ->
        raise ArgumentError, "the state of a GenServer needs a function with one argument"

      {:gen_statem, function} when is_function(function, 2) ->
        %{watch | trace: StatemTrace.start(pid, &record_trace(watch.table, &1))}

      {behaviour, _function} ->
        install(watch, behaviour)
    end
  end

  defp install(%{pid: pid, table: table} = watch, behaviour) do
    # Both functions run in the watched process, one after the other. So the record has
    # the order of the events, and nothing happens between the first state and the rest.
    :ok = :sys.install(pid, {table, &record_event/3, table})

    :sys.replace_state(pid, fn state ->
      record(table, {:state, visible(behaviour, state)})
      state
    end)

    watch
  end

  @doc """
  Start a record without a process, for `observe/2`.

  Use it for what is not a `GenServer` or a `gen_statem`, such as the assigns of a
  LiveView or the attributes of an Ash record.
  """
  @spec new(module(), keyword()) :: t()
  def new(spec, opts \\ []) do
    constants = Map.new(opts[:constants] || %{})
    reject_open_constants!(spec, constants)

    %__MODULE__{
      spec: spec,
      steps: explore!(spec, opts),
      variables: variables(spec),
      table: :ets.new(__MODULE__, [:ordered_set, :public])
    }
  end

  @doc """
  Record values of spec variables by hand, such as `%{state: :open}`.

  Call it once before the first action, then after each action.
  """
  @spec observe(t(), map()) :: t()
  def observe(%__MODULE__{trace: %StatemTrace{}}, _values) do
    raise ArgumentError, "`watch` already records the data of this process"
  end

  def observe(%__MODULE__{} = watch, values) do
    record(watch.table, {:values, values})
    watch
  end

  @doc """
  Raise `TLX.Conformance.ForbiddenError` if the spec does not allow what was recorded.

  Raises `ArgumentError` if nothing happened since the first observation.
  """
  @spec assert_allowed(t()) :: :ok
  def assert_allowed(%__MODULE__{} = watch) do
    if watch.pid, do: wait_for_reports(watch.pid)
    if watch.trace, do: StatemTrace.sync(watch.trace)

    case observations(watch) do
      [first, second | rest] ->
        follow([second | rest], first, start(watch, first), [first], watch)

      _ ->
        raise ArgumentError,
              "nothing to check against #{inspect(watch.spec)}: " <>
                if(watch.pid,
                  do: "no callback of #{inspect(watch.pid)} ran since `watch`.",
                  else: "call `observe` before the first action and after each one."
                )
    end
  end

  # ---- The record ----

  defp record_event(table, event, _extra) do
    case event do
      {:out, _reply, _to, state} -> record(table, {:state, state})
      {:noreply, state} -> record(table, {:state, state})
      {:consume, _event, _old, new} -> record(table, {:state, new})
      {:postpone, _event, _old, new} -> record(table, {:state, new})
      _ -> :ok
    end

    table
  rescue
    # The test is over and its table is gone. This removes the function.
    ArgumentError -> :done
  end

  # The table goes with the test, and a process can go on a little longer.
  defp record_trace(table, entry) do
    record(table, entry)
  rescue
    ArgumentError -> false
  end

  defp record(table, entry) do
    :ets.insert(table, {:erlang.unique_integer([:monotonic]), entry})
  end

  defp visible(:gen_statem, {name, _data}), do: name
  defp visible(:gen_server, state), do: state

  # A reply can arrive before the report of the new state. The process answers this
  # only after its earlier reports.
  defp wait_for_reports(pid) do
    :sys.get_state(pid)
  catch
    :exit, reason -> if Process.alive?(pid), do: exit(reason)
  end

  defp observations(watch) do
    entries = for {_, entry} <- :ets.tab2list(watch.table), do: entry

    entries = if watch.trace, do: StatemTrace.states(entries), else: entries

    values =
      Enum.map(entries, fn
        {:state, state} -> watch.function.(state)
        {:statem, name, data} -> watch.function.(name, data)
        {:values, values} -> values
      end)

    Enum.each(values, &check_values!(&1, hd(values), watch))
    values
  end

  defp check_values!(values, first, watch) do
    spec = inspect(watch.spec)

    cond do
      not is_map(values) or is_struct(values) or values == %{} ->
        raise ArgumentError,
              "expected a map of variables of #{spec} to values, got: #{inspect(values)}"

      (unknown = Map.keys(values) -- watch.variables) != [] ->
        raise ArgumentError,
              "#{spec} has no variable #{names(unknown)}. It has #{names(watch.variables)}."

      Map.keys(values) != Map.keys(first) ->
        raise ArgumentError,
              "every observation needs the same variables. The first has " <>
                "#{names(Map.keys(first))}, a later one has #{names(Map.keys(values))}."

      true ->
        :ok
    end
  end

  # ---- The check ----

  defp start(watch, first) do
    case for state <- Map.keys(watch.steps), fits?(state, first), do: state do
      [] ->
        raise ForbiddenError,
              "#{inspect(watch.spec)} has no state with #{show(first)}." <>
                unknown_values(first, watch)

      states ->
        states
    end
  end

  # `states` are the states that the spec can be in after `previous`.
  defp follow([], _previous, _states, _seen, _watch), do: :ok

  defp follow([same | rest], same, states, seen, watch),
    do: follow(rest, same, with_unseen_steps(states, same, watch), [same | seen], watch)

  defp follow([values | rest], previous, states, seen, watch) do
    states = with_unseen_steps(states, previous, watch)
    steps = for state <- states, step <- Map.fetch!(watch.steps, state), do: step

    case for {_name, next} <- steps, fits?(next, values), uniq: true, do: next do
      [] -> raise ForbiddenError, forbidden(values, previous, steps, seen, watch)
      next -> follow(rest, values, next, [values | seen], watch)
    end
  end

  # Adds the states reached by actions that change no observed value.
  defp with_unseen_steps(states, values, watch),
    do: unseen(states, MapSet.new(states), values, watch)

  defp unseen([], found, _values, _watch), do: MapSet.to_list(found)

  defp unseen(states, found, values, watch) do
    new =
      for state <- states,
          {_name, next} <- Map.fetch!(watch.steps, state),
          fits?(next, values),
          not MapSet.member?(found, next),
          uniq: true,
          do: next

    unseen(new, MapSet.union(found, MapSet.new(new)), values, watch)
  end

  defp fits?(state, values), do: Map.take(state, Map.keys(values)) === values

  # ---- Messages ----

  defp forbidden(values, previous, steps, seen, watch) do
    variables = Map.keys(values)

    allowed =
      for {name, next} <- steps,
          next = Map.take(next, variables),
          next != previous,
          uniq: true,
          do: "    #{name}: #{show(next)}"

    """
    #{inspect(watch.spec)} does not allow step #{length(seen)}.

      before: #{show(previous)}
      after:  #{show(values)}

    #{allowed(allowed)}#{two_actions(values, steps, watch)}#{unknown_values(values, watch)}

      Steps so far:
    #{history(seen)}
    """
  end

  defp allowed([]), do: "  The spec allows no change there."

  defp allowed(lines) do
    more = if length(lines) > 10, do: ["    and #{length(lines) - 10} more"], else: []
    Enum.join(["  The spec allows these changes there:" | Enum.take(lines, 10)] ++ more, "\n")
  end

  # Often the callback does in one go what the spec does in two.
  defp two_actions(values, steps, watch) do
    pairs =
      for {first, between} <- steps,
          {second, next} <- Map.fetch!(watch.steps, between),
          fits?(next, values),
          uniq: true,
          do: "    #{first}, then #{second}"

    if pairs == [] do
      ""
    else
      "\n\n  The spec needs two actions for it:\n" <>
        Enum.join(Enum.take(pairs, 3), "\n") <>
        "\n  Either the code skips a step, or the two should be one action in the spec."
    end
  end

  defp history(seen) do
    last = length(seen) - 1

    seen
    |> Enum.take(8)
    |> Enum.with_index(fn values, i -> "    #{last - i}. #{show(values)}" end)
    |> Enum.reverse()
    |> Enum.join("\n")
  end

  # Most often a difference in names, such as `:opened` for `:open`.
  defp unknown_values(values, watch) do
    for {variable, value} <- values,
        known = watch.steps |> Map.keys() |> Enum.map(& &1[variable]) |> Enum.uniq(),
        value not in known,
        into: "" do
      shown = known |> Enum.sort() |> Enum.take(10) |> Enum.map_join(", ", &inspect/1)
      more = if length(known) > 10, do: ", and #{length(known) - 10} more", else: ""
      "\n  In the spec, #{variable} is never #{inspect(value)}. Its values: #{shown}#{more}."
    end
  end

  defp show(values) do
    Enum.map_join(Enum.sort(values), ", ", fn {name, value} -> "#{name}: #{inspect(value)}" end)
  end

  defp names(names), do: names |> Enum.sort() |> Enum.map_join(", ", &inspect/1)

  # ---- The process and the spec ----

  defp local_pid!(server) do
    case GenServer.whereis(server) do
      pid when is_pid(pid) and node(pid) == node() -> pid
      nil -> raise ArgumentError, "no process for #{inspect(server)}"
      _ -> raise ArgumentError, "#{inspect(server)} is on another node. Watch it from there."
    end
  end

  defp behaviour!(pid) do
    case :sys.get_status(pid) do
      {:status, _pid, {:module, behaviour}, _} when behaviour in [:gen_server, :gen_statem] ->
        behaviour

      {:status, _pid, {:module, other}, _} ->
        raise ArgumentError,
              "cannot watch a #{inspect(other)}, only a GenServer or a gen_statem. " <>
                "Use `new/2` and `observe/2` to record by hand."
    end
  end

  defp variables(spec) do
    processes = Extension.get_entities(spec, [:processes])

    Enum.map(
      Extension.get_entities(spec, [:variables]) ++ Enum.flat_map(processes, & &1.variables),
      & &1.name
    )
  end

  # The simulator lets such a constant stand for itself. Then `n < max` is always true.
  defp reject_open_constants!(spec, constants) do
    open =
      for c <- Extension.get_entities(spec, [:constants]),
          c.value == nil,
          not is_map_key(constants, c.name),
          do: c.name

    if open != [] do
      raise ArgumentError,
            "#{inspect(spec)} needs a value for #{names(open)}. " <>
              "Give it with `constants: %{#{hd(open)}: ...}`."
    end
  end

  defp explore!(spec, opts) do
    case Simulator.explore(spec, opts) do
      {:ok, steps} ->
        steps

      {:error, limit} ->
        raise ArgumentError,
              "#{inspect(spec)} has more states or steps than `#{limit}` allows. " <>
                "Use smaller constants, or guards that stop variables from growing."
    end
  end
end
