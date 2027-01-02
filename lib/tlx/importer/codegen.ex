# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.Codegen do
  @moduledoc """
  Generates TLX DSL source code from a parsed spec map.

  Builds Elixir source strings using `Code.format_string!/1` for
  guaranteed syntactically correct output. Accepts the standard parsed
  map from `TlaParser.parse/1` or `PlusCalParser.parse/1`.
  """

  alias TLX.Emitter.Atoms
  alias TLX.Importer.Text

  @doc """
  Convert a parsed spec map into formatted TLX DSL source code.

  The map should contain:
    * `:module_name` — string
    * `:variables` — list of variable name strings
    * `:constants` — list of constant name strings
    * `:init` — list of "var = val" strings (for defaults)
    * `:actions` — list of `%{name, guard, transitions}` maps
    * `:invariants` — list of `%{name, expr}` maps
    * `:extends` — (optional) list of module names
    * `:not_imported` — (optional) list of texts, or `{what, text}`, to report in comments
    * `:processes` — (optional) list of `%{name, set, actions, variables}` maps
    * `:initial` — (optional) list of `%{expr, ast}` maps, for `initial` constraints

  An action can have `:branches`, `:picks` and `:fairness`.
  """
  def to_tlx(parsed) do
    parsed = parsed |> restore_constant_atoms() |> drop_key_constants()

    ["import TLX\n", "defspec #{name!(parsed.module_name || "ImportedSpec")} do"]
    |> Enum.concat(sections(parsed))
    |> Enum.concat(["end"])
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
    |> format_source()
  end

  defp sections(parsed) do
    items = fn key -> parsed[key] || [] end

    [
      emit_extends(items.(:extends)),
      emit_variables(items.(:variables), parse_init_defaults(items.(:init))),
      emit_constants(items.(:constants)),
      emit_initial(items.(:initial)),
      emit_processes(items.(:processes)),
      emit_actions(items.(:actions)),
      emit_invariants(items.(:invariants)),
      emit_properties(items.(:properties)),
      emit_not_imported(items.(:not_imported))
    ]
  end

  # Sprint 66 — walk every attached AST and replace bare-identifier nodes
  # whose names match a declared CONSTANT with atom literals. Round-trips
  # `:done` through `done` (as a TLA+ CONSTANT) back to `:done` instead of
  # leaving it as a bare `done` identifier in the re-emitted source.
  defp restore_constant_atoms(parsed) do
    constants = MapSet.new(parsed[:constants] || [])

    if MapSet.size(constants) == 0 do
      parsed
    else
      parsed
      |> Map.update(:invariants, [], &Enum.map(&1, fn i -> update_ast(i, constants) end))
      |> Map.update(:properties, [], &Enum.map(&1, fn p -> update_ast(p, constants) end))
      |> Map.update(:initial, [], &Enum.map(&1, fn i -> update_ast(i, constants) end))
      |> Map.update(:actions, [], &restore_actions_atoms(&1, constants))
      |> Map.update(:processes, [], &restore_process_atoms(&1, constants))
    end
  end

  defp restore_process_atoms(processes, constants) do
    for process <- processes,
        do: Map.update!(process, :actions, &restore_actions_atoms(&1, constants))
  end

  defp restore_actions_atoms(actions, constants),
    do: Enum.map(actions, &restore_action_atoms(&1, constants))

  # Also for a branch, which has the same guard and transitions
  defp restore_action_atoms(action, constants) do
    action
    |> update_guard_ast(constants)
    |> Map.update(:transitions, [], fn trans ->
      Enum.map(trans, &update_ast(&1, constants))
    end)
    |> Map.update(:picks, [], &Enum.map(&1, fn pick -> update_ast(pick, constants) end))
    |> Map.update(:branches, [], &restore_actions_atoms(&1, constants))
  end

  defp update_ast(%{ast: ast} = item, constants) when not is_nil(ast) do
    %{item | ast: restore_atoms(ast, constants)}
  end

  defp update_ast(item, _constants), do: item

  defp update_guard_ast(%{guard_ast: ast} = action, constants) when not is_nil(ast) do
    %{action | guard_ast: restore_atoms(ast, constants)}
  end

  defp update_guard_ast(action, _constants), do: action

  defp restore_atoms(ast, constants) do
    Macro.prewalk(ast, fn
      {name, [], nil} = node when is_atom(name) ->
        if MapSet.member?(constants, Atom.to_string(name)), do: name, else: node

      other ->
        other
    end)
  end

  # In TLX, a key is an atom and cannot be a declared constant too (ADR-0022). A constant
  # that is also used as a number or a set is not an atom, so it stays: the compiler then
  # says that the name is taken.
  defp drop_key_constants(parsed) do
    asts = parsed |> Map.drop([:not_imported]) |> asts()

    defaults =
      Map.values(parse_init_defaults(parsed[:init] || [])) ++
        for(p <- parsed[:processes] || [], v <- p[:variables] || [], v[:default], do: v.default)

    maps = for text <- defaults, {:ok, value} <- [parse_default(String.trim(text))], do: value
    keys = MapSet.new(Atoms.expression_keys(asts) ++ Atoms.map_keys(maps))
    others = MapSet.new(not_atoms(asts))

    Map.update(parsed, :constants, [], fn constants ->
      Enum.reject(constants, fn name ->
        Enum.any?(keys, &(to_string(&1) == name)) and not MapSet.member?(others, name)
      end)
    end)
  end

  defp asts(%{} = map) do
    Enum.flat_map(map, fn {key, value} ->
      if key in [:ast, :guard_ast, :set_ast], do: [value], else: asts(value)
    end)
  end

  defp asts(list) when is_list(list), do: Enum.flat_map(list, &asts/1)
  defp asts(_other), do: []

  @numeric [:+, :-, :*, :div, :rem, :**, :<, :<=, :>, :>=, :range]
  @sets [:union, :intersect, :difference, :subset, :cardinality, :power_set, :fn_set, :cross]
  @over_set [:forall, :exists, :choose, :filter, :set_map, :fn_of]

  # The names of constants in a place where no atom can be
  defp not_atoms({op, _, args}) when op in @numeric or op in @sets,
    do: names(args) ++ not_atoms(args)

  defp not_atoms({op, _, [_, set | _] = args}) when op in @over_set or op == :in_set,
    do: names([set]) ++ not_atoms(args)

  defp not_atoms(term) when is_tuple(term), do: term |> Tuple.to_list() |> not_atoms()
  defp not_atoms(terms) when is_list(terms), do: Enum.flat_map(terms, &not_atoms/1)
  defp not_atoms(_term), do: []

  defp names(args) when is_list(args),
    do: for(name <- args, is_atom(name), do: Atom.to_string(name))

  defp names(_args), do: []

  @doc """
  Generate a TLX spec skeleton from GenStateMachine callback info.

  Accepts either:
    * An extraction result map from `TLX.Extractor.GenStatem` (with `:transitions`, `:initial`, etc.)
    * A legacy list of `%{event, from_state}` maps (backward compatibility)

  Additional parameters:
    * `spec_name` — string module name
    * `source_module` — the inspected module name (for comments)
  """
  def from_state_machine(spec_name, source_module, %{transitions: transitions} = result) do
    state_default = if result[:initial], do: ":#{result.initial}", else: ":initial"

    grouped =
      transitions
      |> Enum.group_by(& &1.event)

    actions =
      case Map.keys(grouped) do
        [] ->
          "  # No callbacks detected — add actions manually\n"

        _ ->
          grouped
          |> Enum.map_join("\n\n", fn {event, transitions_for_event} ->
            emit_action_from_transitions(event, transitions_for_event)
          end)
      end

    source = """
    import TLX

    # Generated from #{inspect(source_module)}
    # Review and complete invariants and properties.

    defspec #{spec_name}Spec do
      variable :state, #{state_default}

    #{actions}

      # TODO: Add invariants
      # invariant :my_invariant, e(...)

      # TODO: Add properties
      # property :my_property, always(eventually(e(...)))
    end
    """

    format_source(source)
  end

  # Legacy format: list of %{event, from_state} maps
  def from_state_machine(spec_name, source_module, callbacks) when is_list(callbacks) do
    transitions =
      Enum.map(callbacks, fn cb ->
        %{
          event: String.to_atom("#{cb.event}"),
          from: String.to_atom("#{cb.from_state}"),
          to: String.to_atom("#{cb.event}_done"),
          confidence: :low
        }
      end)

    from_state_machine(spec_name, source_module, %{
      transitions: transitions,
      initial: nil
    })
  end

  defp emit_action_from_transitions(event, [single]) do
    confidence_comment =
      if single[:confidence] && single.confidence != :high,
        do: "  # confidence: #{single.confidence}\n",
        else: ""

    """
    #{confidence_comment}  action :#{event} do
        guard e(state == :#{single.from})
        next :state, :#{single.to}
      end\
    """
  end

  defp emit_action_from_transitions(event, transitions) do
    branches =
      transitions
      |> Enum.map_join("\n\n", fn t ->
        confidence_comment =
          if t[:confidence] && t.confidence != :high,
            do: "    # confidence: #{t.confidence}\n",
            else: ""

        """
        #{confidence_comment}    branch :from_#{t.from} do
              guard e(state == :#{t.from})
              next :state, :#{t.to}
            end\
        """
      end)

    """
      action :#{event} do
    #{branches}
      end\
    """
  end

  @doc """
  Generate a TLX spec skeleton from a Reactor workflow.

  Accepts an extraction result map from `TLX.Extractor.Reactor` with
  `:inputs`, `:steps`, `:return`, `:graph`.
  """
  def from_reactor(spec_name, source_module, result) do
    steps = result[:steps] || []
    inputs = result[:inputs] || []

    variables =
      ["  # Step status variables"] ++
        Enum.map(steps, fn step ->
          "  variable :#{step.name}_status, :pending"
        end)

    actions =
      steps
      |> Enum.map(fn step ->
        step_deps =
          step.depends_on
          |> Enum.filter(fn {type, _} -> type == :step end)
          |> Enum.map(fn {:step, name} -> name end)

        guard =
          case step_deps do
            [] ->
              ""

            deps ->
              conds = Enum.map_join(deps, " and ", &"#{&1}_status == :completed")
              "    guard e(#{conds})\n"
          end

        """
          action :#{step.name} do
        #{guard}    branch :success do
              next :#{step.name}_status, :completed
            end

            branch :failure do
              next :#{step.name}_status, :failed
            end
          end\
        """
      end)

    source = """
    import TLX

    # Generated from #{inspect(source_module)}
    # Reactor workflow: #{length(steps)} steps, #{length(inputs)} inputs, return: #{result[:return]}

    defspec #{spec_name}Spec do
    #{Enum.join(variables, "\n")}

    #{Enum.join(actions, "\n\n")}

      # Invariant: steps execute in dependency order
      # TODO: Add ordering invariants based on the dependency graph

      # Liveness: reactor eventually completes
      # property :eventually_completes, always(eventually(e(#{result[:return]}_status == :completed)))
    end
    """

    format_source(source)
  end

  @doc """
  Generate a TLX spec skeleton from a Broadway pipeline.

  Accepts an extraction result map from `TLX.Extractor.Broadway` with
  `:producers`, `:processors`, `:batchers`.
  """
  def from_broadway(spec_name, source_module, result) do
    processors = result[:processors] || []
    batchers = result[:batchers] || []

    variables =
      ["  # Pipeline stage variables"] ++
        Enum.map(processors, fn p ->
          "  variable :#{p.name}_in_flight, 0"
        end) ++
        Enum.map(batchers, fn b ->
          "  variable :#{b.name}_batch_count, 0"
        end)

    processor_actions =
      Enum.map(processors, fn p ->
        """
          action :#{p.name}_process do
            guard e(#{p.name}_in_flight < #{p.concurrency})
            next :#{p.name}_in_flight, e(#{p.name}_in_flight + 1)
          end

          action :#{p.name}_complete do
            guard e(#{p.name}_in_flight > 0)
            next :#{p.name}_in_flight, e(#{p.name}_in_flight - 1)
          end\
        """
      end)

    batcher_actions =
      Enum.map(batchers, fn b ->
        """
          action :#{b.name}_accumulate do
            guard e(#{b.name}_batch_count < #{b.batch_size})
            next :#{b.name}_batch_count, e(#{b.name}_batch_count + 1)
          end

          action :#{b.name}_flush do
            guard e(#{b.name}_batch_count > 0)
            next :#{b.name}_batch_count, 0
          end\
        """
      end)

    invariants =
      Enum.map(processors, fn p ->
        "  invariant :#{p.name}_bounded, e(#{p.name}_in_flight >= 0 and #{p.name}_in_flight <= #{p.concurrency})"
      end) ++
        Enum.map(batchers, fn b ->
          "  invariant :#{b.name}_bounded, e(#{b.name}_batch_count >= 0 and #{b.name}_batch_count <= #{b.batch_size})"
        end)

    source = """
    import TLX

    # Generated from #{inspect(source_module)}
    # Broadway pipeline: #{length(processors)} processors, #{length(batchers)} batchers

    defspec #{spec_name}Spec do
    #{Enum.join(variables, "\n")}

    #{Enum.join(processor_actions ++ batcher_actions, "\n\n")}

    #{Enum.join(invariants, "\n")}
    end
    """

    format_source(source)
  end

  @doc """
  Generate a TLX spec skeleton from LiveView callback info.

  Accepts an extraction result map from `TLX.Extractor.LiveView` with
  `:fields`, `:events`, `:infos`. Delegates to `from_gen_server/3`
  since both share the multi-field state model.
  """
  def from_live_view(spec_name, source_module, result) do
    # LiveView events map to GenServer calls for codegen purposes
    adapted = %{
      fields: result[:fields] || [],
      calls: result[:events] || [],
      casts: result[:infos] || [],
      infos: []
    }

    from_gen_server(spec_name, source_module, adapted)
  end

  @doc """
  Generate a TLX spec skeleton from GenServer callback info.

  Accepts an extraction result map from `TLX.Extractor.GenServer` with
  `:fields`, `:calls`, `:casts`, `:infos`.
  """
  def from_gen_server(spec_name, source_module, result) do
    fields = result[:fields] || []
    all_handlers = (result[:calls] || []) ++ (result[:casts] || []) ++ (result[:infos] || [])

    variables =
      case fields do
        [] ->
          "  # No fields detected from init/1 — add variables manually\n"

        _ ->
          fields
          |> Enum.map_join("\n", fn {name, default} ->
            "  variable :#{name}#{term_argument(default)}"
          end)
      end

    actions =
      case all_handlers do
        [] ->
          "  # No callbacks detected — add actions manually\n"

        _ ->
          all_handlers
          |> Enum.map_join("\n\n", fn handler ->
            emit_gen_server_action(handler, fields)
          end)
      end

    source = """
    import TLX

    # Generated from #{inspect(source_module)}
    # Review and complete invariants and properties.

    defspec #{spec_name}Spec do
    #{variables}

    #{actions}

      # TODO: Add invariants
      # invariant :my_invariant, e(...)

      # TODO: Add properties
      # property :my_property, always(eventually(e(...)))
    end
    """

    format_source(source)
  end

  defp emit_gen_server_action(handler, _fields) do
    confidence_comment =
      if handler[:confidence] && handler.confidence != :high,
        do: "  # confidence: #{handler.confidence}\n",
        else: ""

    next_lines =
      case handler.next do
        [] ->
          "    # TODO: no field changes detected\n    next :state, :state"

        pairs ->
          pairs
          |> Enum.map_join("\n", fn {field, value} ->
            "    next :#{field}, #{inspect(value)}"
          end)
      end

    guard_line =
      case handler.guard do
        [] ->
          ""

        pairs ->
          conds =
            pairs
            |> Enum.map_join(" and ", fn {field, value} ->
              "#{field} == #{inspect(value)}"
            end)

          "    guard e(#{conds})\n"
      end

    """
    #{confidence_comment}  action :#{handler.name} do
    #{guard_line}#{next_lines}
      end\
    """
  end

  # Every spec extends the first two, and Integers extends Naturals.
  defp emit_extends(modules) do
    case modules -- ~w(Integers FiniteSets Naturals) do
      [] -> nil
      modules -> "  extends [#{Enum.map_join(modules, ", ", &":#{name!(&1)}")}]\n"
    end
  end

  # --- Variable emission ---

  defp emit_variables([], _defaults), do: nil

  defp emit_variables(vars, defaults) do
    Enum.map_join(vars, "\n", fn var ->
      default = Map.get(defaults, var)
      default_str = if default, do: default_argument(default), else: ""
      "  variable :#{name!(var)}#{default_str}"
    end) <> "\n"
  end

  defp emit_constants([]), do: nil

  defp emit_constants(consts) do
    Enum.map_join(consts, "\n", &"  constant :#{name!(&1)}") <> "\n"
  end

  # --- Process emission ---

  defp emit_processes([]), do: nil

  defp emit_processes(processes) do
    Enum.map_join(processes, "\n\n", &emit_single_process/1) <> "\n"
  end

  defp emit_single_process(proc) do
    actions = emit_process_actions(proc[:actions] || [])

    vars =
      (proc[:variables] || [])
      |> Enum.map_join("\n", fn v ->
        default = if v[:default], do: default_argument(v[:default]), else: ""
        "    variable :#{name!(v[:name])}#{default}"
      end)

    [
      "  process :#{name!(proc.name)} do",
      "    " <> set_line(proc),
      if(vars != "", do: vars, else: nil),
      actions,
      "  end"
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join("\n")
  end

  defp set_line(process) do
    case process[:set_ast] do
      nil -> "set :#{name!(process[:set] || "unknown")}"
      ast -> "set #{set_argument(ast)}"
    end
  end

  # A name is a constant or a variable. `e(...)` quotes anything else.
  defp set_argument({name, [], nil}), do: ":#{name!(Atom.to_string(name))}"
  defp set_argument(name) when is_atom(name), do: ":#{name!(Atom.to_string(name))}"
  defp set_argument(ast), do: "e(#{Macro.to_string(ast)})"

  defp emit_initial([]), do: nil

  defp emit_initial(constraints) do
    lines =
      Enum.map(constraints, fn
        %{ast: nil, expr: text} -> "    " <> not_imported("initial constraint", text)
        %{ast: ast} -> "    constraint e(#{Macro.to_string(ast)})"
      end)

    Enum.join(["  initial do" | lines] ++ ["  end\n"], "\n")
  end

  defp emit_process_actions(actions) do
    Enum.map_join(actions, "\n\n", fn action ->
      emit_action(action, "    ")
    end)
  end

  # --- Action emission ---

  defp emit_actions([]), do: nil

  defp emit_actions(actions) do
    Enum.map_join(actions, "\n\n", fn action ->
      emit_action(action, "  ")
    end) <> "\n"
  end

  defp emit_action(%{name: name} = action, indent) do
    inner = indent <> "  "

    lines =
      ["#{indent}action :#{name!(name)} do"] ++
        emit_fairness(action[:fairness], inner) ++
        emit_guard("await", action, inner) ++
        emit_transitions(action, indent) ++
        Enum.map(Map.get(action, :branches, []), &emit_branch(&1, inner)) ++
        ["#{indent}end"]

    Enum.join(lines, "\n")
  end

  defp emit_fairness(nil, _indent), do: []

  defp emit_fairness(kind, indent) when kind in [:weak, :strong],
    do: ["#{indent}fairness :#{kind}"]

  # TLX nests the picks of an action, so the last one sees the values of the others.
  defp emit_transitions(action, indent) do
    transitions = Map.get(action, :transitions, [])

    case Map.get(action, :picks, []) do
      [] ->
        Enum.map(transitions, &emit_transition(&1, indent))

      picks ->
        {last, others} = List.pop_at(picks, -1)

        Enum.map(others, &emit_pick(&1, [], indent <> "  ")) ++
          [emit_pick(last, transitions, indent <> "  ")]
    end
  end

  defp emit_pick(%{name: name, ast: nil, expr: text}, transitions, indent) do
    lines = [indent <> not_imported("choice of #{name!(name)}", text)]

    Enum.join(
      lines ++ Enum.map(transitions, &emit_transition(&1, String.slice(indent, 2..-1//1))),
      "\n"
    )
  end

  defp emit_pick(%{name: name, ast: ast}, transitions, indent) do
    lines = Enum.map(transitions, &emit_transition(&1, indent))

    Enum.join(
      ["#{indent}pick :#{name!(name)}, #{set_argument(ast)} do"] ++ lines ++ ["#{indent}end"],
      "\n"
    )
  end

  defp emit_branch(branch, indent) do
    lines =
      ["#{indent}branch :#{name!(branch.name)} do"] ++
        emit_guard("guard", branch, indent <> "  ") ++
        Enum.map(branch.transitions, &emit_transition(&1, indent)) ++ ["#{indent}end"]

    Enum.join(lines, "\n")
  end

  defp emit_guard(call, %{guard_ast: ast}, indent) when not is_nil(ast),
    do: ["#{indent}#{call} e(#{Macro.to_string(ast)})"]

  defp emit_guard(call, %{guard: guard}, indent) when not is_nil(guard),
    do: [indent <> imported("guard", guard, &"#{call} e(#{&1})")]

  defp emit_guard(_call, _action, _indent), do: []

  defp emit_transition(%{variable: var, ast: ast}, indent) when not is_nil(ast),
    do: indent <> "  " <> next_call(var, Macro.to_string(ast))

  defp emit_transition(%{variable: var, expr: expr}, indent) do
    name!(var)
    indent <> "  " <> imported("next value of #{var}", expr, &next_call(var, &1))
  end

  defp next_call(var, source) do
    if simple_literal?(source),
      do: "next :#{name!(var)}, #{source}",
      else: "next :#{name!(var)}, e(#{source})"
  end

  # --- Invariant emission ---

  defp emit_invariants([]), do: nil

  defp emit_invariants(invariants) do
    Enum.map_join(invariants, "\n", &emit_invariant/1) <> "\n"
  end

  defp emit_invariant(%{name: name, ast: ast}) when not is_nil(ast) do
    "  invariant :#{name!(name)}, e(#{Macro.to_string(ast)})"
  end

  defp emit_invariant(%{name: name, expr: expr}) do
    name!(name)
    "  " <> imported("invariant #{name}", expr, &"invariant :#{name}, e(#{&1})")
  end

  # --- Property emission ---

  defp emit_properties([]), do: nil

  defp emit_properties(properties) do
    Enum.map_join(properties, "\n", &emit_property/1) <> "\n"
  end

  defp emit_property(%{name: name, ast: ast}) when not is_nil(ast) do
    "  property :#{name!(name)}, #{render_property_body(ast)}"
  end

  defp emit_property(%{name: name, expr: expr}) do
    name!(name)
    "  " <> imported("property #{name}", expr, &"property :#{name}, e(#{&1})")
  end

  # Render a property body in the canonical form: outer temporal
  # constructors and binders appear as direct calls, with `e(...)`
  # wrapping the innermost non-constructor predicate. Matches the
  # pattern users typically hand-write.
  defp render_property_body({op, [], [inner]}) when op in [:always, :eventually] do
    "#{op}(#{render_property_body(inner)})"
  end

  defp render_property_body({op, [], [left, right]})
       when op in [:leads_to, :until, :weak_until] do
    "#{op}(#{render_property_body(left)}, #{render_property_body(right)})"
  end

  # Sprint 67 — binders at property root: forall / exists / choose.
  # Bounded form peels the same way temporal operators do.
  defp render_property_body({op, [], [var, set, body]})
       when op in [:forall, :exists, :choose] and is_atom(var) and not is_nil(set) do
    "#{op}(#{inspect(var)}, #{render_property_body(set)}, #{render_property_body(body)})"
  end

  # Unbounded form (Sprint 64) — no DSL 2-arg binder exists, so wrap
  # the whole AST in `e(...)`. The macro captures it verbatim.
  defp render_property_body({op, [], [_var, nil, _body]} = ast)
       when op in [:forall, :exists, :choose] do
    "e(#{Macro.to_string(ast)})"
  end

  defp render_property_body(other) do
    "e(#{Macro.to_string(other)})"
  end

  # --- Expression translation ---

  @doc """
  Translate a TLA+ expression string to Elixir syntax.
  """
  def tla_to_elixir(expr) do
    expr
    |> String.replace(" /\\ ", " and ")
    |> String.replace(" \\/ ", " or ")
    |> String.replace("~(", "not (")
    |> String.replace("TRUE", "true")
    |> String.replace("FALSE", "false")
    |> String.replace(~r/(\w+) = (\w+)/, "\\1 == \\2")
    |> String.replace(" # ", " != ")
  end

  # --- Text from the imported file ---
  #
  # It must never become code that runs when the generated spec is compiled. An
  # expression is parsed and printed again, and stays inside `e(...)`, which
  # quotes it. Anything else becomes a comment.

  defp imported(what, text, build) do
    case elixir_source(text) do
      {:ok, source} -> build.(source)
      :error -> not_imported(what, text)
    end
  end

  defp emit_not_imported(texts),
    do:
      Enum.map(texts, fn
        {what, text} -> "  " <> not_imported(what, text)
        text -> "  " <> not_imported("definition", text)
      end)

  defp not_imported(what, text),
    do: "# #{what} not imported: #{inspect(text, printable_limit: :infinity)}"

  defp elixir_source(text) do
    translated = tla_to_elixir(text)

    # After a #, Elixir would ignore the rest of the text.
    with false <- String.contains?(translated, "#"),
         {:ok, ast} <- Code.string_to_quoted(translated, emit_warnings: false),
         true <- expression?(ast) do
      {:ok, Macro.to_string(ast)}
    else
      _ -> :error
    end
  end

  @operators ~w(and or not == != < > <= >= + - * / ** in)a
  @not_functions ~w(fn quote unquote unquote_splicing)a

  defp expression?({name, _, context}) when is_atom(name) and is_atom(context), do: true

  defp expression?({name, _, args}) when is_atom(name) and is_list(args) do
    (name in @operators or
       (name not in @not_functions and Atom.to_string(name) =~ ~r/\A[A-Za-z]\w*\z/)) and
      expression?(args)
  end

  defp expression?(list) when is_list(list), do: Enum.all?(list, &expression?/1)
  defp expression?({left, right}), do: expression?(left) and expression?(right)
  defp expression?(term), do: is_atom(term) or is_number(term) or is_binary(term)

  defp name!(name) do
    if is_binary(name) and name =~ ~r/\A[A-Za-z_]\w*\z/,
      do: name,
      else: raise(ArgumentError, "cannot import #{inspect(name)}: it is not a name")
  end

  # --- Helpers ---

  defp parse_init_defaults(init_clauses) do
    init_clauses
    |> Enum.flat_map(fn clause ->
      case Regex.run(~r/(\w+) = (.+)/, clause) do
        [_, var, val] -> [{var, val}]
        _ -> []
      end
    end)
    |> Map.new()
  end

  # Builds a term and prints it, so that text from the imported file never
  # becomes code. A value that is not a plain literal is left to the author.
  defp default_argument(text) do
    case parse_default(String.trim(text)) do
      {:ok, term} -> term_argument(term)
      :error -> " " <> not_imported("initial value", text)
    end
  end

  # As a second argument, Elixir takes [] for an empty list of options.
  defp term_argument([]), do: ", default: []"
  defp term_argument(term), do: ", #{inspect(term, limit: :infinity)}"

  # Written as a function, because compiled patterns cannot be module attributes
  defp default_literals do
    [
      {~r/\A(-?\d+)\z/, :integer},
      {~r/\A"([^"\\]*)"\z/, :string},
      # Atoms are bare names.
      {~r/\A([A-Za-z_]\w*)\z/, :atom},
      {~r/\A<<(.*)>>\z/s, :list},
      {~r/\A\{(.*)\}\z/s, :set},
      # The empty function, as TLX emits it
      {~r/\A\[\w+ \\in \{\} \|-> 0()\]\z/, :empty_map},
      {~r/\A\[(.*)\]\z/s, :record},
      {~r/\A\((.*:>.*)\)\z/s, :map}
    ]
  end

  defp parse_default(text) when text in ["TRUE", "true"], do: {:ok, true}
  defp parse_default(text) when text in ["FALSE", "false"], do: {:ok, false}
  defp parse_default("nil"), do: {:ok, nil}

  defp parse_default(text) do
    Enum.find_value(default_literals(), :error, fn {pattern, kind} ->
      with [_ | groups] <- Regex.run(pattern, text), do: build_default(kind, List.last(groups))
    end)
  end

  defp build_default(:integer, text), do: {:ok, String.to_integer(text)}
  defp build_default(:string, text), do: {:ok, text}
  defp build_default(:atom, text), do: {:ok, String.to_atom(text)}
  defp build_default(:list, inner), do: parse_elements(inner)

  defp build_default(:set, inner) do
    with {:ok, list} <- parse_elements(inner), do: {:ok, MapSet.new(list)}
  end

  defp build_default(:empty_map, _text), do: {:ok, %{}}

  # [a |-> 1, b |-> 2]
  defp build_default(:record, inner) do
    parse_pairs(inner, ",", "|->", fn key ->
      if key =~ ~r/\A\w+\z/, do: {:ok, String.to_atom(key)}, else: :error
    end)
  end

  # (1 :> 0 @@ 2 :> 0)
  defp build_default(:map, inner), do: parse_pairs(inner, "@@", ":>", &parse_default/1)

  defp parse_pairs(text, separator, arrow, parse_key) do
    pairs =
      for pair <- Text.split(text, separator) do
        with {key, value} <- Text.cut(pair, arrow),
             {:ok, key} <- parse_key.(String.trim(key)),
             {:ok, value} <- parse_default(String.trim(value)),
             do: {key, value}
      end

    if Enum.all?(pairs, &match?({_, _}, &1)), do: {:ok, Map.new(pairs)}, else: :error
  end

  defp parse_elements(inner) do
    case String.trim(inner) do
      "" ->
        {:ok, []}

      inner ->
        parsed = inner |> Text.split(",") |> Enum.map(&parse_default/1)
        if :error in parsed, do: :error, else: {:ok, Enum.map(parsed, &elem(&1, 1))}
    end
  end

  defp simple_literal?(expr), do: Regex.match?(~r/\A(\d+|true|false|:[a-z_]+)\z/, expr)

  defp format_source(source) do
    Code.format_string!(source, line_length: 98)
    |> IO.iodata_to_binary()
  rescue
    _ -> source
  end
end
