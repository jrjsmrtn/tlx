# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Transformers.BoundNames do
  @moduledoc """
  Rejects a bound name that is already taken, as in `forall(:n, ...)` next to a
  variable `:n`. In TLA+, one name cannot hide another.

  Like SANY, it looks at what the TLA+ file defines above the expression. An action
  may bind the name of an action that comes later, or its own.

  This is a transformer because Spark only prints verifier errors as warnings.
  """
  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer
  alias Spark.Error.DslError
  alias TLX.Emitter.Atoms

  # Constructs that bind a name: {op, name, set or value, body}
  @binders [:forall, :exists, :choose, :filter, :set_map, :fn_of, :let_in] ++
             [:seq_select, :select_seq]

  def after?(TLX.Transformers.CheckNames), do: true
  def after?(_), do: false

  def before?(TLX.Transformers.TypeOK), do: true
  def before?(_), do: false

  def transform(dsl_state) do
    case dsl_state |> problems() |> Enum.uniq() do
      [] ->
        {:ok, dsl_state}

      problems ->
        {:error,
         DslError.exception(
           message: Enum.join(problems, "\n"),
           module: Transformer.get_persisted(dsl_state, :module)
         )}
    end
  end

  defp problems(dsl_state) do
    entities = &Transformer.get_entities(dsl_state, [&1])
    actions = entities.(:actions) ++ Enum.flat_map(entities.(:processes), & &1.actions)

    # In the order of the TLA+ file
    definitions =
      Enum.map(entities.(:initial), &{:Init, "", "the constraints of `initial`", [{&1.expr, []}]}) ++
        Enum.map(actions, &{&1.name, "an action", "action #{inspect(&1.name)}", scopes(&1)}) ++
        [{:Next, "", "", []}, {:Spec, "", "", []}] ++
        Enum.map(
          entities.(:refinements),
          &{nil, "", "the mapping of #{inspect(&1.module)}",
           for(m <- &1.mappings, do: {m.expr, []})}
        ) ++
        Enum.map(entities.(:invariants), &definition(&1, "an invariant")) ++
        Enum.map(entities.(:properties), &definition(&1, "a property"))

    {problems, _taken} =
      Enum.flat_map_reduce(definitions, declared(dsl_state), fn definition, taken ->
        {name, kind, where, scopes} = definition
        found = for {expr, outer} <- scopes, problem <- clashes(expr, outer, taken), do: problem
        kind = if kind == "", do: "a definition that TLX writes", else: kind
        {Enum.map(found, &message(&1, where)), Map.put_new(taken, name, kind)}
      end)

    problems
  end

  defp definition(%{name: name, expr: expr}, kind),
    do: {name, kind, "#{String.replace(kind, ~r/^an? /, "")} #{inspect(name)}", [{expr, []}]}

  # Later entries win: an atom with the name of a constant is that constant.
  defp declared(dsl_state) do
    atoms = Atoms.used(dsl_state) ++ (Atoms.declared(dsl_state) || [])

    Map.new(
      [vars: "a definition that TLX writes"] ++
        Enum.map(atoms, &{&1, "a value"}) ++
        Enum.map(Atoms.constant_names(dsl_state), &{&1, "a constant"}) ++
        Enum.map(Atoms.variable_names(dsl_state), &{&1, "a variable"})
    )
  end

  # {expression, names bound around it}
  defp scopes(action) do
    plain =
      [action.guard | Enum.map(action.branches, & &1.guard)] ++
        Enum.map(Enum.flat_map(action.branches, & &1.transitions), & &1.expr)

    # The picks of an action are nested, and all its assignments are inside them.
    picks = action.with_choices
    names = Enum.map(picks, & &1.variable)
    inside = action.transitions ++ Enum.flat_map(picks, & &1.transitions)

    sets =
      for {pick, i} <- Enum.with_index(picks),
          do: {{:exists, pick.variable, pick.set, true}, Enum.take(names, i)}

    Enum.map(plain, &{&1, []}) ++ sets ++ Enum.map(inside, &{&1.expr, names})
  end

  # Returns {name, what has the name}.
  defp clashes({op, name, set, body}, outer, taken) when op in @binders,
    do: bound(name, set, body, outer, taken)

  defp clashes({op, meta, [name, set, body]}, outer, taken)
       when op in @binders and is_list(meta) and is_atom(name),
       do: bound(name, set, body, outer, taken)

  defp clashes(term, outer, taken) when is_tuple(term),
    do: term |> Tuple.to_list() |> clashes(outer, taken)

  defp clashes(terms, outer, taken) when is_list(terms),
    do: Enum.flat_map(terms, &clashes(&1, outer, taken))

  defp clashes(_term, _outer, _taken), do: []

  # The name is not bound in the set.
  defp bound(name, set, body, outer, taken) do
    own =
      cond do
        name in outer -> [{name, "a name bound around it"}]
        kind = taken[name] -> [{name, kind}]
        true -> []
      end

    own ++ clashes(set, outer, taken) ++ clashes(body, [name | outer], taken)
  end

  defp message({name, kind}, where) do
    "#{where} binds #{inspect(name)}, which is also #{kind}. In TLA+, one name cannot hide " <>
      "another, so rename the bound one."
  end
end
