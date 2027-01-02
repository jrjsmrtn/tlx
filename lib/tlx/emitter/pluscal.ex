# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.PlusCal do
  @moduledoc """
  Writes a spec as a PlusCal algorithm, in C or P syntax (ADR-0019).

  Each action is a macro. One labelled loop chooses between them, so an action is
  one step, as in TLA+. The translator copies macros in place, so their names only
  serve the reader and the importer.
  """

  alias Spark.Dsl.Extension
  alias TLX.Action
  alias TLX.Emitter.{Atoms, Format, Temporal}

  @symbols Format.tla_symbols()

  # Names that stop the translator, measured with each one as an atom and a macro
  @keywords ~w(assert await begin call define do either else elsif end fair goto if
               or print procedure process return skip then variable variables when
               while with)a

  @doc "Returns the `.tla` text. `syntax` is `:c` (braces) or `:p` (begin and end)."
  def emit(module, syntax) when syntax in [:c, :p] do
    spec = read(module)
    reject_keywords!(spec)
    name = module |> Module.split() |> List.last()

    [
      "---- MODULE #{name} ----",
      "EXTENDS #{Enum.join([:Integers, :FiniteSets] ++ extends(spec), ", ")}\n",
      names_line("CONSTANTS", spec.constants ++ spec.atoms),
      left_out_comment(spec),
      algorithm(name, spec, syntax),
      "\\* BEGIN TRANSLATION",
      "\\* END TRANSLATION\n",
      definitions(spec.invariants, &"#{&1.name} == #{expr(&1.expr)}"),
      definitions(spec.properties, &Temporal.definition(&1, module)),
      "===="
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  @doc """
  Returns what PlusCal output does not contain: `%{fairness: names, properties:
  names, refinements: names}`.

  PlusCal can make a whole process fair, but not one action. Without fairness, a
  property that says something must happen could fail for no good reason, so it is
  left out too. Safety does not depend on fairness.
  """
  def left_out(module) do
    processes = Extension.get_entities(module, [:processes])

    fair =
      Enum.filter(Extension.get_entities(module, [:actions]), & &1.fairness) ++
        Enum.flat_map(processes, fn process ->
          Enum.filter(process.actions, &(&1.fairness || process.fairness))
        end)

    properties =
      if fair == [],
        do: [],
        else:
          module |> Extension.get_entities([:properties]) |> Enum.filter(&Temporal.liveness?/1)

    refinements = Extension.get_entities(module, [:refinements])

    %{
      fairness: Enum.map(fair, & &1.name),
      properties: Enum.map(properties, & &1.name),
      refinements: Enum.map(refinements, &(&1.module |> Module.split() |> List.last()))
    }
  end

  # --- Reading the spec ---

  defp read(module) do
    left_out = left_out(module)
    constants = Extension.get_entities(module, [:constants]) ++ Atoms.inherited_constants(module)
    properties = Extension.get_entities(module, [:properties])
    variables = Extension.get_entities(module, [:variables])

    spec = %{
      extends: Extension.get_opt(module, [:spec_config], :extends, [], []) || [],
      constants: Enum.map(constants, & &1.name),
      atoms: Atoms.collect(module),
      records: Atoms.records(module),
      variables: variables,
      initial: initial_values(module, variables),
      actions: Extension.get_entities(module, [:actions]),
      processes: Extension.get_entities(module, [:processes]),
      invariants: Extension.get_entities(module, [:invariants]),
      properties: Enum.reject(properties, &(&1.name in left_out.properties)),
      left_out: left_out
    }

    Enum.each(all_actions(spec), &Action.reject_branch_with_pick!/1)
    spec
  end

  defp all_actions(spec), do: spec.actions ++ Enum.flat_map(spec.processes, & &1.actions)

  defp all_variables(spec), do: spec.variables ++ Enum.flat_map(spec.processes, & &1.variables)

  defp reject_keywords!(spec) do
    picked = for action <- all_actions(spec), choice <- action.with_choices, do: choice.variable

    names =
      spec.constants ++
        spec.atoms ++
        picked ++ Enum.map(all_variables(spec) ++ all_actions(spec) ++ spec.processes, & &1.name)

    case Enum.filter(@keywords, &(&1 in names)) do
      [] ->
        :ok

      used ->
        raise ArgumentError,
              "PlusCal output cannot use #{Enum.map_join(used, ", ", &inspect/1)} as a name, " <>
                "because it is a PlusCal keyword. Rename it, or emit TLA+ instead."
    end
  end

  # --- Initial constraints ---

  # A PlusCal declaration can say `x = value` or `x \in set`, and nothing else.
  defp initial_values(module, variables) do
    defaults =
      for v <- variables, v.has_default?, into: %{}, do: {v.name, "= #{value(v.default)}"}

    module
    |> Extension.get_entities([:initial])
    |> Enum.flat_map(&conjuncts(&1.expr))
    |> Enum.reduce(defaults, fn constraint, values ->
      with {name, text} <- initial_value(constraint),
           true <- Map.get(values, name, text) == text do
        Map.put(values, name, text)
      else
        _ -> reject_initial!(constraint, module)
      end
    end)
  end

  defp conjuncts({:expr, ast}), do: conjuncts(ast)
  defp conjuncts({:and, _, [left, right]}), do: conjuncts(left) ++ conjuncts(right)
  defp conjuncts(other), do: [other]

  # Inside `e(...)`, the two sides are quoted code.
  defp initial_value({:==, _, [variable, value]}),
    do: initial_value(variable, "= #{assigned({:expr, value})}")

  defp initial_value({:in_set, meta, [variable, set]}) when is_list(meta),
    do: initial_value(variable, "\\in #{set({:expr, set})}")

  defp initial_value({:in_set, variable, set}), do: initial_value(variable, "\\in #{set(set)}")
  defp initial_value(_constraint), do: nil

  defp initial_value({:expr, ast}, text), do: initial_value(ast, text)
  defp initial_value(name, text) when is_atom(name), do: {name, text}

  defp initial_value({name, _, context}, text) when is_atom(name) and is_atom(context),
    do: {name, text}

  defp initial_value(_other, _text), do: nil

  defp reject_initial!(constraint, module) do
    raise ArgumentError,
          "PlusCal output cannot write the `initial` constraint `#{Macro.to_string(constraint)}` of " <>
            "#{inspect(module)}. It can give each variable that has no default one value " <>
            "(`x == 1`) or one set (`in_set(x, set)`). Emit TLA+ instead."
  end

  # --- The algorithm ---

  defp algorithm(name, spec, syntax) do
    [
      if(syntax == :c, do: "(* --algorithm #{name} {", else: "(* --algorithm #{name}"),
      variables(spec.variables, spec.initial),
      Enum.map(all_actions(spec), &macro(&1, syntax)),
      body(spec, syntax),
      if(syntax == :c, do: "} *)\n", else: "end algorithm; *)\n")
    ]
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  defp variables([], _initial), do: nil

  defp variables(variables, initial) do
    declarations = Enum.map_join(variables, ",\n", &"    #{declaration(&1, initial)}")
    "variables\n#{declarations};\n"
  end

  defp declaration(%{has_default?: true} = variable, _initial),
    do: "#{variable.name} = #{value(variable.default)}"

  defp declaration(variable, initial),
    do: String.trim_trailing("#{variable.name} #{initial[variable.name]}")

  defp macro(action, :c),
    do: ["macro #{action.name}() {", action |> statements() |> render(:c, 1), "}\n"]

  defp macro(action, :p),
    do: ["macro #{action.name}() begin", action |> statements() |> render(:p, 1), "end macro;\n"]

  defp body(%{processes: []} = spec, syntax) do
    loop = loop(free_name("main", spec), spec.actions, [:skip], syntax)
    if syntax == :c, do: ["{", loop, "}"], else: ["begin", loop]
  end

  # Actions outside the processes get a process of their own.
  defp body(spec, syntax) do
    main =
      if spec.actions == [] do
        []
      else
        name = free_name("main", spec, Enum.map(spec.processes, &Atom.to_string(&1.name)))
        process("#{name} = \"#{name}\"", nil, "#{name}_loop", spec.actions, spec, syntax)
      end

    processes =
      Enum.map(spec.processes, fn process ->
        name = free_name(Atom.to_string(process.name), spec)
        header = "#{name} \\in #{set(process.set)}"
        variables = variables(process.variables, %{})
        process(header, variables, "#{name}_loop", process.actions, spec, syntax)
      end)

    [processes, main]
  end

  defp process(header, variables, label, actions, spec, syntax) do
    variables = variables && String.trim_trailing(variables)
    # A process without actions never takes a step.
    loop = loop(free_name(label, spec), actions, [{:await, false}], syntax)

    if syntax == :c,
      do: ["process (#{header})", variables, "{", loop, "}"],
      else: ["process #{header}", variables, "begin", loop, "end process;"]
  end

  defp loop(label, actions, when_empty, syntax) do
    choice =
      case Enum.map(actions, &[{:call, &1.name}]) do
        [] -> when_empty
        [only] -> only
        several -> [{:either, several}]
      end

    {opening, closing} =
      if syntax == :c, do: {"while (TRUE) {", "}"}, else: {"while TRUE do", "end while;"}

    ["    #{label}:", "    #{opening}", render(choice, syntax, 2), "    #{closing}"]
  end

  # Process names become definitions in the translation, and share one namespace
  # with everything else there.
  defp free_name(name, spec, others \\ []) do
    taken =
      others ++
        Enum.map(spec.constants ++ spec.atoms, &Atom.to_string/1) ++
        Enum.map(
          all_variables(spec) ++ all_actions(spec) ++ spec.invariants ++ spec.properties,
          &Atom.to_string(&1.name)
        )

    if name in taken, do: free_name(name <> "_", spec, others), else: name
  end

  # --- Statements ---

  defp statements(action) do
    steps =
      cond do
        action.branches != [] ->
          Enum.map(action.branches, fn branch ->
            # The action's own transitions happen whichever branch is taken.
            await(branch.guard) ++ assign(action.transitions ++ branch.transitions)
          end)
          |> either()

        action.with_choices != [] ->
          sets = Enum.map(action.with_choices, &{&1.variable, &1.set})
          transitions = Enum.flat_map(action.with_choices, & &1.transitions)

          visible_to_tlc(action, sets) ++
            [{:with, sets, assign(action.transitions ++ transitions)}]

        true ->
          assign(action.transitions)
      end

    await(action.guard) ++ steps
  end

  # TLC unfolds a choice from `{}` into nothing, and stops with an error when no
  # action is left. An `await` keeps the action, which can never happen.
  defp visible_to_tlc(%{guard: nil}, sets),
    do: if(Enum.any?(sets, fn {_, set} -> set(set) == "{}" end), do: [{:await, true}], else: [])

  defp visible_to_tlc(_action, _sets), do: []

  defp either([only]), do: only
  defp either(several), do: [{:either, several}]

  defp await(nil), do: []
  defp await(guard), do: [{:await, guard}]

  defp assign([]), do: [:skip]
  defp assign(transitions), do: [{:assign, transitions}]

  defp render(statements, syntax, depth),
    do: Enum.map(statements, &render_one(&1, syntax, depth))

  defp render_one(:skip, _syntax, depth), do: indent(depth, "skip;")
  defp render_one({:call, name}, _syntax, depth), do: indent(depth, "#{name}();")
  defp render_one({:await, guard}, _syntax, depth), do: indent(depth, "await #{expr(guard)};")

  # `||` assigns at the same time. With `;`, the second would see the first.
  defp render_one({:assign, transitions}, _syntax, depth) do
    indent(
      depth,
      Enum.map_join(transitions, " || ", &"#{&1.variable} := #{assigned(&1.expr)}") <> ";"
    )
  end

  defp render_one({:either, [first | rest]}, :c, depth) do
    [
      indent(depth, "either {"),
      render(first, :c, depth + 1),
      Enum.map(rest, &[indent(depth, "} or {"), render(&1, :c, depth + 1)]),
      indent(depth, "}")
    ]
  end

  defp render_one({:either, [first | rest]}, :p, depth) do
    [
      indent(depth, "either"),
      render(first, :p, depth + 1),
      Enum.map(rest, &[indent(depth, "or"), render(&1, :p, depth + 1)]),
      indent(depth, "end either;")
    ]
  end

  defp render_one({:with, sets, statements}, syntax, depth) do
    sets = Enum.map_join(sets, ", ", fn {name, set} -> "#{name} \\in #{set(set)}" end)

    {opening, closing} =
      if syntax == :c, do: {"with (#{sets}) {", "}"}, else: {"with #{sets} do", "end with;"}

    [indent(depth, opening), render(statements, syntax, depth + 1), indent(depth, closing)]
  end

  defp indent(depth, text), do: String.duplicate("    ", depth) <> text

  # --- Around the algorithm ---

  defp names_line(_keyword, []), do: nil

  defp names_line(keyword, names),
    do: "#{keyword} #{Enum.map_join(names, ", ", &Atom.to_string/1)}\n"

  defp definitions([], _format), do: nil
  defp definitions(entities, format), do: Enum.map_join(entities, "\n", format) <> "\n"

  defp left_out_comment(%{left_out: left_out}) do
    lines =
      [
        {left_out.fairness, "fairness of", "PlusCal cannot make a single action fair."},
        {left_out.properties, "property", "It can depend on fairness."},
        {left_out.refinements, "refinement of", "Check it with the TLA+ output."}
      ]
      |> Enum.reject(fn {names, _, _} -> names == [] end)
      |> Enum.map(fn {names, what, why} ->
        "\\* Left out: #{what} #{Enum.join(names, ", ")}. #{why}"
      end)

    if lines == [], do: nil, else: Enum.join(lines, "\n") <> "\n"
  end

  defp value(value), do: Format.format_value(value, @symbols)

  defp extends(spec) do
    variables = spec.variables ++ Enum.flat_map(spec.processes, & &1.variables)
    Enum.uniq(spec.extends ++ Format.modules_for(variables, spec.records))
  end

  defp assigned(expression), do: Format.format_assigned(expression, @symbols)
  defp expr(expression), do: Format.format_expr(expression, @symbols)
  defp set(set), do: Format.format_pick_set(set, @symbols)
end
