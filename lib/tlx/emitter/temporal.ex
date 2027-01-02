# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.Temporal do
  @moduledoc "Writes temporal properties in TLA+, for the TLA+ and PlusCal emitters."

  alias TLX.Emitter.Format

  @symbols Format.tla_symbols()

  @doc "Returns the definition of a property. Raises for one that TLA+ cannot express."
  def definition(property, module) do
    reject_until!(property, module)
    "#{Atom.to_string(property.name)} == #{format(property.expr)}"
  end

  @doc """
  True when a property says that something must happen, as `eventually` and
  `leads_to` do. Such a property can depend on fairness. The others cannot.
  """
  def liveness?(property), do: find(property.expr, [:eventually, :leads_to]) != nil

  # TLA+ has no until operators, so SANY and TLC reject the whole module.
  defp reject_until!(property, module) do
    if operator = find(property.expr, [:until, :weak_until]) do
      raise ArgumentError,
            "property #{inspect(property.name)} in #{inspect(module)} uses #{operator}/2, " <>
              "which cannot be written in TLA+: the language has no until operator. " <>
              "Use leads_to/2 or an invariant, or track the condition in a variable " <>
              "and check that."
    end
  end

  defp find(term, operators) when is_tuple(term) and tuple_size(term) > 0 do
    if elem(term, 0) in operators,
      do: elem(term, 0),
      else: term |> Tuple.to_list() |> find(operators)
  end

  defp find(term, operators) when is_list(term), do: Enum.find_value(term, &find(&1, operators))
  defp find(_term, _operators), do: nil

  defp format({:always, inner}), do: "[](#{format(inner)})"
  defp format({:eventually, inner}), do: "<>(#{format(inner)})"
  defp format({:leads_to, p, q}), do: "(#{format(p)}) ~> (#{format(q)})"
  defp format({:expr, ast}), do: Format.format_ast(ast, @symbols)
  defp format(other), do: Format.format_expr(other, @symbols)
end
