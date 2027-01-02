# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Transformers.ClosedAtoms do
  @moduledoc """
  Enforces the `atoms` declaration (ADR-0016): when a spec has one, every atom it
  uses as a value must be listed there or declared with `constant`.

  This is a transformer rather than a verifier because Spark only prints verifier
  errors as warnings, and a misspelled atom has to stop compilation.
  """
  use Spark.Dsl.Transformer

  alias Spark.Dsl.Transformer
  alias Spark.Error.DslError
  alias TLX.Emitter.Atoms

  # Below this similarity, a suggestion is more likely to mislead than to help.
  @similar 0.8

  def transform(dsl_state) do
    case Atoms.declared(dsl_state) do
      nil -> {:ok, dsl_state}
      declared -> check(dsl_state, declared)
    end
  end

  defp check(dsl_state, declared) do
    case conflicts(dsl_state, declared) ++ unlisted(dsl_state, declared) do
      [] ->
        {:ok, dsl_state}

      problems ->
        {:error,
         DslError.exception(
           message: Enum.join(problems, "\n"),
           path: [:atoms],
           module: Transformer.get_persisted(dsl_state, :module)
         )}
    end
  end

  defp conflicts(dsl_state, declared) do
    for {kind, names} <- [
          {"constant", Atoms.constant_names(dsl_state)},
          {"variable", Atoms.variable_names(dsl_state)}
        ],
        name <- Enum.uniq(declared),
        name in names do
      "#{inspect(name)} is also declared as a #{kind}. Declare it once."
    end
  end

  defp unlisted(dsl_state, declared) do
    # `nil` is part of the language, so it needs no listing.
    allowed = [nil | declared ++ Atoms.inherited_names(dsl_state)]

    case Atoms.used(dsl_state) -- allowed do
      [] ->
        []

      missing ->
        listed = Enum.map_join(missing, ", ", &describe(&1, declared))
        ["Atoms used but not listed in `atoms`: #{listed}. Fix the name or add it to the list."]
    end
  end

  defp describe(atom, declared) do
    closest = Enum.max_by(declared, &similarity(&1, atom), fn -> nil end)

    if closest && similarity(closest, atom) >= @similar do
      "#{inspect(atom)} (did you mean #{inspect(closest)}?)"
    else
      inspect(atom)
    end
  end

  defp similarity(a, b), do: String.jaro_distance(Atom.to_string(a), Atom.to_string(b))
end
