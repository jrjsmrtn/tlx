# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.PlusCalAction do
  @moduledoc """
  Reads the statements of one step of a PlusCal algorithm.

  A TLX action is a guard and a set of assignments that happen together. A step that
  says more than that, such as one with an `if`, is refused as a whole: part of it
  would mean something else.
  """

  alias TLX.Importer.{ExprParser, Text}

  @doc """
  Returns `{:ok, action, unread}`, where `unread` lists the statements without an
  effect on the variables (`print` and `assert`), or `:error`.
  """
  def read(name, body, syntax) do
    with {:ok, body} <- own_text(body, syntax),
         {guard, rest} = await(body),
         {picks, rest, ""} <- choices(rest, syntax),
         {:ok, transitions, branches, unread} <- effects(rest, syntax) do
      action = %{
        name: name,
        picks: picks,
        body: body,
        guard: guard,
        guard_ast: expression_ast(guard),
        transitions: transitions,
        branches: branches
      }

      {:ok, action, unread}
    else
      _ -> :error
    end
  end

  @doc "Parses an expression. Returns `nil` when it cannot be read."
  def expression_ast(nil), do: nil

  def expression_ast(text) do
    case ExprParser.parse(text) do
      {:ok, ast} -> ast
      {:error, _reason} -> nil
    end
  end

  @doc """
  Returns the text up to the end of the C-syntax block that is already open, and the
  rest, or `:unclosed`.
  """
  def block(text) do
    # A bracket that closes nothing ends the block.
    case Text.cut(text, "}") do
      nil -> :unclosed
      {block, rest} -> {block, rest}
    end
  end

  # The text of a label can end with what closes the blocks around it, and with the
  # start of the next alternative.
  defp own_text(body, :c_syntax) do
    case block(body) do
      :unclosed ->
        {:ok, String.trim(body)}

      {own, rest} ->
        if rest =~ ~r/\A(\s|[{};]|or\b)*\z/, do: {:ok, String.trim(own)}, else: :error
    end
  end

  defp own_text(body, :p_syntax) do
    opened = length(Regex.scan(~r/(?<!end )\beither\b/, body))
    closed = length(Regex.scan(~r/\bend either;/, body))

    body =
      if opened == closed,
        do: body,
        else: Regex.replace(~r/\bend either;\s*(end while;)?\s*\z/, body, "")

    {:ok, body |> String.replace(~r/(\bor|\bend while;)\s*\z/, "") |> String.trim()}
  end

  defp await(body) do
    with [_, text] <- Regex.run(~r/\A(?:await|when)\s+(.+)\z/s, body),
         {guard, rest} <- Text.cut(text, ";") do
      case rest |> String.trim() |> await() do
        {nil, rest} -> {String.trim(guard), rest}
        {more, rest} -> {"(#{String.trim(guard)}) /\\ (#{more})", rest}
      end
    else
      _ -> {nil, body}
    end
  end

  # Returns the choices of `with`, the text inside it, and the text after it.
  defp choices(body, :c_syntax) do
    with [_, text] <- Regex.run(~r/\Awith\s*\((.*)\z/s, body),
         {choices, rest} <- Text.cut(text, ")"),
         [_, rest] <- Regex.run(~r/\A\s*\{(.*)\z/s, rest),
         {inner, rest} <- block(rest) do
      inner_choices(choices, inner, rest, :c_syntax)
    else
      _ -> {[], body, ""}
    end
  end

  defp choices(body, :p_syntax) do
    case Regex.run(~r/\Awith\s+(.*?)\s+do\b(.*)\bend with;(.*)\z/s, body) do
      [_, choices, inner, rest] -> inner_choices(choices, inner, rest, :p_syntax)
      _ -> {[], body, ""}
    end
  end

  defp inner_choices(choices, inner, rest, syntax) do
    outer = choices |> Text.split(",") |> Enum.map(&choice/1)
    {more, inner, after_inner} = inner |> String.trim() |> choices(syntax)
    rest = String.replace(rest <> after_inner, ~r/\A[\s;]*/, "")
    if nil in outer, do: :error, else: {outer ++ more, inner, rest}
  end

  defp choice(text) do
    case Regex.run(~r/\A(\w+)\s*(=|\\in\b)\s*(.+)\z/s, text) do
      [_, name, "\\in", set] ->
        %{name: name, expr: set, ast: expression_ast(set)}

      # `with x = e` is the choice from a set with one member.
      [_, name, "=", value] ->
        %{name: name, expr: "{#{value}}", ast: expression_ast("{#{value}}")}

      _ ->
        nil
    end
  end

  # --- Assignments and branches ---

  defp effects("either" <> _ = text, syntax) do
    with {:ok, bodies} <- alternatives(text, syntax),
         branches = bodies |> Enum.with_index(1) |> Enum.map(&branch/1),
         false <- :error in branches do
      {:ok, [], Enum.map(branches, &elem(&1, 0)), Enum.flat_map(branches, &elem(&1, 1))}
    else
      _ -> :error
    end
  end

  defp effects(text, _syntax) do
    with {:ok, transitions, unread} <- assignments(text), do: {:ok, transitions, [], unread}
  end

  # PlusCal has no names for branches.
  defp branch({body, index}) do
    {guard, rest} = body |> String.trim() |> await()

    with {:ok, transitions, unread} <- assignments(rest) do
      {%{
         name: "branch_#{index}",
         guard: guard,
         guard_ast: expression_ast(guard),
         transitions: transitions
       }, unread}
    end
  end

  defp alternatives(text, :c_syntax) do
    with [_, rest] <- Regex.run(~r/\A(?:either|or)\s*\{(.*)\z/s, text),
         {body, rest} <- block(rest) do
      rest |> String.replace(~r/\A[\s;]*/, "") |> more_alternatives(body)
    else
      _ -> :error
    end
  end

  defp alternatives(text, :p_syntax) do
    case Regex.run(~r/\Aeither\b(.*)\bend either;\s*\z/s, text) do
      [_, inner] ->
        if inner =~ ~r/\beither\b/, do: :error, else: {:ok, String.split(inner, ~r/\bor\b/)}

      _ ->
        :error
    end
  end

  defp more_alternatives("", body), do: {:ok, [body]}

  defp more_alternatives(rest, body),
    do: with({:ok, bodies} <- alternatives(rest, :c_syntax), do: {:ok, [body | bodies]})

  # PlusCal runs statements one after the other. That is the same as TLX, where they
  # happen together, when none reads or sets what an earlier one has set.
  defp assignments(text) do
    text
    |> Text.split(";")
    |> Enum.reject(&(&1 in ["", "skip"]))
    |> Enum.reduce_while({:ok, [], []}, fn statement, {:ok, done, unread} ->
      set = Enum.map(done, & &1.variable)

      cond do
        statement =~ ~r/\A(print|assert)\b/ -> {:cont, {:ok, done, unread ++ [statement]}}
        uses_any?(statement, set) -> {:halt, :error}
        new = assignment(statement) -> {:cont, {:ok, done ++ new, unread}}
        true -> {:halt, :error}
      end
    end)
  end

  defp uses_any?(statement, names) do
    words = Regex.scan(~r/\w+/, String.replace(statement, ~r/"[^"]*"/, ""))
    Enum.any?(words, fn [word] -> word in names end)
  end

  # `a := 1 || b := 2` sets both together.
  defp assignment(statement) do
    parts = statement |> Text.split("||") |> Enum.map(&part/1)
    names = for %{variable: name} <- parts, do: name
    if nil in parts or names != Enum.uniq(names), do: nil, else: parts
  end

  defp part(text) do
    with {target, value} <- Text.cut(text, ":=") do
      value = String.trim(value)

      case Regex.run(~r/\A(\w+)\s*(?:\[(.*)\])?\z/s, String.trim(target)) do
        [_, name] -> %{variable: name, expr: value, ast: expression_ast(value)}
        [_, name, index] -> update(name, expression_ast(index), expression_ast(value), text)
        _ -> nil
      end
    end
  end

  # `f[x] := v`
  defp update(_name, index, value, _text) when is_nil(index) or is_nil(value), do: nil

  defp update(name, index, value, text) do
    function = {String.to_atom(name), [], nil}
    %{variable: name, expr: text, ast: {:except, [], [function, index, value]}}
  end
end
