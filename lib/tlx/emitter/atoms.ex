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

  @not_values [true, false, :otherwise]

  @doc """
  Returns the sorted atoms to declare as model values: those the spec uses, those
  it lists in `atoms`, and those of the specs it refines.

  Excludes `true`, `false`, and atoms that name a constant or variable. Includes
  `nil`, which is a model value too (ADR-0017).
  """
  def collect(module) do
    names = constant_names(module) ++ variable_names(module)
    inherited_constants = Enum.map(inherited_constants(module), & &1.name)

    # The abstract spec's atoms are needed for INSTANCE WITH identity mappings.
    abstract = module |> refinements() |> Enum.flat_map(&collect(&1.module))

    (used(module) ++ (declared(module) || []) ++ abstract)
    |> Enum.reject(&(&1 in names or &1 in inherited_constants))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "Returns the `atoms` list of a spec, or `nil` when it has none."
  def declared(spec), do: Extension.get_opt(spec, [:spec_config], :atoms, nil)

  @doc """
  Returns the sorted atoms a spec itself uses as values, without those of the
  specs it refines. Accepts a module or a Spark DSL state.
  """
  def used(spec) do
    names = MapSet.new(constant_names(spec) ++ variable_names(spec))

    defaults =
      for(v <- all_variables(spec), v.has_default?, atom <- default_atoms(v.default), do: atom)

    (defaults ++ Enum.flat_map(expressions(spec), &atoms(&1, names)))
    |> Enum.reject(&MapSet.member?(names, &1))
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp expressions(spec) do
    processes = Extension.get_entities(spec, [:processes])
    actions = Extension.get_entities(spec, [:actions]) ++ Enum.flat_map(processes, & &1.actions)

    Enum.flat_map(actions, &action_expressions/1) ++
      Enum.flat_map(processes, &set_expression(&1.set)) ++
      Enum.map(Extension.get_entities(spec, [:initial]), & &1.expr) ++
      Enum.map(Extension.get_entities(spec, [:invariants]), & &1.expr) ++
      Enum.map(Extension.get_entities(spec, [:properties]), & &1.expr) ++
      Enum.flat_map(refinements(spec), fn ref -> Enum.map(ref.mappings, & &1.expr) end)
  end

  @doc "Returns the list of keys of each `record` in the expressions of a spec."
  def records(spec), do: spec |> expressions() |> find_records()

  @doc "Returns the keys of every `record` in these expressions."
  def expression_keys(expressions), do: expressions |> find_records() |> List.flatten()

  @doc """
  Returns the atoms that a spec uses as keys, in a `record` or a default map. Unlike
  `used/1`, it includes those that are also the name of a variable or a constant.
  """
  def keys(spec) do
    defaults = for v <- all_variables(spec), v.has_default?, do: v.default

    (List.flatten(records(spec)) ++ map_keys(defaults))
    |> Enum.reject(&(&1 in @not_values))
    |> Enum.uniq()
  end

  defp find_records({:record, meta, [pairs]}) when is_list(meta) and is_list(pairs),
    do: find_records({:record, pairs})

  defp find_records({:record, pairs} = term) when is_list(pairs) do
    if Keyword.keyword?(pairs),
      do: [Keyword.keys(pairs) | find_records(Keyword.values(pairs))],
      else: find_records(Tuple.to_list(term))
  end

  defp find_records(term) when is_tuple(term), do: term |> Tuple.to_list() |> find_records()
  defp find_records(terms) when is_list(terms), do: Enum.flat_map(terms, &find_records/1)
  defp find_records(_term), do: []

  @doc "Returns the atoms that are keys of a map somewhere in these default values."
  def map_keys(%MapSet{} = set), do: set |> MapSet.to_list() |> map_keys()
  def map_keys(list) when is_list(list), do: Enum.flat_map(list, &map_keys/1)

  def map_keys(%{} = map) do
    Enum.flat_map(map, fn {key, value} ->
      if(is_atom(key), do: [key], else: map_keys(key)) ++ map_keys(value)
    end)
  end

  def map_keys(_value), do: []

  @doc """
  Returns the atoms used as values in an expression, which may be quoted source
  code. `names` are atoms that name something in scope, so are never values.
  """
  def in_expression(expression, names \\ []), do: atoms(expression, MapSet.new(names))

  @doc """
  Returns the constants of refined specs that this spec must also declare, so
  that `INSTANCE ... WITH` can map them to themselves. Leaves out constants that
  the spec declares, uses as a variable name, or maps explicitly.
  """
  def inherited_constants(spec) do
    own = constant_names(spec) ++ variable_names(spec)

    spec
    |> refinements()
    |> Enum.flat_map(fn ref ->
      mapped = Enum.map(ref.mappings, & &1.variable)
      constants = Extension.get_entities(ref.module, [:constants])
      Enum.reject(constants ++ inherited_constants(ref.module), &(&1.name in mapped))
    end)
    |> Enum.reject(&(&1.name in own))
    |> Enum.uniq_by(& &1.name)
  end

  @doc """
  Returns every name a spec receives from the specs it refines. Safe to call
  while the spec is compiling.
  """
  def inherited_names(spec) do
    Enum.each(refinements(spec), &Code.ensure_compiled!(&1.module))

    Enum.map(inherited_constants(spec), & &1.name) ++
      Enum.flat_map(refinements(spec), &collect(&1.module))
  end

  @doc "Returns the names of the constants a spec declares."
  def constant_names(spec), do: Enum.map(Extension.get_entities(spec, [:constants]), & &1.name)

  @doc "Returns the names of a spec's variables, including those of its processes."
  def variable_names(spec), do: Enum.map(all_variables(spec), & &1.name)

  defp all_variables(spec) do
    Extension.get_entities(spec, [:variables]) ++
      Enum.flat_map(Extension.get_entities(spec, [:processes]), & &1.variables)
  end

  defp refinements(spec), do: Extension.get_entities(spec, [:refinements])

  defp action_expressions(action) do
    guard_expression(action) ++
      transition_expressions(action.transitions) ++
      Enum.flat_map(
        action.branches,
        &(guard_expression(&1) ++ transition_expressions(&1.transitions))
      ) ++
      Enum.flat_map(action.with_choices, fn choice ->
        pick_body(choice) ++ set_expression(choice.set)
      end)
  end

  defp guard_expression(%{guard: nil}), do: []
  defp guard_expression(%{guard: guard}), do: [guard]

  # The picked name is bound in the body, so wrap each expression in a binder.
  defp pick_body(choice) do
    Enum.map(choice.transitions, &{:exists, choice.variable, nil, &1.expr})
  end

  defp transition_expressions(transitions), do: Enum.map(transitions, & &1.expr)

  # A bare atom in set position is the name of a set.
  defp set_expression(set) when is_atom(set), do: []
  defp set_expression(set), do: [set]

  # --- Variable defaults: plain Elixir terms ---

  defp default_atoms(value) when is_atom(value), do: value_atom(value)
  defp default_atoms(value) when is_list(value), do: Enum.flat_map(value, &default_atoms/1)

  defp default_atoms(%MapSet{} = value),
    do: value |> MapSet.to_list() |> Enum.flat_map(&default_atoms/1)

  defp default_atoms(%{} = value) do
    Enum.flat_map(value, fn {key, value} -> default_atoms(key) ++ default_atoms(value) end)
  end

  defp default_atoms(_value), do: []

  # --- Expressions ---
  #
  # Each construct has two shapes: `{op, a, b}` from a direct function call, and
  # the quoted `{op, meta, [a, b]}` when written inside `e(...)`. `names` holds
  # the names in scope, which are never values.

  defp atoms({:expr, ast}, names), do: atoms(ast, names)

  defp atoms(value, names) when is_atom(value),
    do: if(MapSet.member?(names, value), do: [], else: value_atom(value))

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

  # A key is a value, also when something in scope has its name (ADR-0022).
  defp construct(:record, [pairs], names),
    do: Enum.flat_map(pairs, fn {key, value} -> value_atom(key) ++ atoms(value, names) end)

  # The source of a default map, which only the Credo check reads
  defp construct(:%{}, [{_, _} | _] = pairs, names), do: pair_atoms(pairs, names)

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

  defp value_atom(value) when value in @not_values, do: []
  defp value_atom(value), do: [value]
end
