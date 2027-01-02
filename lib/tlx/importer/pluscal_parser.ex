# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.PlusCalParser do
  @moduledoc """
  Parses PlusCal algorithms (C-syntax and P-syntax) embedded in `.tla` files
  into a structured map compatible with `TLX.Importer.Codegen`.
  """

  @doc """
  Parse a `.tla` file containing a PlusCal algorithm.

  Returns a map with `:module_name`, `:variables`, `:constants`, `:init`,
  `:actions`, `:invariants`, `:processes`, and `:next_actions`.
  """
  def parse(tla_string) do
    module_name = extract_module_name(tla_string)
    constants = extract_constants(tla_string)
    {algo_body, syntax} = extract_algorithm(tla_string)
    invariants = extract_invariants(tla_string)

    {variables, body} = parse_variables(algo_body)
    {processes, actions} = parse_body(body, syntax)

    init =
      Enum.map(variables, fn {name, default} ->
        if default, do: "#{name} = #{default}", else: nil
      end)
      |> Enum.reject(&is_nil/1)

    %{
      module_name: module_name,
      variables: Enum.map(variables, fn {name, _} -> name end),
      constants: constants,
      init: init,
      actions: actions,
      invariants: invariants,
      processes: processes,
      next_actions: []
    }
  end

  alias TLX.Importer.{Codegen, ExprParser}

  @doc """
  Convert parsed PlusCal into TLX DSL source code.

  Delegates to `TLX.Importer.Codegen.to_tlx/1`.
  """
  def to_tlx(parsed) do
    Codegen.to_tlx(parsed)
  end

  # --- Module-level extraction ---

  defp extract_module_name(tla_string) do
    case Regex.run(~r/-+ MODULE (\w+) -+/, tla_string) do
      [_, name] -> name
      _ -> nil
    end
  end

  defp extract_constants(tla_string) do
    case Regex.run(~r/^CONSTANTS (.+)$/m, tla_string) do
      [_, str] -> str |> String.split(",") |> Enum.map(&String.trim/1)
      _ -> []
    end
  end

  defp extract_invariants(tla_string) do
    # Invariants appear after END TRANSLATION, before ====
    case Regex.split(~r/\\?\*\s*END TRANSLATION/, tla_string) do
      [_, after_translation] -> parse_invariant_lines(after_translation)
      _ -> []
    end
  end

  defp parse_invariant_lines(text) do
    text
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.filter(&Regex.match?(~r/^\w+ == .+$/, &1))
    |> Enum.reject(&String.starts_with?(&1, "===="))
    |> Enum.flat_map(fn line ->
      case Regex.run(~r/^(\w+) == (.+)$/, line) do
        [_, name, expr] -> [%{name: name, expr: expr, ast: expression_ast(expr)}]
        _ -> []
      end
    end)
  end

  # --- Algorithm extraction ---

  defp extract_algorithm(tla_string) do
    case Regex.run(~r/\(\*\s*--algorithm\s+\w+\s*\{(.+?)\}\s*\*\)/s, tla_string) do
      [_, body] ->
        {String.trim(body), :c_syntax}

      _ ->
        case Regex.run(
               ~r/\(\*\s*--algorithm\s+\w+\s*\n(.+?)end algorithm;\s*\*\)/s,
               tla_string
             ) do
          [_, body] -> {String.trim(body), :p_syntax}
          _ -> raise "No PlusCal algorithm found in input"
        end
    end
  end

  # --- Variables parsing ---

  defp parse_variables(body) do
    case Regex.run(~r/^variables\s*\n(.*?);/s, body) do
      [full_match, vars_block] ->
        variables = parse_var_declarations(vars_block)
        rest = String.replace_leading(body, full_match, "") |> String.trim()
        {variables, rest}

      _ ->
        {[], body}
    end
  end

  defp parse_var_declarations(block) do
    block
    |> String.split(",")
    |> Enum.map(fn decl ->
      decl = String.trim(decl)

      case Regex.run(~r/^(\w+)\s*=\s*(.+)$/s, decl) do
        [_, name, default] -> {name, String.trim(default)}
        _ -> {decl, nil}
      end
    end)
    |> Enum.reject(fn {name, _} -> name == "" end)
  end

  # --- Body parsing (actions and processes) ---

  defp parse_body(body, syntax) do
    if String.contains?(body, "process") do
      {parse_processes(body, syntax), []}
    else
      actions = parse_action_block(strip_outer_braces(body, syntax), syntax)
      {[], actions}
    end
  end

  defp strip_outer_braces(body, :c_syntax) do
    body
    |> String.trim()
    |> String.replace_prefix("{", "")
    |> String.replace_suffix("}", "")
    |> String.trim()
  end

  defp strip_outer_braces(body, :p_syntax) do
    body
    |> String.trim()
    |> String.replace_prefix("begin", "")
    |> String.trim()
  end

  # --- Process parsing ---

  defp parse_processes(body, :c_syntax) do
    Regex.scan(
      ~r/process\s*\((\w+)\s*\\in\s*(\w+)\)\s*\{(.*?)\}/s,
      body
    )
    |> Enum.map(fn [_, name, set, proc_body] ->
      actions = parse_action_block(String.trim(proc_body), :c_syntax)

      %{
        name: name,
        set: set,
        actions: actions,
        variables: []
      }
    end)
  end

  defp parse_processes(body, :p_syntax) do
    Regex.scan(
      ~r/process\s+(\w+)\s*\\in\s*(\w+)\s*\nbegin\s*\n(.*?)end process;/s,
      body
    )
    |> Enum.map(fn [_, name, set, proc_body] ->
      actions = parse_action_block(String.trim(proc_body), :p_syntax)

      %{
        name: name,
        set: set,
        actions: actions,
        variables: []
      }
    end)
  end

  # --- Action block parsing ---

  defp parse_action_block(body, syntax) do
    # Split on labels (word followed by colon at start of line or after whitespace)
    parts =
      Regex.split(~r/(?:^|\n)\s*(\w+):(?:\s)/m, body, include_captures: true)
      |> Enum.reject(&(&1 == ""))

    parts
    |> extract_labeled_actions(syntax)
    |> Enum.reject(&loop?/1)
  end

  # The label that TLX puts on the loop around several actions is not an action.
  defp loop?(%{name: "main", body: body}), do: body =~ ~r/\Awhile\b/
  defp loop?(_action), do: false

  defp extract_labeled_actions(parts, syntax) do
    # Rebuild label+body pairs
    parts
    |> chunk_by_labels()
    |> Enum.map(fn {label, body} -> parse_single_action(label, body, syntax) end)
  end

  defp chunk_by_labels(parts) do
    parts
    |> Enum.reduce([], &chunk_label_part/2)
    |> Enum.reverse()
  end

  defp chunk_label_part(part, acc) do
    case Regex.run(~r/^\s*(\w+):\s*$/, part) do
      [_, label] ->
        [{label, ""} | acc]

      _ ->
        case acc do
          [{label, existing} | rest] -> [{label, existing <> part} | rest]
          [] -> acc
        end
    end
  end

  defp parse_single_action(label, body, syntax) do
    body = String.trim(body)

    {guard, rest} = extract_await(body)
    {transitions, branches} = extract_transitions_or_branches(rest, syntax)

    %{
      name: label,
      body: body,
      guard: guard,
      guard_ast: expression_ast(guard),
      transitions: transitions,
      branches: branches
    }
  end

  defp extract_await(body) do
    case Regex.run(~r/^await\s+(.+?);(.*)$/s, body) do
      [_, guard_expr, rest] ->
        {String.trim(guard_expr), String.trim(rest)}

      _ ->
        {nil, body}
    end
  end

  # Returns nil when the expression does not parse. Codegen then tries the text,
  # and writes a comment if that fails too.
  defp expression_ast(nil), do: nil

  defp expression_ast(text) do
    case ExprParser.parse(text) do
      {:ok, ast} -> strings_to_atoms(ast)
      {:error, _reason} -> nil
    end
  end

  # PlusCal output writes atoms as strings. A string that cannot be the name of a
  # TLA+ constant was not one of them.
  defp strings_to_atoms(ast) do
    Macro.prewalk(ast, fn
      text when is_binary(text) and text not in ["true", "false"] ->
        if text =~ ~r/\A[A-Za-z_]\w*\z/, do: String.to_atom(text), else: text

      node ->
        node
    end)
  end

  defp extract_transitions_or_branches(body, syntax) do
    if body =~ ~r/(?<!end )\beither\b/ do
      {[], parse_branches(body, syntax)}
    else
      {parse_assignments(body), []}
    end
  end

  defp parse_assignments(body) do
    Regex.scan(~r/(\w+)\s*:=\s*(.+?);/s, body)
    |> Enum.map(fn [_, var, expr] ->
      expr = String.trim(expr)
      %{variable: var, expr: expr, ast: expression_ast(expr)}
    end)
  end

  defp parse_branches(body, syntax) do
    body
    |> branch_bodies(syntax)
    |> Enum.with_index(1)
    |> Enum.map(fn {branch_body, index} ->
      {guard, rest} = branch_body |> String.trim() |> extract_await()

      # PlusCal has no names for branches.
      %{
        name: "branch_#{index}",
        guard: guard,
        guard_ast: expression_ast(guard),
        transitions: parse_assignments(rest)
      }
    end)
  end

  defp branch_bodies(body, :c_syntax) do
    case Regex.split(~r/\b(?:either|or)\s*\{/, body, parts: 2) do
      [_before, rest] ->
        # The text of an action ends with the `or {` of the next one, which is
        # never closed here.
        case take_block(rest, 0, "") do
          {branch, rest} -> [branch | branch_bodies(rest, :c_syntax)]
          :unclosed -> []
        end

      _ ->
        []
    end
  end

  defp branch_bodies(body, :p_syntax) do
    inner =
      case Regex.run(~r/(?<!end )\beither\b(.*?)end either;/s, body) do
        [_, inner] -> inner
        _ -> body
      end

    String.split(inner, ~r/\bor\b/)
  end

  # Reads up to the brace that closes the block. Set literals have braces too.
  defp take_block("", _depth, _acc), do: :unclosed
  defp take_block("}" <> rest, 0, acc), do: {acc, rest}
  defp take_block("}" <> rest, depth, acc), do: take_block(rest, depth - 1, acc <> "}")
  defp take_block("{" <> rest, depth, acc), do: take_block(rest, depth + 1, acc <> "{")

  defp take_block(<<char::utf8, rest::binary>>, depth, acc),
    do: take_block(rest, depth, acc <> <<char::utf8>>)
end
