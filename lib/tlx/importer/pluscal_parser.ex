# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.PlusCalParser do
  @moduledoc """
  Parses PlusCal algorithms (C-syntax and P-syntax) embedded in `.tla` files
  into a structured map compatible with `TLX.Importer.Codegen`.
  """

  alias TLX.Importer.{Codegen, PlusCalAction, Text, TlaAction, TlaParser}

  @doc """
  Parse a `.tla` file containing a PlusCal algorithm.

  Returns a map with `:module_name`, `:variables`, `:constants`, `:init`,
  `:extends`, `:initial`, `:actions`, `:invariants`, `:properties`, `:processes` and
  `:not_imported`, which lists what it did not read.

  It reads the form that TLX writes, with a macro for each action, and the form of
  TLX 0.5.10 and earlier, with a label for each action.
  """
  def parse(tla_string) do
    {before, algo_body, rest, syntax} = extract_algorithm(tla_string)
    {declarations, body} = algo_body |> TlaParser.strip_comments() |> parse_variables()
    {macros, body} = extract_macros(body, syntax)
    {processes, actions, unread} = parse_body(body, macros, syntax)
    {definitions, other} = rest |> TlaParser.strip_comments() |> parse_definitions()
    {properties, invariants} = Enum.split_with(definitions, &temporal?/1)

    parsed = %{
      module_name: extract_module_name(tla_string),
      variables: Enum.map(declarations, & &1.name),
      constants: extract_constants(tla_string),
      extends: extract_extends(tla_string),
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
      not_imported: header_rest(before) ++ unread ++ uncalled(macros, body) ++ other,
      next_actions: []
    }

    # TLX 0.5.10 and earlier had no macros, and wrote atoms as strings. In a file with
    # macros, a string is a string.
    if macros == [], do: strings_to_atoms(parsed), else: parsed
  end

  @asts [:ast, :guard_ast, :set_ast]

  defp strings_to_atoms(%{} = map) do
    Map.new(map, fn {key, value} ->
      value =
        cond do
          key in @asts -> atoms_in(value)
          key == :init -> Enum.map(value, &unquoted/1)
          key == :default and is_binary(value) -> unquoted(value)
          true -> strings_to_atoms(value)
        end

      {key, value}
    end)
  end

  defp strings_to_atoms(list) when is_list(list), do: Enum.map(list, &strings_to_atoms/1)
  defp strings_to_atoms(other), do: other

  # Without quotes, a name is an atom.
  defp unquoted(text),
    do: Regex.replace(~r/"(?!(?:TRUE|FALSE|true|false)")([A-Za-z_]\w*)"/, text, "\\1")

  # A string that cannot be the name of a TLA+ constant was not an atom.
  defp atoms_in(ast) do
    Macro.prewalk(ast, fn
      text when is_binary(text) and text not in ["true", "false"] ->
        if text =~ ~r/\A[A-Za-z_]\w*\z/, do: String.to_atom(text), else: text

      node ->
        node
    end)
  end

  defp initial(name, set) do
    text = "#{name} \\in #{set}"
    %{expr: text, ast: expression_ast(text)}
  end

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
    case Regex.run(~r/^CONSTANTS?[ \t]+(\w+(?:\s*,\s*\w+)*)/m, tla_string) do
      [_, str] -> str |> String.split(",") |> Enum.map(&String.trim/1)
      _ -> []
    end
  end

  defp extract_extends(tla_string) do
    case Regex.run(~r/^EXTENDS[ \t]+(\w+(?:\s*,\s*\w+)*)/m, tla_string) do
      [_, str] -> str |> String.split(",") |> Enum.map(&String.trim/1)
      _ -> []
    end
  end

  # What is above the algorithm, apart from the lines that are read
  defp header_rest(before) do
    before
    |> TlaParser.strip_comments()
    |> String.replace(~r/^-+ MODULE \w+ -+/m, "")
    |> String.replace(~r/^(EXTENDS|CONSTANTS?)[ \t]+\w+(\s*,\s*\w+)*/m, "")
    |> paragraphs()
  end

  defp paragraphs(text) do
    text
    |> String.split(~r/\n\s*\n/)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == "" or &1 =~ ~r/\A=+\z/))
  end

  # Returns the definitions below the algorithm, and the text that is not one.
  defp parse_definitions(text) do
    [text | _] = Regex.split(~r/^====.*/ms, text, parts: 2)
    pattern = ~r/^(\w+)[ \t]*==[ \t]*(.*(?:\n[ \t]+\S.*)*)/m

    definitions =
      for [all, name, expr] <- Regex.scan(pattern, text) do
        # Spaces in place of the name keep the columns.
        before = String.length(all) - String.length(expr)
        expr = TlaAction.expression(String.duplicate(" ", before) <> expr)
        %{name: name, expr: expr, ast: expression_ast(expr)}
      end

    {definitions, pattern |> Regex.replace(text, "\n") |> paragraphs()}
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

  # Returns the text before the algorithm, the algorithm, and the text after its
  # translation.
  defp extract_algorithm(tla_string) do
    forms = [
      c_syntax: ~r/\A(.*?)\(\*\s*--(?:fair )?algorithm\s+\w+\s*\{(.+?)\}\s*\*\)(.*)\z/s,
      p_syntax:
        ~r/\A(.*?)\(\*\s*--(?:fair )?algorithm\s+\w+\s*\n(.+?)end algorithm;?\s*\*\)(.*)\z/s
    ]

    Enum.find_value(forms, fn {syntax, form} ->
      with [_, before, body, rest] <- Regex.run(form, tla_string),
           do: {before, String.trim(body), translated(rest), syntax}
    end) || raise "No PlusCal algorithm found in input"
  end

  # Skips the translation that pcal.trans wrote
  defp translated(text) do
    case Regex.split(~r/\\?\*\s*END TRANSLATION[^\n]*/, text, parts: 2) do
      [_, rest] -> rest
      [rest] -> rest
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
    for declaration <- Text.split(text, ","), declaration != "" do
      case Regex.run(~r/\A(\w+)\s*(=|\\in\b)\s*(.+)\z/s, declaration) do
        [_, name, "=", default] -> %{name: name, default: default}
        [_, name, "\\in", set] -> %{name: name, default: nil, set: set}
        _ -> %{name: declaration, default: nil}
      end
    end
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

  defp uncalled(macros, body) do
    for {name, text} <- macros, not (body =~ ~r/\b#{name}\s*\(/) do
      {"macro #{name}, which is never called,", String.trim(text)}
    end
  end

  defp drop_bytes(text, count), do: binary_part(text, count, byte_size(text) - count)

  # The text up to the end of a block that is already open
  defp take_body(text, :c_syntax, _closing) do
    with :unclosed <- PlusCalAction.block(text), do: {text, ""}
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

  # --- Steps ---

  # Each macro that the body calls is an action. Without macros, each label is one.
  # Returns the actions, and what was not read.
  defp parse_actions(body, macros, syntax) do
    called =
      for [_, name] <- Regex.scan(~r/\b(\w+)\s*\(\s*\)\s*;/, body),
          {^name, _} = macro <- macros,
          uniq: true,
          do: macro

    {steps, unread} =
      if called == [], do: labelled_steps(body), else: {called, beside_calls(body, called)}

    read_steps(steps, unread, syntax)
  end

  defp read_steps(steps, unread, syntax) do
    Enum.reduce(steps, {[], unread}, fn {name, text}, {actions, unread} ->
      case PlusCalAction.read(name, text, syntax) do
        {:ok, action, lost} ->
          {actions ++ [action], unread ++ Enum.map(lost, &{"statement of action #{name}", &1})}

        :error ->
          {actions, unread ++ [{"action #{name}", String.trim(text)}]}
      end
    end)
  end

  # The body holds one loop that chooses between the calls. Anything else is part of
  # no action.
  defp beside_calls(body, called) do
    names = Enum.map_join(called, "|", &elem(&1, 0))
    call = "\\b(?:#{names})\\s*\\(\\s*\\)\\s*;"

    other =
      body
      |> String.replace(~r/#{call}/, "")
      |> String.replace(~r/\b\w+:(?!=)|\bwhile\s*\(?\s*TRUE\b|\bend (either|while);/, "")
      |> String.replace(~r/\b(either|or|do|begin)\b/, "")

    if other =~ ~r/\w/ or body =~ ~r/#{call}\s*#{call}/, do: [body], else: []
  end

  defp labelled_steps(body) do
    [first | parts] = Regex.split(~r/(?:^|(?<=[\s{;]))\w+:(?=\s)/, body, include_captures: true)

    {loops, steps} =
      parts
      |> Enum.chunk_every(2)
      |> Enum.map(fn [label, text] -> {String.trim_trailing(label, ":"), String.trim(text)} end)
      |> Enum.split_with(&loop?/1)

    # TLX loops for ever, so a condition would be lost.
    conditions =
      for {name, text} <- loops,
          not (text =~ ~r/\Awhile\s*\(?\s*TRUE\b/),
          do: {"loop #{name}", text}

    before = if first =~ ~r/\w/, do: [String.trim(first)], else: []
    {steps, before ++ conditions ++ label_order(steps)}
  end

  # The label on the loop around the actions is not an action.
  defp loop?({_name, text}), do: text =~ ~r/\Awhile\b/ and not (text =~ ":=")

  # PlusCal goes from one label to the next. TLX actions happen in any order.
  defp label_order(steps) do
    followed = steps |> Enum.drop(-1) |> Enum.reject(fn {_, text} -> text =~ ~r/\bor\s*\{?\z/ end)

    if followed == [],
      do: [],
      else: [{"order of the labels", Enum.map_join(steps, ", ", &elem(&1, 0))}]
  end

  defp expression_ast(text), do: PlusCalAction.expression_ast(text)
end
