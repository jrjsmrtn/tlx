# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Conformance.StatemTrace do
  @moduledoc false
  # Reads the state and the data of a `gen_statem` by tracing its callbacks, because
  # `:sys.install/2` shows only the names of its states.
  #
  # A process of its own receives the trace, so nothing reaches the mailbox of the test. It
  # ends with the process that called `start/2`, and ends the trace.

  # `:trace` is new in OTP 27.
  @compile {:no_warn_undefined, :trace}

  defstruct [:collector, :pid, :session]

  @doc """
  Calls `record` with `{:statem, name, data}` for the state now, then with each trace.

  `record` returns `false` when nobody can read the record any more. This ends the trace.
  """
  def start(pid, record) do
    unless Code.ensure_loaded?(:trace) do
      raise ArgumentError,
            "reading the data of a gen_statem needs OTP 27. " <>
              "Use a function with one argument to check the name of the state."
    end

    module = callback_module!(pid)
    owner = self()
    collector = spawn(fn -> collect(owner, record) end)
    session = :trace.session_create(__MODULE__, collector, [])
    send(collector, {:session, session})

    for {function, arity} <- callbacks(module) do
      :trace.function(session, {module, function, arity}, [{:_, [], [{:exception_trace}]}], [
        :local
      ])
    end

    # The process starts its own trace, so no callback runs between the first state and it.
    :sys.replace_state(pid, fn {name, data} = state ->
      record.({:statem, name, data})
      :trace.process(session, self(), true, [:call])
      state
    end)

    %__MODULE__{collector: collector, pid: pid, session: session}
  end

  @doc "Returns when everything that the process did so far is recorded."
  def sync(%__MODULE__{collector: collector, pid: pid}) do
    monitor = Process.monitor(collector)
    send(collector, {:sync, pid, self(), monitor})

    receive do
      {^monitor, :synced} -> Process.demonitor(monitor, [:flush])
      {:DOWN, ^monitor, _, _, reason} -> exit({reason, {__MODULE__, :sync, [pid]}})
    end
  end

  @doc "Turns the traces into `{:statem, name, data}`, one for each callback."
  def states([first | entries]) do
    {states, _calls} = Enum.reduce(entries, {[first], []}, &add/2)
    Enum.reverse(states)
  end

  # `calls` has the state before the callback that runs, under a `:nested` for each
  # function that it called in turn. Only the callback itself gives a state.
  defp add({:call, function, args}, {[last | _] = states, []}) do
    case before(function, args) do
      :other -> {states, [:other]}
      # Something else than a callback changed the state, such as `:sys.replace_state/2`.
      state when state != last -> {[state | states], [state]}
      state -> {states, [state]}
    end
  end

  defp add({:call, _function, _args}, {states, calls}), do: {states, [:nested | calls]}

  defp add({:result, result}, {states, [{:statem, name, data}]}),
    do: {[next(result, name, data) | states], []}

  defp add(_end_of_call, {states, [_ | calls]}), do: {states, calls}

  # The functions that can be a callback. A helper with three arguments is always called by
  # a callback, and `terminate/3` is told apart in `before/2`.
  defp callbacks(module) do
    for {name, arity} = function <- module.module_info(:exports),
        arity == 3 or {name, arity} == {:handle_event, 4},
        do: function
  end

  # The state before a callback, or `:other` for a function that is not one.
  defp before(:handle_event, [_type, _event, name, data]), do: {:statem, name, data}
  defp before(:terminate, _args), do: :other
  defp before(name, [_type, _event, data]), do: {:statem, name, data}

  # The state after a callback, by what it returned.
  defp next({:next_state, name, data}, _, _), do: {:statem, name, data}

  defp next({:next_state, name, data, actions}, _, _),
    do: same_module!(actions, {:statem, name, data})

  defp next({keep, data}, name, _) when keep in [:keep_state, :repeat_state],
    do: {:statem, name, data}

  defp next({keep, data, actions}, name, _) when keep in [:keep_state, :repeat_state],
    do: same_module!(actions, {:statem, name, data})

  defp next({keep, actions}, name, data)
       when keep in [:keep_state_and_data, :repeat_state_and_data],
       do: same_module!(actions, {:statem, name, data})

  defp next(same, name, data)
       when same in [:keep_state_and_data, :repeat_state_and_data, :stop],
       do: {:statem, name, data}

  defp next({:stop, _reason}, name, data), do: {:statem, name, data}
  defp next({:stop, _reason, data}, name, _), do: {:statem, name, data}
  defp next({:stop_and_reply, _reason, _replies}, name, data), do: {:statem, name, data}
  defp next({:stop_and_reply, _reason, _replies, data}, name, _), do: {:statem, name, data}

  defp next(other, _, _) do
    raise ArgumentError, "not a result of a gen_statem callback: #{inspect(other)}"
  end

  defp same_module!(actions, state) do
    changes? =
      Enum.any?(List.wrap(actions), fn action ->
        action == :pop_callback_module or
          match?(
            {change, _} when change in [:change_callback_module, :push_callback_module],
            action
          )
      end)

    if changes? do
      raise ArgumentError,
            "cannot follow a gen_statem that changes its callback module. " <>
              "Use a function with one argument to check the name of the state."
    end

    state
  end

  defp callback_module!(pid) do
    case :proc_lib.translate_initial_call(pid) do
      {module, :init, 1} ->
        module

      other ->
        raise ArgumentError,
              "cannot find the callback module of a gen_statem started by #{inspect(other)}. " <>
                "Use a function with one argument to check the name of the state."
    end
  end

  # ---- The process that receives the trace ----

  defp collect(owner, record) do
    monitor = Process.monitor(owner)
    session = receive do: ({:session, session} -> session)
    collect(monitor, session, record, %{})
  end

  defp collect(monitor, session, record, waiting) do
    receive do
      {:trace, _pid, :call, {_module, function, args}} ->
        keep({:call, function, args}, monitor, session, record, waiting)

      {:trace, _pid, :return_from, _function, result} ->
        keep({:result, result}, monitor, session, record, waiting)

      # A callback may throw its result.
      {:trace, _pid, :exception_from, _function, {:throw, result}} ->
        keep({:result, result}, monitor, session, record, waiting)

      {:trace, _pid, :exception_from, _function, _error} ->
        keep(:crash, monitor, session, record, waiting)

      # The answer comes after every trace that the process caused before.
      {:sync, pid, from, tag} ->
        ref = :trace.delivered(session, pid)
        collect(monitor, session, record, Map.put(waiting, ref, {from, tag}))

      {:trace_delivered, _pid, ref} ->
        {{from, tag}, waiting} = Map.pop!(waiting, ref)
        send(from, {tag, :synced})
        collect(monitor, session, record, waiting)

      {:DOWN, ^monitor, _, _, _} ->
        :trace.session_destroy(session)
    end
  end

  defp keep(entry, monitor, session, record, waiting) do
    if record.(entry),
      do: collect(monitor, session, record, waiting),
      else: :trace.session_destroy(session)
  end
end
