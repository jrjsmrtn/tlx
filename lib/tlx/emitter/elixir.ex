# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.Elixir do
  @moduledoc """
  Emits TLX DSL source code from a compiled spec module.

  Useful for documentation, code generation, and round-trip verification.
  """

  alias Spark.Dsl.Extension
  alias TLX.Emitter.Atoms
  alias TLX.Emitter.Format

  @symbols Format.elixir_symbols()

  def emit(module) do
    variables = Extension.get_entities(module, [:variables])
    constants = Extension.get_entities(module, [:constants])
    actions = Extension.get_entities(module, [:actions])
    invariants = Extension.get_entities(module, [:invariants])
    processes = Extension.get_entities(module, [:processes])
    properties = Extension.get_entities(module, [:properties])

    module_name = module |> Module.split() |> Enum.join(".")

    [
      "defmodule #{module_name} do",
      "  use TLX.Spec",
      "",
      emit_extends(Extension.get_opt(module, [:spec_config], :extends, [], [])),
      emit_atoms(Atoms.declared(module)),
      emit_variables(variables),
      emit_constants(constants),
      module |> Extension.get_entities([:initial]) |> emit_initial(),
      emit_actions(actions, 1),
      invariants |> Enum.reject(&generated?/1) |> emit_invariants(),
      emit_processes(processes),
      emit_properties(properties),
      module |> Extension.get_entities([:refinements]) |> emit_refinements(),
      "end"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  # TypeOK invariants added by TLX.Transformers.TypeOK. They have no Elixir
  # syntax, and compiling the output generates them again.
  defp generated?(invariant), do: invariant.generated?

  defp emit_extends(modules) when modules in [nil, []], do: nil
  defp emit_extends(modules), do: indent(1, "extends #{inspect(modules)}") <> "\n"

  defp emit_atoms(nil), do: nil
  defp emit_atoms(atoms), do: indent(1, "atoms #{inspect(atoms, limit: :infinity)}") <> "\n"

  defp emit_variables([]), do: nil

  defp emit_variables(variables) do
    Enum.map_join(variables, "\n", &emit_variable(&1, 1)) <> "\n"
  end

  defp emit_variable(var, depth) do
    default_part =
      cond do
        not var.has_default? -> ""
        # As the second argument, Elixir takes [] for an empty list of options.
        var.default == [] -> ", default: []"
        true -> ", #{fmt_val(var.default)}"
      end

    type_part = if var.type, do: ", type: :#{var.type}", else: ""

    indent(depth, "variable :#{var.name}#{default_part}#{type_part}")
  end

  defp emit_constants([]), do: nil

  defp emit_constants(constants) do
    Enum.map_join(constants, "\n", fn c ->
      value = if c.value != nil, do: ", #{inspect(c.value)}", else: ""
      indent(1, "constant :#{c.name}#{value}")
    end) <> "\n"
  end

  defp emit_initial([]), do: nil

  defp emit_initial(constraints) do
    lines = Enum.map(constraints, &indent(2, "constraint #{fmt_val(&1.expr)}"))
    Enum.join([indent(1, "initial do")] ++ lines ++ [indent(1, "end")], "\n") <> "\n"
  end

  defp emit_refinements([]), do: nil

  defp emit_refinements(refinements) do
    Enum.map_join(refinements, "\n\n", fn refinement ->
      lines =
        Enum.map(refinement.mappings, fn mapping ->
          indent(2, "mapping :#{mapping.variable}, #{fmt_val(mapping.expr)}")
        end)

      header = "refines #{inspect(refinement.module)} do"
      Enum.join([indent(1, header)] ++ lines ++ [indent(1, "end")], "\n")
    end) <> "\n"
  end

  defp emit_actions([], _depth), do: nil

  defp emit_actions(actions, depth) do
    Enum.map_join(actions, "\n\n", &emit_action(&1, depth)) <> "\n"
  end

  defp emit_action(action, depth) do
    lines = []

    lines =
      if action.fairness do
        lines ++ [indent(depth + 1, "fairness :#{action.fairness}")]
      else
        lines
      end

    lines =
      if action.guard do
        lines ++ [indent(depth + 1, "guard #{fmt_val(action.guard)}")]
      else
        lines
      end

    lines = lines ++ Enum.map(action.transitions, &emit_transition(&1, depth + 1))
    lines = lines ++ Enum.map(action.branches, &emit_branch(&1, depth + 1))
    lines = lines ++ Enum.map(action.with_choices, &emit_pick(&1, depth + 1))

    body = Enum.join(lines, "\n")
    indent(depth, "action :#{action.name} do\n#{body}\n#{indent(depth, "end")}")
  end

  defp emit_pick(pick, depth) do
    lines =
      ["pick :#{pick.variable}, #{fmt_own_set(pick.set)} do"]
      |> Enum.map(&indent(depth, &1))
      |> Enum.concat(Enum.map(pick.transitions, &emit_transition(&1, depth + 1)))

    Enum.join(lines ++ [indent(depth, "end")], "\n")
  end

  defp emit_transition(t, depth) do
    indent(depth, "next :#{t.variable}, #{fmt_val(t.expr)}")
  end

  defp emit_branch(branch, depth) do
    lines = []

    lines =
      if branch.guard do
        lines ++ [indent(depth + 1, "guard #{fmt_val(branch.guard)}")]
      else
        lines
      end

    lines = lines ++ Enum.map(branch.transitions, &emit_transition(&1, depth + 1))
    body = Enum.join(lines, "\n")
    indent(depth, "branch :#{branch.name} do\n#{body}\n#{indent(depth, "end")}")
  end

  defp emit_invariants([]), do: nil

  defp emit_invariants(invariants) do
    Enum.map_join(invariants, "\n", fn inv ->
      indent(1, "invariant :#{inv.name}, #{fmt_val(inv.expr)}")
    end) <> "\n"
  end

  defp emit_processes([]), do: nil

  defp emit_processes(processes) do
    Enum.map_join(processes, "\n\n", &emit_process(&1, 1)) <> "\n"
  end

  defp emit_process(process, depth) do
    lines = [indent(depth + 1, "set #{fmt_set(process.set)}")]

    lines =
      if process.fairness do
        lines ++ [indent(depth + 1, "fairness :#{process.fairness}")]
      else
        lines
      end

    lines =
      lines ++
        Enum.map(process.variables, &emit_variable(&1, depth + 1))

    action_lines =
      Enum.map(process.actions, &emit_action(&1, depth + 1))

    lines = lines ++ ["\n" <> Enum.join(action_lines, "\n\n")]
    body = Enum.join(lines, "\n")
    indent(depth, "process :#{process.name} do\n#{body}\n#{indent(depth, "end")}")
  end

  defp emit_properties([]), do: nil

  defp emit_properties(properties) do
    Enum.map_join(properties, "\n", fn prop ->
      indent(1, "property :#{prop.name}, #{fmt_temporal(prop.expr)}")
    end) <> "\n"
  end

  # Expression formatting — back to Elixir syntax
  defp fmt({:expr, ast}), do: fmt_ast(ast)
  defp fmt({:forall, var, set, expr}), do: "forall(:#{var}, #{fmt_own_set(set)}, e(#{fmt(expr)}))"
  defp fmt({:exists, var, set, expr}), do: "exists(:#{var}, #{fmt_own_set(set)}, e(#{fmt(expr)}))"
  defp fmt({:ite, c, t, e}), do: "ite(#{fmt(c)}, #{fmt(t)}, #{fmt(e)})"
  defp fmt({:let_in, var, binding, body}), do: "let_in(:#{var}, #{fmt(binding)}, #{fmt(body)})"
  defp fmt({:union, a, b}), do: "union(#{fmt(a)}, #{fmt(b)})"
  defp fmt({:intersect, a, b}), do: "intersect(#{fmt(a)}, #{fmt(b)})"
  defp fmt({:subset, a, b}), do: "subset(#{fmt(a)}, #{fmt(b)})"
  defp fmt({:cardinality, s}), do: "cardinality(#{fmt(s)})"
  defp fmt({:in_set, elem, s}), do: "in_set(#{fmt(elem)}, #{fmt(s)})"
  defp fmt({:set_of, elems}), do: "set_of([#{Enum.map_join(elems, ", ", &fmt/1)}])"
  defp fmt({:at, f, x}), do: "at(#{fmt(f)}, #{fmt(x)})"
  defp fmt({:except, f, x, v}), do: "except(#{fmt(f)}, #{fmt(x)}, #{fmt(v)})"
  defp fmt({:choose, var, set, expr}), do: "choose(:#{var}, #{fmt_set(set)}, #{fmt(expr)})"
  defp fmt({:filter, var, set, expr}), do: "filter(:#{var}, #{fmt_set(set)}, #{fmt(expr)})"

  defp fmt({:case_of, clauses}),
    do: "case_of([#{Enum.map_join(clauses, ", ", &fmt_case_clause/1)}])"

  defp fmt({:domain, f}), do: "domain(#{fmt(f)})"
  defp fmt({:implies, p, q}), do: "implies(#{fmt(p)}, #{fmt(q)})"
  defp fmt({:equiv, p, q}), do: "equiv(#{fmt(p)}, #{fmt(q)})"
  defp fmt({:range, a, b}), do: "range(#{fmt(a)}, #{fmt(b)})"
  defp fmt({:seq_len, s}), do: "len(#{fmt(s)})"
  defp fmt({:seq_append, s, x}), do: "append(#{fmt(s)}, #{fmt(x)})"
  defp fmt({:seq_head, s}), do: "head(#{fmt(s)})"
  defp fmt({:seq_tail, s}), do: "tail(#{fmt(s)})"
  defp fmt({:seq_sub_seq, s, m, n}), do: "sub_seq(#{fmt(s)}, #{fmt(m)}, #{fmt(n)})"
  defp fmt({:seq_concat, a, b}), do: "concat(#{fmt(a)}, #{fmt(b)})"
  defp fmt({:seq_set, s}), do: "seq_set(#{fmt(s)})"
  defp fmt({:seq_select, var, s, pred}), do: "select_seq(:#{var}, #{fmt(s)}, #{fmt(pred)})"
  defp fmt({:difference, a, b}), do: "difference(#{fmt(a)}, #{fmt(b)})"
  defp fmt({:set_map, var, set, expr}), do: "set_map(:#{var}, #{fmt_set(set)}, #{fmt(expr)})"
  defp fmt({:power_set, s}), do: "power_set(#{fmt(s)})"
  defp fmt({:distributed_union, s}), do: "distributed_union(#{fmt(s)})"

  defp fmt({:tuple, elements}) when is_list(elements),
    do: "tuple([#{Enum.map_join(elements, ", ", &fmt/1)}])"

  defp fmt({:fn_of, var, set, expr}), do: "fn_of(:#{var}, #{fmt_set(set)}, #{fmt(expr)})"
  defp fmt({:fn_set, d, r}), do: "fn_set(#{fmt(d)}, #{fmt(r)})"
  defp fmt({:cross, a, b}), do: "cross(#{fmt(a)}, #{fmt(b)})"

  defp fmt({:record, pairs}),
    do: "record(#{Enum.map_join(pairs, ", ", fn {k, v} -> "#{k}: #{fmt(v)}" end)})"

  defp fmt({:except_many, f, pairs}),
    do:
      "except_many(#{fmt(f)}, [#{Enum.map_join(pairs, ", ", fn {k, v} -> "{#{fmt(k)}, #{fmt(v)}}" end)}])"

  defp fmt(val), do: Format.format_expr(val, @symbols)

  # These quantifiers can be outside `e(...)`, and then a variable in the set needs one.
  defp fmt_own_set(set) when is_tuple(set), do: "e(#{fmt(set)})"
  defp fmt_own_set(set), do: fmt_set(set)

  # A bare atom is the name of a set.
  defp fmt_set(set) when is_atom(set), do: inspect(set)

  # A variable or call written inside `e(...)`
  defp fmt_set({_name, meta, _args} = ast) when is_list(meta), do: fmt_ast(ast)
  defp fmt_set(set), do: fmt(set)

  defp fmt_case_clause({:otherwise, e}), do: "{:otherwise, #{fmt(e)}}"
  defp fmt_case_clause({c, e}), do: "{#{fmt(c)}, #{fmt(e)}}"

  defp fmt_temporal({:always, inner}), do: "always(#{fmt_temporal(inner)})"
  defp fmt_temporal({:eventually, inner}), do: "eventually(#{fmt_temporal(inner)})"
  defp fmt_temporal({:leads_to, p, q}), do: "leads_to(#{fmt_temporal(p)}, #{fmt_temporal(q)})"
  defp fmt_temporal({:until, p, q}), do: "until(#{fmt_temporal(p)}, #{fmt_temporal(q)})"

  defp fmt_temporal({:weak_until, p, q}),
    do: "weak_until(#{fmt_temporal(p)}, #{fmt_temporal(q)})"

  defp fmt_temporal({:expr, ast}), do: "e(#{fmt_ast(ast)})"
  defp fmt_temporal(other), do: fmt_val(other)

  defp fmt_ast(ast), do: Format.format_ast(ast, @symbols)

  # Wrap in e() only when the value is an expression tuple, not a bare literal
  defp fmt_val({:expr, _} = expr), do: "e(#{fmt(expr)})"
  defp fmt_val({:forall, _, _, _} = q), do: fmt(q)
  defp fmt_val({:exists, _, _, _} = q), do: fmt(q)
  # Inside `e(...)`, the arguments need no `e(...)` of their own.
  defp fmt_val(call) when is_tuple(call), do: "e(#{fmt(call)})"
  defp fmt_val(val), do: fmt(val)

  defp indent(depth, text), do: String.duplicate("  ", depth) <> text
end
