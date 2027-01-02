# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Transformers.CheckNames do
  @moduledoc """
  Rejects names that TLA+ cannot hold, and process variables used as plain values
  outside their process (ADR-0018).

  TLA+ has one namespace for variables, constants, actions, invariants and
  properties. An atom is a constant there, so `:open` cannot be both a value and
  an action.

  This is a transformer because Spark only prints verifier errors as warnings.
  """
  use Spark.Dsl.Transformer

  alias Spark.Dsl.{Extension, Transformer}
  alias Spark.Error.DslError
  alias TLX.Emitter.Atoms
  alias TLX.Processes

  def transform(dsl_state) do
    processes = Transformer.get_entities(dsl_state, [:processes])

    problems =
      atom_clashes(dsl_state, processes) ++
        key_problems(dsl_state) ++
        if(processes == [], do: [], else: process_problems(dsl_state, processes))

    case problems do
      [] ->
        {:ok, dsl_state}

      _ ->
        {:error,
         DslError.exception(
           message: problems |> Enum.uniq() |> Enum.join("\n"),
           module: Transformer.get_persisted(dsl_state, :module)
         )}
    end
  end

  def before?(TLX.Transformers.TypeOK), do: true
  def before?(_), do: false

  defp atom_clashes(dsl_state, processes) do
    atoms =
      Atoms.used(dsl_state) ++
        (Atoms.declared(dsl_state) || []) ++ inherited_names(dsl_state)

    for {kind, entities} <- definitions(dsl_state, processes),
        %{name: name} <- entities,
        name in atoms do
      "#{inspect(name)} is the name of #{kind} and also a value. TLA+ has one " <>
        "namespace for both, so rename one of them."
    end
  end

  # `(count :> 1)` has the value of the variable `count` as its key (ADR-0022).
  defp key_problems(dsl_state) do
    keys = Atoms.keys(dsl_state) ++ refined_keys(dsl_state)

    taken =
      for {kind, names} <- [
            {"a variable", Atoms.variable_names(dsl_state)},
            {"a constant", Atoms.constant_names(dsl_state)}
          ],
          name <- names,
          name in keys do
        "#{inspect(name)} is the name of #{kind} and also a key of a map or a record. TLA+ " <>
          "has one namespace for both, so rename one of them."
      end

    repeated =
      for keys <- Atoms.records(dsl_state), key <- Enum.uniq(keys -- Enum.uniq(keys)) do
        "A record has the key #{inspect(key)} more than once."
      end

    taken ++ repeated
  end

  defp refined_keys(spec) do
    for %{module: module} <- Extension.get_entities(spec, [:refinements]),
        match?({:module, _}, Code.ensure_compiled(module)),
        key <- Atoms.keys(module) ++ refined_keys(module),
        do: key
  end

  # A refined spec that is not compiled yet cannot be checked here. SANY reports
  # the clash instead.
  defp inherited_names(dsl_state) do
    refinements = Transformer.get_entities(dsl_state, [:refinements])

    if Enum.all?(refinements, &match?({:module, _}, Code.ensure_compiled(&1.module))),
      do: Atoms.inherited_names(dsl_state),
      else: []
  end

  defp definitions(dsl_state, processes) do
    [
      {"an action", all_actions(dsl_state, processes)},
      {"an invariant", Transformer.get_entities(dsl_state, [:invariants])},
      {"a property", Transformer.get_entities(dsl_state, [:properties])}
    ]
  end

  defp all_actions(dsl_state, processes),
    do: Transformer.get_entities(dsl_state, [:actions]) ++ Enum.flat_map(processes, & &1.actions)

  # --- Processes ---

  defp process_problems(dsl_state, processes) do
    duplicates(dsl_state, processes) ++
      reserved_self(dsl_state, processes) ++ plain_uses(dsl_state, processes)
  end

  defp duplicates(dsl_state, processes) do
    names =
      Atoms.variable_names(dsl_state) ++
        Atoms.constant_names(dsl_state) ++
        Enum.map(all_actions(dsl_state, processes), & &1.name)

    for name <- Enum.uniq(names -- Enum.uniq(names)) do
      "#{inspect(name)} is declared more than once. Variables and actions of a process " <>
        "need names that the rest of the spec does not use."
    end
  end

  defp reserved_self(dsl_state, processes) do
    actions = Enum.flat_map(processes, & &1.actions)

    used? =
      :self in (Atoms.variable_names(dsl_state) ++
                  Atoms.constant_names(dsl_state) ++ Atoms.used(dsl_state)) or
        Enum.any?(actions, fn action ->
          Enum.any?(action.with_choices, &(&1.variable == :self)) or
            action |> expressions() |> Processes.binds?(:self)
        end)

    if used?,
      do: [
        "`self` is the member of the process that acts. It cannot name anything else. " <>
          "To use its value, write `e(self)`."
      ],
      else: []
  end

  defp plain_uses(dsl_state, processes) do
    top_level =
      for section <- [:invariants, :properties],
          entity <- Transformer.get_entities(dsl_state, [section]),
          do: {"#{inspect(entity.name)}", entity.expr}

    actions =
      for action <- Transformer.get_entities(dsl_state, [:actions]),
          do: {"#{inspect(action.name)}", expressions(action)}

    for process <- processes,
        names = Processes.variable_names(process),
        {where, expression} <- top_level ++ actions ++ other_actions(processes, process),
        name = Processes.plain_use(expression, names) do
      "#{where} uses #{inspect(name)}, which has one value for each member of process " <>
        "#{inspect(process.name)}. Read one of them: " <>
        "`forall(:p, #{set_hint(process.set)}, e(at(#{name}, p) ...))`."
    end
  end

  defp other_actions(processes, process) do
    for other <- processes, other.name != process.name, action <- other.actions do
      # Its own variables hide nothing here: names are unique across processes.
      {"#{inspect(action.name)}", expressions(action)}
    end
  end

  defp set_hint(set) when is_atom(set), do: inspect(set)
  defp set_hint(_set), do: "set"

  defp expressions(action) do
    transitions =
      action.transitions ++
        Enum.flat_map(action.branches, & &1.transitions) ++
        Enum.flat_map(action.with_choices, & &1.transitions)

    [action.guard | Enum.map(action.branches, & &1.guard)] ++
      Enum.map(action.with_choices, & &1.set) ++ Enum.map(transitions, & &1.expr)
  end
end
