# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.Text do
  @moduledoc "Cuts TLA+ and PlusCal text at a separator, leaving brackets and strings whole."

  @doc """
  Returns the text before and after the first `separator` that is outside brackets
  and strings, or `nil`.
  """
  def cut(text, separator), do: cut(text, separator, 0, 0, text)

  @doc "Splits at every such separator. The parts are trimmed."
  def split(text, separator) do
    case cut(text, separator) do
      {before, rest} -> [String.trim(before) | split(rest, separator)]
      nil -> [String.trim(text)]
    end
  end

  defp cut("", _separator, _depth, _at, _text), do: nil

  defp cut(rest, separator, depth, at, text) do
    if depth == 0 and String.starts_with?(rest, separator) do
      length = byte_size(separator)
      {binary_part(text, 0, at), binary_part(rest, length, byte_size(rest) - length)}
    else
      {size, change} = token(rest)
      next = binary_part(rest, size, byte_size(rest) - size)
      cut(next, separator, depth + change, at + size, text)
    end
  end

  # The size of the next token, and what it does to the depth
  defp token("\"" <> rest) do
    case :binary.match(rest, "\"") do
      {at, 1} -> {at + 2, 0}
      :nomatch -> {1, 0}
    end
  end

  defp token("<<" <> _), do: {2, 1}
  defp token(">>" <> _), do: {2, -1}
  defp token(<<char, _::binary>>) when char in ~c"([{", do: {1, 1}
  defp token(<<char, _::binary>>) when char in ~c")]}", do: {1, -1}
  defp token(<<char::utf8, _::binary>>), do: {byte_size(<<char::utf8>>), 0}
end
