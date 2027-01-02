# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.TlaAction do
  @moduledoc """
  Reads the definition of a TLA+ action.

  A list of `/\\` or `\\/` is laid out in columns, and the columns say which list an
  item belongs to. So these functions take the text with its spaces.
  """

  alias TLX.Importer.{ExprParser, Text}

  @doc """
  Returns `{:ok, action}`, or `:error` for an action that TLX cannot hold. Part of an
  action would mean something else, so none of it is returned.
  """
  def read(name, layout) do
    with {:ok, parts} <- layout |> items("/\\") |> sort_parts(),
         {:ok, body} <- body(parts) do
      guards = for {:guard, text} <- parts, do: text

      {:ok,
       Map.merge(
         %{
           name: name,
           guard: join(guards),
           guard_ast: guard_ast(guards),
           branches: [],
           picks: []
         },
         body
       )}
    end
  end

  @doc "Returns the items of a `/\\` list, each on one line."
  def conjuncts(layout) do
    layout |> items("/\\") |> Enum.map(&one_line/1) |> Enum.flat_map(&split_line/1)
  end

  @doc "Returns an expression on one line, with brackets around the items of a list."
  def expression(layout) do
    case items(layout, "/\\") do
      [item] -> one_line(item)
      items -> Enum.map_join(items, " /\\ ", &"(#{one_line(&1)})")
    end
  end

  @doc "Returns the items of a `\\/` list, each on one line."
  def disjuncts(layout), do: layout |> items("\\/") |> Enum.map(&one_line/1)

  @doc """
  Returns the fairness of each action, from the definitions of a module, and the
  fairness conditions that are about something else.
  """
  def fairness(operators) do
    conditions =
      for {name, body, layout} <- operators, body =~ ~r/\b[WS]F_/ do
        for text <- conjuncts(layout), text =~ ~r/\b[WS]F_/, do: {name, text}
      end

    Enum.reduce(List.flatten(conditions), {%{}, []}, fn {name, text}, {known, unread} ->
      case Regex.run(~r/\A([WS])F_vars\((\w+)\)\z/, text) do
        [_, kind, action] when action != "Next" ->
          {Map.put(known, action, if(kind == "W", do: :weak, else: :strong)), unread}

        _ ->
          {known, unread ++ [{"fairness in #{name}", text}]}
      end
    end)
  end

  # --- The body ---

  defp body(parts) do
    choices = Enum.filter(parts, fn {kind, _} -> kind in [:branches, :picks] end)
    with {:ok, transitions} <- transitions(parts, []), do: choice(choices, transitions)
  end

  defp choice([], transitions), do: {:ok, %{transitions: transitions}}
  defp choice([{:branches, layout}], transitions), do: branches(transitions, layout)
  defp choice([{:picks, layout}], transitions), do: picks(transitions, layout)
  defp choice(_several, _transitions), do: :error

  # Two values for one variable can never both hold, or mean a choice that was not
  # understood.
  defp transitions(parts, shared) do
    transitions = shared ++ for({:next, transition} <- parts, do: transition)
    names = Enum.map(transitions, & &1.variable)
    if names == Enum.uniq(names), do: {:ok, transitions}, else: :error
  end

  defp branches(shared, layout) do
    branches =
      for {text, index} <- layout |> items("\\/") |> Enum.with_index(1),
          do: branch(text, index, shared)

    if :error in branches, do: :error, else: {:ok, %{transitions: shared, branches: branches}}
  end

  # TLA+ has no names for branches.
  defp branch(text, index, shared) do
    with {:ok, parts} <- text |> items("/\\") |> sort_parts(),
         true <- Enum.all?(parts, fn {kind, _} -> kind in [:guard, :next] end),
         {:ok, transitions} <- transitions(parts, shared) do
      guards = for {:guard, text} <- parts, do: text

      %{
        name: "branch_#{index}",
        guard: join(guards),
        guard_ast: guard_ast(guards),
        transitions: transitions -- shared
      }
    else
      _ -> :error
    end
  end

  defp picks(shared, layout) do
    with {:ok, picks, rest} <- quantifiers(layout, []),
         {:ok, parts} <- rest |> items("/\\") |> sort_parts(),
         true <- Enum.all?(parts, &match?({:next, _}, &1)),
         {:ok, transitions} <- transitions(parts, shared) do
      {:ok, %{transitions: transitions, picks: picks}}
    else
      _ -> :error
    end
  end

  # `\E v \in S : \E w \in T : ...`
  defp quantifiers(layout, picks) do
    with [header, name, rest] <- Regex.run(~r/\A\s*\\E\s+(\w+)\s*\\in\b(.*)\z/s, layout),
         {set, body} <- Text.cut(rest, ":"),
         ast when ast != nil <- expression_ast(one_line(set)) do
      length = String.length(header) - String.length(body)
      # Spaces in place of what was read keep the columns.
      blank = header |> String.slice(0, length) |> String.replace(~r/[^\n]/, " ")
      picks = picks ++ [%{name: name, expr: one_line(set), ast: ast}]
      quantifiers(blank <> body, picks)
    else
      nil when picks != [] -> {:ok, picks, layout}
      _ -> :error
    end
  end

  # --- The items of an action ---

  defp sort_parts(items) do
    parts =
      items |> Enum.flat_map(&inline/1) |> Enum.map(&sort_part/1) |> Enum.reject(&(&1 == :skip))

    if :error in parts, do: :error, else: {:ok, parts}
  end

  # `x = 1 /\ x' = 2` on one line
  defp inline(item) do
    text = one_line(item)

    if primed?(text), do: with([_] <- split_line(text), do: [item]), else: [item]
  end

  # Other operators can hold the `/\\` of their operands.
  defp split_line(text) do
    if text =~ ~r/\\\/|\\[AE]\b|=>|\b(IF|LET|CASE|CHOOSE)\b/,
      do: [text],
      else: Text.split(text, "/\\")
  end

  defp sort_part(item) do
    text = one_line(item)

    cond do
      text =~ ~r/\AUNCHANGED\b/ -> :skip
      not primed?(text) -> {:guard, text}
      text =~ ~r/\A\\\// -> {:branches, item}
      text =~ ~r/\A\\E\b/ -> {:picks, item}
      true -> next(text)
    end
  end

  defp next(text) do
    case Regex.run(~r/\A(\w+)'\s*=\s*(.+)\z/, text) do
      [_, variable, value] ->
        # The next value of another variable is not something TLX can read.
        if primed?(value),
          do: :error,
          else: {:next, %{variable: variable, expr: value, ast: expression_ast(value)}}

      _ ->
        :error
    end
  end

  defp primed?(text), do: text |> String.replace(~r/"[^"]*"/, "") |> String.contains?("'")

  # --- Lists ---

  # The items of a list whose first bullet is `bullet`. Each keeps its columns. Text
  # that does not start with the bullet is one item.
  defp items(layout, bullet) do
    lines = String.split(layout, "\n")
    lines = Enum.drop_while(lines, &(String.trim(&1) == ""))

    case lines do
      [first | _] ->
        column = column(first)
        bullets? = String.starts_with?(String.trim(first), bullet)
        if bullets?, do: split_items(lines, bullet, column), else: [Enum.join(lines, "\n")]

      [] ->
        []
    end
  end

  defp split_items(lines, bullet, column) do
    lines
    |> Enum.reduce([], fn line, items ->
      if column(line) == column and String.starts_with?(String.trim(line), bullet),
        do: [[String.replace(line, bullet, "  ", global: false)] | items],
        else: List.update_at(items, 0, &[line | &1])
    end)
    |> Enum.reverse()
    |> Enum.map(fn lines -> lines |> Enum.reverse() |> Enum.join("\n") end)
  end

  defp column(line), do: String.length(line) - String.length(String.trim_leading(line))

  defp one_line(text), do: text |> String.split() |> Enum.join(" ")

  # --- Expressions ---

  defp join([]), do: nil
  defp join(guards), do: Enum.join(guards, " and ")

  defp guard_ast([]), do: nil

  defp guard_ast(guards) do
    asts = Enum.map(guards, &expression_ast/1)
    if nil not in asts, do: Enum.reduce(asts, &{:and, [], [&2, &1]})
  end

  defp expression_ast(text) do
    case ExprParser.parse(text) do
      {:ok, ast} -> ast
      {:error, _reason} -> nil
    end
  end
end
