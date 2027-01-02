# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.Atoms do
  @moduledoc """
  Collects the atoms a spec uses as values. TLA+ has no atoms, so each one has
  to be declared as a model value constant.

  Not every atom in a spec is a value. In `forall(:n, :nodes, e(n != :down))`,
  `:n` is a bound name, `:nodes` is the name of a set, and only `:down` is a
  value.
  """

  alias Spark.Dsl.Extension

  # Constructs that bind a name over a set: {op, name, set, body}
  @binders [:forall, :exists, :choose, :filter, :set_map, :fn_of, :seq_select, :select_seq]

  @not_values [nil, true, false, :otherwise]

  @doc """
  Returns a sorted list of atom names used as values in the spec.

  Excludes `true`, `false`, `nil`, and atoms that name a declared constant or
  variable.
  """
  def collect(module) do
    variables = Extension.get_entities(module, [:variables])
    actions = Extension.get_entities(module, [:actions])
    processes = Extension.get_entities(module, [:processes])
    constants = Extension.get_entities(module, [:constants])
    refinements = Extension.get_entities(module, [:refinements])

    all_actions = actions ++ Enum.flat_map(processes, & &1.actions)
    all_variables = variables ++ Enum.flat_map(processes, & &1.variables)

    expressions =
      Enum.flat_map(all_actions, &action_expressions/1) ++
        Enum.map(Extension.get_entities(module, [:initial]), & &1.expr) ++
        Enum.map(Extension.get_entities(module, [:invariants]), & &1.expr) ++
        Enum.map(Extension.get_entities(module, [:properties]), & &1.expr) ++
        Enum.flat_map(refinements, fn ref -> Enum.map(ref.mappings, & &1.expr) end)

    names = MapSet.new(Enum.map(constants, & &1.name) ++ Enum.map(all_variables, & &1.name))

    used =
      Enum.flat_map(all_variables, &default_atoms(&1.default)) ++
        Enum.flat_map(expressions, &atoms(&1, names))

    # The abstract spec's atoms are needed for INSTANCE WITH identity mappings.
    abstract = Enum.flat_map(refinements, &collect(&1.module))

    (used ++ abstract)
    |> Enum.reject(&MapSet.member?(names, &1))
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp action_expressions(action) do
    [action.guard] ++
      transition_expressions(action.transitions) ++
      Enum.flat_map(action.branches, &[&1.guard | transition_expressions(&1.transitions)]) ++
      Enum.flat_map(action.with_choices, fn choice ->
        pick_body(choice) ++ set_expression(choice.set)
      end)
  end

  # The picked name is bound in the body, so wrap each expression in a binder.
  defp pick_body(choice) do
    Enum.map(choice.transitions, &{:exists, choice.variable, nil, &1.expr})
  end

  defp transition_expressions(transitions), do: Enum.map(transitions, & &1.expr)

  # A bare atom in set position is the name of a set.
  defp set_expression(set) when is_atom(set), do: []
  defp set_expression(set), do: [set]

  # --- Variable defaults: plain Elixir terms ---

  defp default_atoms(value) when is_atom(value), do: value_atom(value, MapSet.new())
  defp default_atoms(value) when is_list(value), do: Enum.flat_map(value, &default_atoms/1)

  defp default_atoms(%MapSet{} = value),
    do: value |> MapSet.to_list() |> Enum.flat_map(&default_atoms/1)

  # Map keys are field names.
  defp default_atoms(%{} = value), do: value |> Map.values() |> Enum.flat_map(&default_atoms/1)
  defp default_atoms(_value), do: []

  # --- Expressions ---
  #
  # Each construct has two shapes: `{op, a, b}` from a direct function call, and
  # the quoted `{op, meta, [a, b]}` when written inside `e(...)`. `names` holds
  # the names in scope, which are never values.

  defp atoms({:expr, ast}, names), do: atoms(ast, names)
  defp atoms(value, names) when is_atom(value), do: value_atom(value, names)
  defp atoms(list, names) when is_list(list), do: Enum.flat_map(list, &atoms(&1, names))

  # Quoted variable reference, such as `x` in e(x > 0)
  defp atoms({name, meta, context}, _names)
       when is_atom(name) and is_list(meta) and is_atom(context),
       do: []

  # Quoted call: normalise to the direct form
  defp atoms({op, meta, args}, names) when is_atom(op) and is_list(meta) and is_list(args),
    do: construct(op, args, names)

  # Remote or computed call
  defp atoms({_call, meta, args}, names) when is_list(meta) and is_list(args),
    do: atoms(args, names)

  defp atoms(tuple, names) when is_tuple(tuple) and tuple_size(tuple) > 1 do
    [op | args] = Tuple.to_list(tuple)
    construct(op, args, names)
  end

  defp atoms(_literal, _names), do: []

  defp construct(op, [name, set, body], names) when op in @binders,
    do: atoms(set_expression(set), names) ++ atoms(body, MapSet.put(names, name))

  defp construct(:let_in, [name, binding, body], names),
    do: atoms(binding, names) ++ atoms(body, MapSet.put(names, name))

  # Field names are not values
  defp construct(:record, [pairs], names),
    do: Enum.flat_map(pairs, fn {_field, value} -> atoms(value, names) end)

  # Here both sides of a pair are expressions
  defp construct(:case_of, [clauses], names), do: pair_atoms(clauses, names)

  defp construct(:except_many, [function, pairs], names),
    do: atoms(function, names) ++ pair_atoms(pairs, names)

  defp construct(:if, [condition, branches], names),
    do: atoms(condition, names) ++ atoms(Keyword.values(branches), names)

  # Generated TypeOK invariants: {:member, variable, values}
  defp construct(:member, [_variable, values], names), do: atoms(values, names)

  defp construct(:and_members, [clauses], names),
    do: Enum.flat_map(clauses, fn {_variable, values} -> atoms(values, names) end)

  defp construct(_op, args, names), do: atoms(args, names)

  defp pair_atoms(pairs, names),
    do: Enum.flat_map(pairs, fn {left, right} -> atoms(left, names) ++ atoms(right, names) end)

  defp value_atom(value, _names) when value in @not_values, do: []
  defp value_atom(value, names), do: if(MapSet.member?(names, value), do: [], else: [value])
end
