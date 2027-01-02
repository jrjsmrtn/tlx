# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Transformers.TypeOK do
  @moduledoc "Spark transformer that auto-generates a `TypeOK` invariant from variable usage when the user hasn't declared one."
  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer

  @doc """
  Auto-generates a TypeOK invariant from variable usage.

  Collects all literal values assigned to each variable via `next` transitions.
  Variables whose transitions only use literals (atoms, booleans) get a
  TypeOK invariant: `var \\in {val1, val2, ...}`.

  Variables with arithmetic expressions or no literal assignments are skipped.
  Variables with `type_ok: false` are excluded.
  """
  def transform(dsl_state) do
    variables = Transformer.get_entities(dsl_state, [:variables])
    actions = Transformer.get_entities(dsl_state, [:actions])
    processes = Transformer.get_entities(dsl_state, [:processes])
    existing = Transformer.get_entities(dsl_state, [:invariants])

    # Skip if user already defined a TypeOK invariant
    if Enum.any?(existing, &(&1.name == :type_ok)) do
      {:ok, dsl_state}
    else
      all_actions = actions ++ Enum.flat_map(processes, &(&1.actions || []))
      names = Enum.map(variables, & &1.name)
      global = variables |> collect_values(all_actions) |> Map.take(names) |> clauses()

      local =
        for process <- processes,
            clauses =
              process.variables |> collect_values(process.actions) |> local_clauses(process),
            clauses != [],
            do: {process.set, clauses}

      case build_type_ok(global, local) do
        nil -> {:ok, dsl_state}
        invariant -> {:ok, Transformer.add_entity(dsl_state, [:invariants], invariant)}
      end
    end
  end

  def after?(TLX.Verifiers.TransitionTargets), do: false
  def after?(_), do: false

  defp collect_values(variables, actions) do
    var_defaults =
      Map.new(variables, fn var ->
        {var.name, if(enum_value?(var.default), do: MapSet.new([var.default]), else: nil)}
      end)

    all_transitions =
      Enum.flat_map(actions, fn action ->
        action.transitions ++
          Enum.flat_map(action.branches ++ action.with_choices, & &1.transitions)
      end)

    Enum.reduce(all_transitions, var_defaults, &update_value_set/2)
  end

  defp update_value_set(transition, acc) do
    case extract_literal(transition.expr) do
      {:ok, value} ->
        Map.update(acc, transition.variable, MapSet.new([value]), fn
          nil -> nil
          set -> MapSet.put(set, value)
        end)

      :not_literal ->
        Map.put(acc, transition.variable, nil)
    end
  end

  # Booleans are atoms, so the is_atom/1 clauses already cover true and false.
  defp extract_literal({:expr, value}) when is_atom(value), do: {:ok, value}
  defp extract_literal(value) when is_atom(value) and not is_nil(value), do: {:ok, value}
  defp extract_literal(_), do: :not_literal

  defp enum_value?(value) when is_atom(value) and value not in [nil, true, false], do: true
  defp enum_value?(_), do: false

  # A process also assigns global variables. They are checked with the others.
  defp local_clauses(value_map, process) do
    value_map |> Map.take(TLX.Processes.variable_names(process)) |> clauses()
  end

  defp clauses(value_map) do
    value_map
    |> Enum.filter(fn {_var, values} -> values != nil and MapSet.size(values) >= 2 end)
    |> Enum.sort_by(&elem(&1, 0))
  end

  defp build_type_ok([], []), do: nil
  defp build_type_ok(global, []), do: invariant(build_conjunction(global))

  # A variable of a process has one value for each member.
  defp build_type_ok(global, local) do
    members =
      for {set, clauses} <- local do
        {:forall, :self, set, {:expr, all_of(Enum.map(clauses, &in_values(&1, :each)))}}
      end

    case Enum.map(global, &in_values(&1, :one)) ++ members do
      [only] -> invariant(only)
      several -> invariant({:expr, all_of(several)})
    end
  end

  defp all_of(terms), do: Enum.reduce(terms, fn term, acc -> {:and, [], [acc, term]} end)

  defp in_values({var, values}, kind) do
    variable = {var, [], nil}
    value = if kind == :each, do: {:at, [], [variable, {:self, [], nil}]}, else: variable
    {:in_set, [], [value, {:set_of, [], [values |> MapSet.to_list() |> Enum.sort()]}]}
  end

  defp invariant(expr),
    do: %TLX.Invariant{name: :type_ok, expr: expr, generated?: true, __identifier__: :type_ok}

  defp build_conjunction([{var, values}]) do
    {:member, var, MapSet.to_list(values) |> Enum.sort()}
  end

  defp build_conjunction([first | rest]) do
    {:and_members,
     [first | rest]
     |> Enum.map(fn {var, values} ->
       {var, MapSet.to_list(values) |> Enum.sort()}
     end)}
  end
end
