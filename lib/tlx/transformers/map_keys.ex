# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Transformers.MapKeys do
  @moduledoc """
  Rejects a default map that mixes kinds of keys, such as `%{1 => 0, "k" => 0}`. TLC
  cannot compare such keys. Atom keys are the field names of a record, so they cannot
  be mixed with others either.

  This is a transformer because Spark only prints verifier errors as warnings.
  """
  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer
  alias Spark.Error.DslError

  def transform(dsl_state) do
    processes = Transformer.get_entities(dsl_state, [:processes])

    variables =
      Transformer.get_entities(dsl_state, [:variables]) ++
        Enum.flat_map(processes, & &1.variables)

    case Enum.filter(variables, &(&1.has_default? and mixed?(&1.default))) do
      [] ->
        {:ok, dsl_state}

      [variable | _] ->
        {:error,
         DslError.exception(
           message:
             "The default of #{inspect(variable.name)} has a map that mixes kinds of keys. " <>
               "Use only atoms, only integers or only strings: TLC cannot compare the others.",
           path: [:variables, variable.name],
           module: Transformer.get_persisted(dsl_state, :module)
         )}
    end
  end

  defp mixed?(%MapSet{} = set), do: Enum.any?(set, &mixed?/1)
  defp mixed?(list) when is_list(list), do: Enum.any?(list, &mixed?/1)

  defp mixed?(%{} = map) do
    kinds = map |> Map.keys() |> Enum.uniq_by(&kind/1)
    length(kinds) > 1 or Enum.any?(Map.to_list(map), fn {k, v} -> mixed?(k) or mixed?(v) end)
  end

  defp mixed?(_value), do: false

  defp kind(key) when is_boolean(key), do: :boolean
  defp kind(key) when is_atom(key), do: :atom
  defp kind(key) when is_integer(key), do: :integer
  defp kind(key) when is_binary(key), do: :string
  defp kind(key) when is_list(key), do: :list
  defp kind(_key), do: :other
end
