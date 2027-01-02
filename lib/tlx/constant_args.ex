# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.ConstantArgs do
  @moduledoc false
  # Parses the `--constant` and `--model-values` options of the Mix tasks.

  @doc "Parses `name=value` strings. Integers and booleans are cast; the rest stay strings."
  def scalars(values) do
    Map.new(values, fn string ->
      case String.split(string, "=", parts: 2) do
        [key, value] ->
          {String.to_atom(String.trim(key)), cast(String.trim(value))}

        _ ->
          Mix.raise("Expected --constant 'name=value', got: #{inspect(string)}")
      end
    end)
  end

  @doc "Parses `name=v1,v2` strings into lists of strings."
  def model_values(values) do
    Map.new(values, fn string ->
      case String.split(string, "=", parts: 2) do
        [key, list] ->
          {String.to_atom(String.trim(key)),
           list |> String.split(",") |> Enum.map(&String.trim/1)}

        _ ->
          Mix.raise("Expected --model-values 'name=v1,v2', got: #{inspect(string)}")
      end
    end)
  end

  @doc "Turns the parsed options into the `:constants` option of `TLX.Simulator`."
  def for_simulator(opts) do
    scalars = opts |> Keyword.get_values(:constant) |> scalars()
    sets = opts |> Keyword.get_values(:model_values) |> model_values()

    Map.merge(
      Map.new(scalars, fn {name, value} -> {name, to_term(value)} end),
      Map.new(sets, fn {name, list} -> {name, MapSet.new(list, &(&1 |> cast() |> to_term()))} end)
    )
  end

  defp cast("true"), do: true
  defp cast("false"), do: false

  defp cast(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> value
    end
  end

  defp to_term(value) when is_binary(value), do: String.to_atom(value)
  defp to_term(value), do: value
end
