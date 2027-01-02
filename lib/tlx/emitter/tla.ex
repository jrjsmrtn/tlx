# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.TLA do
  @moduledoc """
  Emits a TLA+ module from a compiled `TLX.Spec` module.
  """

  alias Spark.Dsl.Extension
  alias TLX.Action
  alias TLX.Emitter.Atoms
  alias TLX.Emitter.Format
  alias TLX.Processes

  @symbols Format.tla_symbols()

  @doc """
  Generate a TLA+ string from a compiled spec module.
  """
  def emit(module) do
    variables = Extension.get_entities(module, [:variables])

    constants =
      Extension.get_entities(module, [:constants]) ++ Atoms.inherited_constants(module)

    actions = Extension.get_entities(module, [:actions])
    invariants = Extension.get_entities(module, [:invariants])
    processes = module |> Extension.get_entities([:processes]) |> Enum.map(&Processes.expand/1)
    properties = Extension.get_entities(module, [:properties])

    refinements = Extension.get_entities(module, [:refinements])
    init_constraints = Extension.get_entities(module, [:initial])
    extra_extends = Extension.get_opt(module, [:spec_config], :extends, [], []) || []
    atom_values = Atoms.collect(module)
    all_variables = variables ++ Enum.flat_map(processes, & &1.variables)
    var_names = Enum.map(all_variables, & &1.name)

    module_name = module_name(module)
    Enum.each(properties, &reject_until!(&1, module))

    [
      emit_header(module_name),
      emit_extends(extra_extends),
      emit_constants(constants, atom_values),
      emit_variables(all_variables),
      emit_vars_tuple(var_names),
      emit_init(variables, processes, init_constraints),
      emit_actions(actions, processes, MapSet.new(var_names)),
      emit_next(actions, processes, var_names),
      emit_fairness(actions, processes),
      emit_spec(actions, processes, var_names),
      emit_refinements(refinements),
      emit_invariants(invariants),
      emit_properties(properties),
      emit_footer()
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  defp module_name(module) do
    module
    |> Module.split()
    |> List.last()
  end

  defp emit_header(name) do
    dashes = String.duplicate("-", 4)
    "#{dashes} MODULE #{name} #{dashes}"
  end

  defp emit_extends(extra) do
    base = ["Integers", "FiniteSets"]
    all = base ++ Enum.map(extra, &Atom.to_string/1)
    "EXTENDS #{Enum.join(all, ", ")}\n"
  end

  defp emit_constants([], []), do: nil

  defp emit_constants(constants, atom_values) do
    constant_names = Enum.map(constants, &Atom.to_string(&1.name))
    atom_names = Enum.map(atom_values, &Atom.to_string/1)
    all_names = constant_names ++ atom_names

    case all_names do
      [] -> nil
      _ -> "CONSTANTS #{Enum.join(all_names, ", ")}\n"
    end
  end

  defp emit_variables([]), do: nil

  defp emit_variables(variables) do
    names = Enum.map_join(variables, ", ", &Atom.to_string(&1.name))
    "VARIABLES #{names}\n"
  end

  defp emit_init([], [], []), do: nil

  defp emit_init(variables, processes, init_constraints) do
    global_clauses =
      for var <- variables, var.has_default? do
        "    /\\ #{Atom.to_string(var.name)} = #{format_value(var.default)}"
      end

    # Each member of a process has its own value.
    process_clauses =
      for process <- processes, var <- process.variables, var.has_default? do
        "    /\\ #{Atom.to_string(var.name)} = " <>
          "[#{members(process)} |-> #{format_value(var.default)}]"
      end

    var_clauses = global_clauses ++ process_clauses

    custom_clauses =
      Enum.map(init_constraints, fn c ->
        "    /\\ #{format_expr(c.expr)}"
      end)

    clauses = var_clauses ++ custom_clauses

    # Spec refers to Init, so it must exist even when nothing is constrained.
    # TLC then reports the variables that have no initial value.
    case clauses do
      [] -> "Init == TRUE\n"
      _ -> "Init ==\n#{Enum.join(clauses, "\n")}\n"
    end
  end

  defp emit_actions(actions, processes, var_names) do
    definitions =
      Enum.map(actions, &emit_action(&1, "", var_names)) ++
        for(
          process <- processes,
          action <- process.actions,
          do: emit_action(action, "(self)", var_names)
        )

    if definitions == [], do: nil, else: Enum.join(definitions, "\n")
  end

  defp emit_action(action, parameter, all_variables) do
    Action.reject_branch_with_pick!(action)

    body =
      cond do
        action.branches != [] -> branched_action_body(action, all_variables)
        action.with_choices != [] -> with_action_body(action, all_variables)
        true -> simple_action_body(action, all_variables)
      end

    "#{Atom.to_string(action.name)}#{parameter} ==\n#{Enum.join(body, "\n")}\n"
  end

  # `self` ranges over the members of a process
  defp members(process), do: "self \\in #{Format.format_pick_set(process.set, @symbols)}"

  defp simple_action_body(action, all_variables) do
    guard_parts = if action.guard, do: [format_guard(action.guard)], else: []
    transition_parts = format_transitions(action.transitions, all_variables)
    guard_parts ++ transition_parts
  end

  defp branched_action_body(action, all_variables) do
    guard_parts = if action.guard, do: [format_guard(action.guard)], else: []

    branch_lines =
      Enum.map(action.branches, fn branch ->
        branch_guard =
          if branch.guard, do: ["/\\ #{format_expr(branch.guard)}"], else: []

        # The action's own transitions happen whichever branch is taken.
        transitions =
          format_branch_transitions(action.transitions ++ branch.transitions, all_variables)

        parts = branch_guard ++ transitions
        # Join with indent aligned to after "/\ \/ "
        Enum.join(parts, "\n          ")
      end)

    disjunction = Enum.map_join(branch_lines, "\n       \\/ ", & &1)
    guard_parts ++ ["    /\\ \\/ #{disjunction}"]
  end

  defp with_action_body(action, all_variables) do
    guard_parts = if action.guard, do: [format_guard(action.guard)], else: []

    # One nested quantifier, so that every variable is set or left unchanged once.
    quantifiers =
      Enum.map_join(action.with_choices, " ", fn wc ->
        "\\E #{Atom.to_string(wc.variable)} \\in #{Format.format_pick_set(wc.set, @symbols)} :"
      end)

    transitions = action.transitions ++ Enum.flat_map(action.with_choices, & &1.transitions)
    inner = transitions |> format_transitions(all_variables) |> Enum.join("\n")

    guard_parts ++ ["    /\\ #{quantifiers}\n#{indent_lines(inner, 4)}"]
  end

  defp indent_lines(text, spaces) do
    prefix = String.duplicate(" ", spaces)

    text
    |> String.split("\n")
    |> Enum.map_join("\n", &(prefix <> &1))
  end

  defp format_branch_transitions(transitions, all_variables) do
    transition_vars = MapSet.new(transitions, & &1.variable)

    transition_parts =
      Enum.map(transitions, fn t ->
        "/\\ #{Atom.to_string(t.variable)}' = #{format_expr(t.expr)}"
      end)

    unchanged =
      all_variables
      |> Enum.reject(&MapSet.member?(transition_vars, &1))
      |> case do
        [] -> []
        vars -> ["/\\ UNCHANGED << #{Enum.map_join(vars, ", ", &Atom.to_string/1)} >>"]
      end

    transition_parts ++ unchanged
  end

  defp format_transitions(transitions, all_variables) do
    transition_vars = MapSet.new(transitions, & &1.variable)

    transition_parts =
      Enum.map(transitions, fn t ->
        "    /\\ #{Atom.to_string(t.variable)}' = #{format_expr(t.expr)}"
      end)

    unchanged =
      all_variables
      |> Enum.reject(&MapSet.member?(transition_vars, &1))
      |> case do
        [] -> []
        vars -> ["    /\\ UNCHANGED << #{Enum.map_join(vars, ", ", &Atom.to_string/1)} >>"]
      end

    transition_parts ++ unchanged
  end

  defp emit_next(actions, processes, var_names) do
    clauses =
      Enum.map(actions, &Atom.to_string(&1.name)) ++
        for process <- processes, process.actions != [] do
          calls = Enum.map_join(process.actions, " \\/ ", &"#{&1.name}(self)")
          "\\E #{members(process)} : #{calls}"
        end

    case {clauses, var_names} do
      {[], []} -> nil
      {[], _} -> "Next == UNCHANGED vars\n"
      _ -> "Next ==\n    \\/ #{Enum.join(clauses, "\n    \\/ ")}\n"
    end
  end

  defp emit_vars_tuple([]), do: nil

  defp emit_vars_tuple(var_names) do
    names = Enum.map_join(var_names, ", ", &Atom.to_string/1)
    "vars == << #{names} >>\n"
  end

  defp emit_fairness(actions, processes) do
    clauses =
      Enum.flat_map(actions, &fairness_clause(&1, "")) ++
        for process <- processes,
            action <- process.actions,
            clause <- fairness_clause(action, "(self)"),
            do: "\\A #{members(process)} : #{clause}"

    if clauses == [], do: nil, else: "Fairness ==\n    /\\ #{Enum.join(clauses, "\n    /\\ ")}\n"
  end

  defp fairness_clause(%{fairness: nil}, _parameter), do: []

  defp fairness_clause(%{fairness: fairness, name: name}, parameter) do
    operator = if fairness == :weak, do: "WF_vars", else: "SF_vars"
    ["#{operator}(#{Atom.to_string(name)}#{parameter})"]
  end

  # Without variables there is no state to specify, and `vars` is not defined.
  defp emit_spec(_actions, _processes, []), do: nil

  defp emit_spec(actions, processes, _var_names) do
    has_fairness = Enum.any?(actions ++ Enum.flat_map(processes, & &1.actions), & &1.fairness)

    if has_fairness do
      "Spec == Init /\\ [][Next]_vars /\\ Fairness\n"
    else
      "Spec == Init /\\ [][Next]_vars\n"
    end
  end

  defp emit_refinements([]), do: nil

  defp emit_refinements(refinements) do
    Enum.map_join(refinements, "\n\n", fn ref ->
      alias_name = ref.module |> Module.split() |> List.last()

      # Explicit mappings from the refines block
      explicit =
        Enum.map(ref.mappings, fn m ->
          "#{Atom.to_string(m.variable)} <- #{format_expr(m.expr)}"
        end)

      # Abstract spec's atom model values need identity mappings
      abstract_atoms = Atoms.collect(ref.module)
      abstract_constants = Extension.get_entities(ref.module, [:constants])
      abstract_constant_names = MapSet.new(abstract_constants, & &1.name)
      mapped_names = MapSet.new(ref.mappings, & &1.variable)

      # Identity-map abstract atoms and constants not already explicitly mapped
      identity =
        (abstract_atoms ++ MapSet.to_list(abstract_constant_names))
        |> Enum.reject(&MapSet.member?(mapped_names, &1))
        |> Enum.map(fn name -> "#{Atom.to_string(name)} <- #{Atom.to_string(name)}" end)

      with_clause = Enum.join(explicit ++ identity, ", ")
      instance = "#{alias_name} == INSTANCE #{alias_name} WITH #{with_clause}"
      property = "#{alias_name}Spec == #{alias_name}!Spec"
      "#{instance}\n#{property}"
    end) <> "\n"
  end

  defp emit_invariants([]), do: nil

  defp emit_invariants(invariants) do
    Enum.map_join(invariants, "\n", fn inv ->
      "#{Atom.to_string(inv.name)} == #{format_expr(inv.expr)}"
    end) <> "\n"
  end

  defp emit_properties([]), do: nil

  defp emit_properties(properties) do
    Enum.map_join(properties, "\n", fn prop ->
      "#{Atom.to_string(prop.name)} == #{format_temporal(prop.expr)}"
    end) <> "\n"
  end

  defp emit_footer do
    "===="
  end

  # TLA+ has no until operators, so SANY and TLC reject the whole module.
  defp reject_until!(property, module) do
    if operator = find_until(property.expr) do
      raise ArgumentError,
            "property #{inspect(property.name)} in #{inspect(module)} uses #{operator}/2, " <>
              "which cannot be written in TLA+: the language has no until operator. " <>
              "Use leads_to/2 or an invariant, or track the condition in a variable " <>
              "and check that."
    end
  end

  defp find_until(term) when is_tuple(term) and elem(term, 0) in [:until, :weak_until],
    do: elem(term, 0)

  defp find_until(term) when is_tuple(term), do: term |> Tuple.to_list() |> find_until()
  defp find_until(term) when is_list(term), do: Enum.find_value(term, &find_until/1)
  defp find_until(_term), do: nil

  # Temporal formula formatting
  defp format_temporal({:always, inner}), do: "[](#{format_temporal(inner)})"
  defp format_temporal({:eventually, inner}), do: "<>(#{format_temporal(inner)})"

  defp format_temporal({:leads_to, p, q}),
    do: "(#{format_temporal(p)}) ~> (#{format_temporal(q)})"

  defp format_temporal({:expr, ast}), do: format_ast(ast)
  defp format_temporal(other), do: format_expr(other)

  defp format_guard(guard), do: "    /\\ #{format_expr(guard)}"

  defp format_expr(expr), do: Format.format_expr(expr, @symbols)
  defp format_ast(ast), do: Format.format_ast(ast, @symbols)
  defp format_value(val), do: Format.format_value(val, @symbols)
end
