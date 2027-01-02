# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

# Credo is an optional dependency, so the check exists only when it is present.
if Code.ensure_loaded?(Credo.Check) do
  defmodule TLX.Credo.Check.ExplicitAtoms do
    use Credo.Check,
      category: :readability,
      tags: [:tlx, :tla_formality],
      explanations: [
        check: """
        A spec that uses atoms as values should list them in `atoms`.

        Without the list, TLX finds the atoms itself, and a misspelled one
        silently becomes a new value:

            variable :state, :closed

            action :open do
              next :state, :opne
            end

        With it, using an unlisted atom is a compile error:

            atoms [:open, :closed]

        This check is not enabled by default. Add it to `.credo.exs` under
        `extra`, which keeps Credo's default checks:

            checks: %{extra: [{TLX.Credo.Check.ExplicitAtoms, []}]}

        It reads the source code, not the compiled spec, so it cannot see atoms
        that other macros generate.
        """
      ]

    alias TLX.Emitter.Atoms

    @doc false
    @impl true
    def run(%SourceFile{} = source_file, params) do
      issue_meta = IssueMeta.for(source_file, params)

      source_file
      |> Credo.Code.prewalk(&collect_specs/2, [])
      |> Enum.reverse()
      |> Enum.flat_map(fn {name, line, statements} ->
        case undeclared_atoms(statements) do
          [] -> []
          atoms -> [issue(issue_meta, name, line, atoms)]
        end
      end)
    end

    defp issue(issue_meta, name, line, atoms) do
      format_issue(issue_meta,
        message:
          "Spec uses atoms (#{Enum.map_join(atoms, ", ", &inspect/1)}) without listing them in `atoms`.",
        trigger: name,
        line_no: line
      )
    end

    defp collect_specs({:defspec, meta, [name, [{:do, body}]]} = ast, specs) do
      {ast, [{Macro.to_string(name), meta[:line], statements(body)} | specs]}
    end

    defp collect_specs({:defmodule, meta, [name, [{:do, body}]]} = ast, specs) do
      statements = statements(body)

      # Only a direct `use`: one inside `quote` belongs to generated code.
      if Enum.any?(statements, &match?({:use, _, [{:__aliases__, _, [:TLX, :Spec]} | _]}, &1)) do
        {ast, [{Macro.to_string(name), meta[:line], statements} | specs]}
      else
        {ast, specs}
      end
    end

    defp collect_specs(ast, specs), do: {ast, specs}

    defp statements({:__block__, _, statements}), do: statements
    defp statements(statement), do: [statement]

    defp undeclared_atoms(statements) do
      if Enum.any?(statements, &match?({:atoms, _, [_]}, &1)) do
        []
      else
        {_, {values, names}} = Macro.prewalk(statements, {[], []}, &visit/2)

        values
        |> Atoms.in_expression(names)
        |> Enum.uniq()
        |> Enum.reject(&is_nil/1)
        |> Enum.sort()
      end
    end

    # Collects the expressions that hold values, and the names that do not.
    # A nested module is a spec of its own, or not a spec at all.
    defp visit({nested, _, _}, acc) when nested in [:defmodule, :defspec], do: {nil, acc}

    defp visit({:variable, _, [name | args]} = ast, {values, names}),
      do: {ast, {default(args) ++ values, [name | names]}}

    defp visit({:constant, _, [name | _]} = ast, {values, names}),
      do: {ast, {values, [name | names]}}

    # A bare atom here is the name of a set.
    defp visit({:pick, _, [name, set | _]} = ast, {values, names}),
      do: {ast, {if(is_atom(set), do: values, else: [set | values]), [name | names]}}

    defp visit({call, _, [_name, value | _]} = ast, {values, names})
         when call in [:next, :invariant, :property, :mapping],
         do: {ast, {[value | values], names}}

    defp visit({call, _, [value]} = ast, {values, names})
         when call in [:guard, :await, :constraint],
         do: {ast, {[value | values], names}}

    defp visit(ast, acc), do: {ast, acc}

    # The arguments of `variable` after its name: a default, options or a block.
    defp default([[{:do, block}]]),
      do: for({:default, _, [value]} <- statements(block), do: value)

    defp default([[{key, _} | _] = options]) when is_atom(key),
      do: [Keyword.get(options, :default)]

    defp default([value | _options]), do: [value]
    defp default([]), do: []
  end
end
