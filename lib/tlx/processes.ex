# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Processes do
  @moduledoc """
  Gives processes their meaning (ADR-0018). The TLA+ emitter and the simulator
  both use `expand/1`, so they cannot disagree about it.

  A variable of a process is a function from the members of its set. Inside the
  process, `state` means `state[self]`, where `self` is the member that acts.
  """

  alias Spark.Dsl.Extension

  # Constructs that bind a name over a set: {op, name, set, body}
  @binders [:forall, :exists, :choose, :filter, :set_map, :fn_of, :seq_select, :select_seq]

  # Constructs whose first argument is a function, so may be a process variable
  @function_first [:at, :except, :except_many, :domain]

  @self {:self, [], nil}

  @doc "Names of the variables a process declares."
  def variable_names(process), do: Enum.map(process.variables, & &1.name)

  @doc """
  Returns the process with its actions written in terms of `self`, and with the
  fairness of the process given to each action that has none.
  """
  def expand(process) do
    names = variable_names(process)
    %{process | actions: Enum.map(process.actions, &expand_action(&1, names, process.fairness))}
  end

  @doc "Raises for a spec with processes. `what` cannot express them yet."
  def reject!(module, what) do
    case Extension.get_entities(module, [:processes]) do
      [] ->
        :ok

      [process | _] ->
        raise ArgumentError,
              "#{what} does not support processes yet (process #{inspect(process.name)} in " <>
                "#{inspect(module)}). Emit TLA+ instead."
    end
  end

  @doc """
  Returns a variable from `names` that an expression uses as a plain value, or
  `nil`. `at(state, p)` is fine: it reads the value of one member.
  """
  def plain_use(expression, names) do
    walk(expression, names, {:outside, &throw({:plain_use, &1})})
    nil
  catch
    {:plain_use, name} -> name
  end

  @doc "True when an expression binds `name`, as `forall(name, ...)` does."
  def binds?({op, name, _, _}, name) when op in @binders or op == :let_in, do: true

  def binds?({op, meta, [name | _]}, name)
      when (op in @binders or op == :let_in) and is_list(meta),
      do: true

  def binds?(term, name) when is_tuple(term), do: term |> Tuple.to_list() |> binds?(name)
  def binds?(term, name) when is_list(term), do: Enum.any?(term, &binds?(&1, name))
  def binds?(_term, _name), do: false

  # --- Actions ---

  defp expand_action(action, names, fairness) do
    # A picked name hides a variable of the same name.
    inner = names -- Enum.map(action.with_choices, & &1.variable)

    %{
      action
      | fairness: action.fairness || fairness,
        guard: rewrite(action.guard, names),
        transitions: expand_transitions(action.transitions, inner, names),
        branches:
          Enum.map(action.branches, fn branch ->
            transitions = expand_transitions(branch.transitions, names, names)
            %{branch | guard: rewrite(branch.guard, names), transitions: transitions}
          end),
        with_choices:
          Enum.map(action.with_choices, fn choice ->
            transitions = expand_transitions(choice.transitions, inner, names)
            %{choice | set: rewrite(choice.set, names), transitions: transitions}
          end)
    }
  end

  defp expand_transitions(transitions, readable, names) do
    Enum.map(transitions, fn transition ->
      value = rewrite(transition.expr, readable)

      if transition.variable in names,
        do: %{transition | expr: {:except, transition.variable, {:expr, @self}, value}},
        else: %{transition | expr: value}
    end)
  end

  defp rewrite(nil, _names), do: nil

  defp rewrite(expression, names),
    do: walk(expression, names, {:inside, &{:at, [], [{&1, [], nil}, @self]}})

  # --- Walking an expression ---
  #
  # Each construct has two shapes: `{op, a, b}` from a direct call, and the quoted
  # `{op, meta, [a, b]}` when written inside `e(...)`.

  defp walk({:expr, ast}, names, fun), do: {:expr, walk(ast, names, fun)}

  # A bare atom that names a variable means its value.
  defp walk(atom, names, {_mode, replace}) when is_atom(atom),
    do: if(atom in names, do: {:expr, replace.(atom)}, else: atom)

  defp walk(list, names, fun) when is_list(list), do: Enum.map(list, &walk(&1, names, fun))

  defp walk({name, meta, context} = variable, names, {_mode, replace})
       when is_atom(name) and is_list(meta) and is_atom(context),
       do: if(name in names, do: replace.(name), else: variable)

  defp walk({op, meta, args}, names, fun) when is_atom(op) and is_list(meta) and is_list(args),
    do: {op, meta, construct(op, args, names, fun)}

  defp walk({call, meta, args}, names, fun) when is_list(meta) and is_list(args),
    do: {call, meta, walk(args, names, fun)}

  defp walk(tuple, names, fun) when is_tuple(tuple) and tuple_size(tuple) > 1 do
    [op | args] = Tuple.to_list(tuple)
    List.to_tuple([op | construct(op, args, names, fun)])
  end

  defp walk(literal, _names, _fun), do: literal

  defp construct(op, [name, set, body], names, fun) when op in @binders or op == :let_in,
    do: [name, walk(set, names, fun), walk(body, names -- [name], fun)]

  defp construct(:record, [pairs], names, fun), do: [walk_values(pairs, names, fun)]
  defp construct(:case_of, [clauses], names, fun), do: [walk_pairs(clauses, names, fun)]

  defp construct(:if, [condition, branches], names, fun),
    do: [walk(condition, names, fun), walk_values(branches, names, fun)]

  defp construct(op, [function | rest], names, {:outside, _} = fun) when op in @function_first do
    function = if plain_name(function) in names, do: function, else: walk(function, names, fun)
    [function | construct_rest(op, rest, names, fun)]
  end

  defp construct(:except_many, [function | rest], names, fun),
    do: [walk(function, names, fun) | construct_rest(:except_many, rest, names, fun)]

  defp construct(_op, args, names, fun), do: walk(args, names, fun)

  defp construct_rest(:except_many, [pairs], names, fun), do: [walk_pairs(pairs, names, fun)]
  defp construct_rest(_op, rest, names, fun), do: walk(rest, names, fun)

  # Field names and `do`/`else` are not values.
  defp walk_values(pairs, names, fun),
    do: Enum.map(pairs, fn {key, value} -> {key, walk(value, names, fun)} end)

  defp walk_pairs(pairs, names, fun),
    do: Enum.map(pairs, fn {a, b} -> {walk(a, names, fun), walk(b, names, fun)} end)

  defp plain_name({:expr, ast}), do: plain_name(ast)
  defp plain_name(name) when is_atom(name), do: name

  defp plain_name({name, meta, ctx}) when is_atom(name) and is_list(meta) and is_atom(ctx),
    do: name

  defp plain_name(_), do: nil
end
