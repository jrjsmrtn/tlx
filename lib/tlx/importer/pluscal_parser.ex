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
  `:initial`, `:actions`, `:invariants`, `:properties`, `:processes` and
  `:not_imported`.

  It reads the form that TLX writes, with a macro for each action, and the form of
  TLX 0.5.10 and earlier, with a label for each action.
  """
  def parse(tla_string) do
    {algo_body, syntax} = extract_algorithm(tla_string)
    {declarations, body} = parse_variables(algo_body)
    {macros, body} = extract_macros(body, syntax)
    {processes, actions, unread} = parse_body(body, macros, syntax)

    {properties, invariants} =
      tla_string |> extract_definitions() |> Enum.split_with(&temporal?/1)

    %{
      module_name: extract_module_name(tla_string),
      variables: Enum.map(declarations, & &1.name),
      constants: extract_constants(tla_string),
      init:
        for(
          %{name: name, default: text} when is_binary(text) <- declarations,
          do: "#{name} = #{text}"
        ),
      initial: for(%{name: name, set: text} <- declarations, do: initial(name, text)),
      actions: actions,
      invariants: invariants,
      properties: properties,
      processes: processes,
      not_imported: unread,
      next_actions: []
    }
  end

  defp initial(name, set) do
    text = "#{name} \\in #{set}"
    %{expr: text, ast: expression_ast(text)}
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

  defp extract_definitions(tla_string) do
    # Invariants and properties appear after END TRANSLATION, before ====
    case Regex.split(~r/\\?\*\s*END TRANSLATION/, tla_string) do
      [_, after_translation] -> parse_definition_lines(after_translation)
      _ -> []
    end
  end

  defp parse_definition_lines(text) do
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

  defp temporal?(%{ast: ast}) do
    {_, found} =
      Macro.prewalk(ast, false, fn
        {op, _, args} = node, _ when op in [:always, :eventually, :leads_to] and is_list(args) ->
          {node, true}

        node, found ->
          {node, found}
      end)

    found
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

  # Also reads the variables of a process
  defp parse_variables(body) do
    case Regex.run(~r/\A\s*variables?\s(.*?);(.*)\z/s, body) do
      [_, declarations, rest] -> {parse_declarations(declarations), String.trim(rest)}
      _ -> {[], body}
    end
  end

  defp parse_declarations(text) do
    for declaration <- split_at_commas(text), declaration != "" do
      case Regex.run(~r/\A(\w+)\s*(=|\\in\b)\s*(.+)\z/s, declaration) do
        [_, name, "=", default] -> %{name: name, default: default}
        [_, name, "\\in", set] -> %{name: name, default: nil, set: set}
        _ -> %{name: declaration, default: nil}
      end
    end
  end

  # Leaves alone the commas inside brackets, as in `s = {1, 2}`
  defp split_at_commas(text) do
    ~r/<<|>>|[(\[{]|[)\]}]|,|[^,()\[\]{}<>]+|[<>]/s
    |> Regex.scan(text)
    |> Enum.reduce({0, [""]}, fn [token], {depth, [current | done]} ->
      cond do
        token == "," and depth == 0 -> {0, ["", current | done]}
        token in ["<<", "(", "[", "{"] -> {depth + 1, [current <> token | done]}
        token in [">>", ")", "]", "}"] -> {depth - 1, [current <> token | done]}
        true -> {depth, [current <> token | done]}
      end
    end)
    |> elem(1)
    |> Enum.reverse()
    |> Enum.map(&String.trim/1)
  end

  # --- Macros ---

  # Returns the macros, and the text without them.
  defp extract_macros(body, syntax) do
    opening = if syntax == :c_syntax, do: "\\{", else: "begin\\b"

    case Regex.run(~r/\bmacro\s+(\w+)\s*\(\s*\)\s*#{opening}/, body, return: :index) do
      [{start, length}, {name_start, name_length}] ->
        name = binary_part(body, name_start, name_length)
        before = binary_part(body, 0, start)
        {macro, rest} = body |> drop_bytes(start + length) |> take_body(syntax, "end macro;")
        {macros, rest} = extract_macros(before <> rest, syntax)
        {[{name, macro} | macros], rest}

      _ ->
        {[], body}
    end
  end

  defp drop_bytes(text, count), do: binary_part(text, count, byte_size(text) - count)

  # The text up to the end of a block that is already open
  defp take_body(text, :c_syntax, _closing) do
    with :unclosed <- take_block(text, 0, ""), do: {text, ""}
  end

  defp take_body(text, :p_syntax, closing) do
    case String.split(text, closing, parts: 2) do
      [block, rest] -> {block, rest}
      [block] -> {block, ""}
    end
  end

  # --- Body parsing (actions and processes) ---

  @process ~r/^\s*(fair\s*\+?\s+)?process\b/m

  defp parse_body(body, macros, syntax) do
    if body =~ @process do
      [_before | parts] = Regex.split(@process, body, include_captures: true)

      parts
      |> Enum.chunk_every(2)
      |> Enum.map(fn [opening, text] -> parse_process(opening, text, macros, syntax) end)
      |> Enum.reduce({[], [], []}, fn {process, actions, unread}, {processes, all, texts} ->
        {processes ++ process, all ++ actions, texts ++ unread}
      end)
    else
      {actions, unread} = body |> strip_outer_braces(syntax) |> parse_actions(macros, syntax)
      {[], actions, unread}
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

  # Returns {processes, top-level actions, texts that were not imported}
  defp parse_process(opening, text, macros, syntax) do
    header =
      if syntax == :c_syntax,
        do: ~r/\A\s*\(\s*(\w+)\s*(=|\\in\b)\s*(.*?)\)\s*((?:variables?\s.*?;\s*)?)\{(.*)\z/s,
        else: ~r/\A\s*(\w+)\s*(=|\\in\b)\s*(.*?)\s*\n\s*((?:variables?\s.*?;\s*)?)begin\b(.*)\z/s

    case Regex.run(header, text) do
      [_, name, operator, set, variables, rest] ->
        {body, _rest} = take_body(rest, syntax, "end process;")
        {actions, unread} = parse_actions(String.trim(body), macros, syntax)
        {variables, _} = parse_variables(variables)
        # TLX makes each action fair, and PlusCal the process as a whole.
        fair = if opening =~ "fair", do: ["fair process #{name}"], else: []
        process = %{name: name, set: set, actions: actions, variables: variables}
        {processes, actions, lost} = build_process(operator, process)
        {processes, actions, unread ++ fair ++ lost}

      _ ->
        {[], [], [String.trim(opening <> text)]}
    end
  end

  # One process with a fixed name, as TLX writes for top-level actions
  defp build_process("=", process) do
    lost = for v <- process.variables, do: "variable #{v.name} of process #{process.name}"
    {[], process.actions, lost}
  end

  # A variable of a TLX process starts with one value, not with any of a set.
  defp build_process("\\in", process) do
    lost = for %{name: name, set: set} <- process.variables, do: "#{name} \\in #{set}"
    {[Map.put(process, :set_ast, expression_ast(process.set))], [], lost}
  end

  # --- Action block parsing ---

  # Each macro that the body calls is an action. Without macros, each label is one.
  defp parse_actions(body, macros, syntax) do
    called =
      for [_, name] <- Regex.scan(~r/\b(\w+)\s*\(\s*\)\s*;/, body),
          {^name, _} = macro <- macros,
          uniq: true,
          do: macro

    case called do
      [] ->
        {parse_action_block(body, syntax), []}

      _ ->
        # Assignments beside the calls are not part of any action.
        unread = if body =~ ":=", do: [body], else: []
        {Enum.map(called, fn {name, text} -> parse_single_action(name, text, syntax) end), unread}
    end
  end

  defp parse_action_block(body, syntax) do
    # Split on labels (word followed by colon at start of line or after whitespace)
    parts =
      Regex.split(~r/(?:^|\n)\s*(\w+):(?:\s)/m, body, include_captures: true)
      |> Enum.reject(&(&1 == ""))

    parts
    |> extract_labeled_actions(syntax)
    |> Enum.reject(&loop?/1)
  end

  # The label that TLX puts on the loop around the actions is not an action.
  defp loop?(%{body: body}), do: body =~ ~r/\Awhile\b/ and not (body =~ ":=")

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
    {picks, rest} = extract_with(rest, syntax)
    {transitions, branches} = extract_transitions_or_branches(rest, syntax)

    %{
      name: label,
      picks: picks,
      body: body,
      guard: guard,
      guard_ast: expression_ast(guard),
      transitions: transitions,
      branches: branches
    }
  end

  defp extract_await(body) do
    case Regex.run(~r/\A(?:await|when)\s+(.+?);(.*)\z/s, body) do
      [_, guard, rest] ->
        case rest |> String.trim() |> extract_await() do
          {nil, rest} -> {String.trim(guard), rest}
          {more, rest} -> {"(#{String.trim(guard)}) /\\ (#{more})", rest}
        end

      _ ->
        {nil, body}
    end
  end

  # Returns the choices, and the text inside the `with`.
  defp extract_with(body, syntax) do
    header =
      if syntax == :c_syntax,
        do: ~r/\Awith\s*\((.*?)\)\s*\{(.*)\z/s,
        else: ~r/\Awith\s+(.*?)\s+do\b(.*)end with;/s

    case Regex.run(header, body) do
      [_, choices, rest] ->
        rest = if syntax == :c_syntax, do: rest |> take_body(syntax, nil) |> elem(0), else: rest
        {inner, rest} = rest |> String.trim() |> extract_with(syntax)
        {(choices |> split_at_commas() |> Enum.flat_map(&parse_choice/1)) ++ inner, rest}

      _ ->
        {[], body}
    end
  end

  defp parse_choice(text) do
    case Regex.run(~r/\A(\w+)\s*(=|\\in\b)\s*(.+)\z/s, text) do
      [_, name, "\\in", set] ->
        [%{name: name, expr: set, ast: expression_ast(set)}]

      # `with x = e` is the choice from a set with one member.
      [_, name, "=", value] ->
        [%{name: name, expr: "{#{value}}", ast: expression_ast("{#{value}}")}]

      _ ->
        []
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

  # TLX 0.5.10 and earlier wrote atoms as strings. A string that cannot be the name of a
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
    Regex.scan(~r/(\w+)\s*:=\s*(.+?)\s*(?:\|\||;)/s, body)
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
