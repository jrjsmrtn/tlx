# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Verifiers.InitialValue do
  @moduledoc """
  Spark verifier that warns when a variable has no initial value. TLC cannot
  start from such a spec.

  It also catches `variable :queue, []`: Spark takes the `[]` for an empty list
  of options, so the variable gets no default.
  """
  use Spark.Dsl.Verifier

  alias Spark.Dsl.Verifier, as: V

  def verify(dsl_state) do
    processes = V.get_entities(dsl_state, [:processes])

    variables =
      V.get_entities(dsl_state, [:variables]) ++ Enum.flat_map(processes, & &1.variables)

    constraints = dsl_state |> V.get_entities([:initial]) |> Enum.map(& &1.expr)

    warnings =
      for variable <- variables,
          not variable.has_default?,
          not mentioned?(constraints, variable.name) do
        "Variable #{inspect(variable.name)} has no initial value, so TLC cannot start. " <>
          "Give it a default or an `initial` constraint. For an empty list, write " <>
          "`variable #{inspect(variable.name)}, default: []`."
      end

    if warnings == [], do: :ok, else: {:warn, warnings}
  end

  defp mentioned?(term, name) when is_list(term), do: Enum.any?(term, &mentioned?(&1, name))
  defp mentioned?(name, name), do: true
  defp mentioned?(term, name) when is_tuple(term), do: mentioned?(Tuple.to_list(term), name)
  defp mentioned?(_term, _name), do: false
end
