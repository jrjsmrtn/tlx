# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.Format do
  @moduledoc """
  Shared AST formatting parameterized by symbol tables.

  Each emitter provides a symbol map that controls output syntax
  (e.g., `/\\` vs `∧` vs `and` for conjunction). The structural
  logic — walking the AST, handling operators, formatting literals —
  lives here once.

  An operand gets brackets unless it clearly needs none (see `operand/4`). The
  brackets do not rely on the precedence table of TLA+, which has conflicts.
  """

  @tla_symbols %{
    and: "/\\",
    or: "\\/",
    not: "~",
    eq: "=",
    neq: "#",
    gte: ">=",
    lte: "<=",
    gt: ">",
    lt: "<",
    plus: "+",
    minus: "-",
    mul: "*",
    div: "\\div",
    mod: "%",
    pow: "^",
    true: "TRUE",
    false: "FALSE",
    atom: :unquoted,
    forall: "\\A",
    exists: "\\E",
    member: "\\in",
    # `(a :> 1)`, not `[a |-> 1]`: the keys of a TLA+ record are strings (ADR-0022)
    atom_keys: :model_values
  }

  @unicode_symbols %{
    and: "∧",
    or: "∨",
    not: "¬",
    eq: "=",
    neq: "≠",
    gte: "≥",
    lte: "≤",
    gt: ">",
    lt: "<",
    plus: "+",
    minus: "-",
    mul: "×",
    div: "÷",
    mod: "mod",
    pow: "^",
    true: "TRUE",
    false: "FALSE",
    atom: :unquoted,
    forall: "∀",
    exists: "∃",
    member: "∈",
    atom_keys: :fields
  }

  # Elixir prints quoted code itself. This is for plain values.
  @elixir_symbols %{true: "true", false: "false", atom: :elixir, atom_keys: :fields}

  # {symbol, the kind of operator}
  @binary %{
    and: {:and, :logic},
    or: {:or, :logic},
    >=: {:gte, :comparison},
    <=: {:lte, :comparison},
    >: {:gt, :comparison},
    <: {:lt, :comparison},
    ==: {:eq, :comparison},
    !=: {:neq, :comparison},
    +: {:plus, :arithmetic},
    -: {:minus, :arithmetic},
    *: {:mul, :arithmetic},
    div: {:div, :arithmetic},
    rem: {:mod, :arithmetic},
    **: {:pow, :arithmetic}
  }

  @doc "TLA+ symbol table"
  def tla_symbols, do: @tla_symbols

  @doc "Unicode symbol table"
  def unicode_symbols, do: @unicode_symbols

  @doc "Elixir symbol table"
  def elixir_symbols, do: @elixir_symbols

  @doc """
  Format an Elixir AST node into a string using the given symbol table.
  """
  # `e(...)` macro call AST — appears when `e()` is nested inside another
  # `e()` (e.g. `e(forall(:v, set, e(inner)))`). The outer `e/1` captures
  # the whole body as escaped AST before the inner `e/1` expands, so at
  # emit time the inner call is still `{:e, meta, [arg]}`. Unwrap it.
  def format_ast(ast, %{atom: :elixir}), do: elixir_source(ast)

  def format_ast({:e, _meta, [arg]}, s), do: format_ast(arg, s)
  def format_ast({:expr, arg}, s), do: format_ast(arg, s)

  # First, because a variable can have the name of a function, such as `range`.
  # Quoted code gives a variable `nil` or a module as its context.
  def format_ast({name, meta, context}, _s)
      when is_atom(name) and is_list(meta) and context in [nil, Elixir],
      do: Atom.to_string(name)

  # Binary operators
  def format_ast({op, _, [l, r]}, s) when is_map_key(@binary, op) do
    {symbol, place} = @binary[op]
    left = operand(l, s, &format_ast/2, {place, :left, op})
    text = "#{left} #{s[symbol]} #{operand(r, s, &format_ast/2, place)}"
    if place == :logic, do: "(#{text})", else: text
  end

  def format_ast({:not, _, [inner]}, s), do: "#{s.not}(#{format_ast(inner, s)})"
  def format_ast({:-, _, [x]}, s), do: "#{s.minus}#{operand(x, s, &format_ast/2, :arithmetic)}"

  # Quantifiers
  def format_ast({:forall, var, set, inner}, s) do
    "#{s.forall} #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_expr/2)} : #{format_expr(inner, s)}"
  end

  def format_ast({:exists, var, set, inner}, s) do
    "#{s.exists} #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_expr/2)} : #{format_expr(inner, s)}"
  end

  # Quantifiers — 3-tuple AST form from e(forall(...)) / e(exists(...)) capture.
  # Unbounded form (from parser Sprint 64): set is `nil`, omit `\in S`.
  def format_ast({:forall, meta, [var, nil, inner]}, s) when is_list(meta) do
    "#{s.forall} #{Atom.to_string(var)} : #{format_ast(inner, s)}"
  end

  def format_ast({:exists, meta, [var, nil, inner]}, s) when is_list(meta) do
    "#{s.exists} #{Atom.to_string(var)} : #{format_ast(inner, s)}"
  end

  def format_ast({:forall, meta, [var, set, inner]}, s) when is_list(meta) do
    "#{s.forall} #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_ast/2)} : #{format_ast(inner, s)}"
  end

  def format_ast({:exists, meta, [var, set, inner]}, s) when is_list(meta) do
    "#{s.exists} #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_ast/2)} : #{format_ast(inner, s)}"
  end

  # IF/THEN/ELSE — 4-tuple from ite/3 function call
  def format_ast({:ite, cond, then_expr, else_expr}, s) do
    "IF #{format_expr(cond, s)} THEN #{format_expr(then_expr, s)} ELSE #{format_expr(else_expr, s)}"
  end

  # IF/THEN/ELSE — 3-tuple AST form from e(ite(...)) capture
  def format_ast({:ite, _meta, [cond, then_expr, else_expr]}, s) do
    "IF #{format_ast(cond, s)} THEN #{format_ast(then_expr, s)} ELSE #{format_ast(else_expr, s)}"
  end

  # IF/THEN/ELSE — Elixir `if` AST from e(if cond, do: x, else: y)
  def format_ast({:if, _meta, [cond, [do: then_expr, else: else_expr]]}, s) do
    "IF #{format_ast(cond, s)} THEN #{format_ast(then_expr, s)} ELSE #{format_ast(else_expr, s)}"
  end

  # LET/IN — 4-tuple from let_in/3 function call
  def format_ast({:let_in, var, binding, body}, s) do
    "LET #{Atom.to_string(var)} == #{format_expr(binding, s)} IN #{format_expr(body, s)}"
  end

  # LET/IN — 3-tuple AST form from e(let_in(...)) capture
  def format_ast({:let_in, _meta, [var, binding, body]}, s) do
    "LET #{Atom.to_string(var)} == #{format_ast(binding, s)} IN #{format_ast(body, s)}"
  end

  # Function application — 3-tuple AST form (from e(at(...))) must come first
  def format_ast({:at, meta, [f, x]}, s) when is_list(meta),
    do: "#{operand(f, s, &format_ast/2, :closed)}[#{format_ast(x, s)}]"

  # Function application — from direct at/2 call
  def format_ast({:at, f, x}, s),
    do: "#{operand(f, s, &format_expr/2, :closed)}[#{format_expr(x, s)}]"

  # Functional update (EXCEPT)
  def format_ast({:except, f, x, v}, s),
    do:
      "[#{operand(f, s, &format_expr/2, :closed)} EXCEPT ![#{format_expr(x, s)}] = #{format_expr(v, s)}]"

  def format_ast({:except, meta, [f, x, v]}, s) when is_list(meta),
    do:
      "[#{operand(f, s, &format_ast/2, :closed)} EXCEPT ![#{format_ast(x, s)}] = #{format_ast(v, s)}]"

  # CHOOSE — unbounded form (Sprint 64) uses `nil` set sentinel
  def format_ast({:choose, meta, [var, nil, inner]}, s) when is_list(meta),
    do: "CHOOSE #{Atom.to_string(var)} : #{format_ast(inner, s)}"

  def format_ast({:choose, var, set, inner}, s),
    do:
      "CHOOSE #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_expr/2)} : #{format_expr(inner, s)}"

  def format_ast({:choose, meta, [var, set, inner]}, s) when is_list(meta),
    do:
      "CHOOSE #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_ast/2)} : #{format_ast(inner, s)}"

  # Set comprehension (filter)
  def format_ast({:filter, var, set, inner}, s),
    do:
      "{#{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_expr/2)} : #{format_expr(inner, s)}}"

  def format_ast({:filter, meta, [var, set, inner]}, s) when is_list(meta),
    do:
      "{#{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_ast/2)} : #{format_ast(inner, s)}}"

  # CASE expression
  def format_ast({:case_of, clauses}, s) when is_list(clauses) do
    fmt = &operand(&1, s, fn ast, s -> format_expr(ast, s) end, :case)

    Enum.map_join(clauses, " [] ", &format_case_clause(&1, fmt))
    |> then(&"CASE #{&1}")
  end

  def format_ast({:case_of, meta, [clauses]}, s) when is_list(meta) and is_list(clauses) do
    fmt = &operand(&1, s, fn ast, s -> format_ast(ast, s) end, :case)

    Enum.map_join(clauses, " [] ", &format_case_clause(&1, fmt))
    |> then(&"CASE #{&1}")
  end

  # DOMAIN
  def format_ast({:domain, f}, s), do: "DOMAIN #{operand(f, s, &format_expr/2, :closed)}"

  def format_ast({:domain, meta, [f]}, s) when is_list(meta),
    do: "DOMAIN #{operand(f, s, &format_ast/2, :closed)}"

  # Record construction
  def format_ast({:record, pairs}, s) when is_list(pairs),
    do: format_record(pairs, s, &format_expr/2)

  def format_ast({:record, meta, [pairs]}, s) when is_list(meta) and is_list(pairs),
    do: format_record(pairs, s, &format_ast/2)

  # Multi-key EXCEPT — guarded AST form first.
  # The DSL form below matches any 3-tuple, so it shadowed this clause and fed
  # `[f, pairs]` in as the pair list. Imported `{:except_many, [], [f, pairs]}`
  # (TLX.Importer.ExprParser) never reached the right branch.
  def format_ast({:except_many, meta, [f, pairs]}, s) when is_list(meta) and is_list(pairs) do
    updates =
      Enum.map_join(pairs, ", ", fn {k, v} ->
        "![#{format_ast(k, s)}] = #{format_ast(v, s)}"
      end)

    "[#{operand(f, s, &format_ast/2, :closed)} EXCEPT #{updates}]"
  end

  def format_ast({:except_many, f, pairs}, s) when is_list(pairs) do
    updates =
      Enum.map_join(pairs, ", ", fn {k, v} ->
        "![#{format_expr(k, s)}] = #{format_expr(v, s)}"
      end)

    "[#{operand(f, s, &format_expr/2, :closed)} EXCEPT #{updates}]"
  end

  # Implication / Equivalence — guarded AST form first
  def format_ast({:implies, meta, [p, q]}, s) when is_list(meta),
    do: "(#{operand(p, s, &format_ast/2, :logic)} => #{operand(q, s, &format_ast/2, :logic)})"

  def format_ast({:implies, p, q}, s),
    do: "(#{operand(p, s, &format_expr/2, :logic)} => #{operand(q, s, &format_expr/2, :logic)})"

  def format_ast({:equiv, meta, [p, q]}, s) when is_list(meta),
    do: "(#{operand(p, s, &format_ast/2, :logic)} <=> #{operand(q, s, &format_ast/2, :logic)})"

  def format_ast({:equiv, p, q}, s),
    do: "(#{operand(p, s, &format_expr/2, :logic)} <=> #{operand(q, s, &format_expr/2, :logic)})"

  # Range set — guarded AST form first
  def format_ast({:range, meta, [a, b]}, s) when is_list(meta),
    do: "#{operand(a, s, &format_ast/2, :range)}..#{operand(b, s, &format_ast/2, :range)}"

  def format_ast({:range, a, b}, s),
    do: "#{operand(a, s, &format_expr/2, :range)}..#{operand(b, s, &format_expr/2, :range)}"

  # Sequence operations — AST capture forms (from e(len(...)) etc.)
  # Function names in AST: :len, :append, :head, :tail, :sub_seq
  def format_ast({:len, meta, [s_expr]}, s) when is_list(meta),
    do: "Len(#{format_ast(s_expr, s)})"

  def format_ast({:append, meta, [seq, x]}, s) when is_list(meta),
    do: "Append(#{format_ast(seq, s)}, #{format_ast(x, s)})"

  def format_ast({:head, meta, [s_expr]}, s) when is_list(meta),
    do: "Head(#{format_ast(s_expr, s)})"

  def format_ast({:tail, meta, [s_expr]}, s) when is_list(meta),
    do: "Tail(#{format_ast(s_expr, s)})"

  def format_ast({:sub_seq, meta, [seq, m, n]}, s) when is_list(meta),
    do: "SubSeq(#{format_ast(seq, s)}, #{format_ast(m, s)}, #{format_ast(n, s)})"

  # Sequence operations — direct function call forms ({:seq_*, ...})
  def format_ast({:seq_len, s_expr}, s), do: "Len(#{format_expr(s_expr, s)})"

  def format_ast({:seq_append, seq, x}, s),
    do: "Append(#{format_expr(seq, s)}, #{format_expr(x, s)})"

  def format_ast({:seq_head, s_expr}, s), do: "Head(#{format_expr(s_expr, s)})"
  def format_ast({:seq_tail, s_expr}, s), do: "Tail(#{format_expr(s_expr, s)})"

  def format_ast({:seq_sub_seq, seq, m, n}, s),
    do: "SubSeq(#{format_expr(seq, s)}, #{format_expr(m, s)}, #{format_expr(n, s)})"

  # Set operations — AST capture form: {:op, metadata, [args...]}
  # Metadata is always a keyword list; must come before variable reference catch-all
  def format_ast({:union, meta, [a, b]}, s) when is_list(meta),
    do: "(#{set_operand(a, s, &format_ast/2)} \\union #{set_operand(b, s, &format_ast/2)})"

  def format_ast({:intersect, meta, [a, b]}, s) when is_list(meta),
    do: "(#{set_operand(a, s, &format_ast/2)} \\intersect #{set_operand(b, s, &format_ast/2)})"

  def format_ast({:subset, meta, [a, b]}, s) when is_list(meta),
    do: "(#{set_operand(a, s, &format_ast/2)} \\subseteq #{set_operand(b, s, &format_ast/2)})"

  def format_ast({:in_set, meta, [a, b]}, s) when is_list(meta),
    do:
      "#{operand(a, s, &format_ast/2, :comparison)} #{s.member} #{set_operand(b, s, &format_ast/2, :comparison)}"

  def format_ast({:cardinality, meta, [set]}, s) when is_list(meta),
    do: "Cardinality(#{format_set(set, s, &format_ast/2)})"

  def format_ast({:set_of, meta, [elements]}, s) when is_list(meta) and is_list(elements),
    do: format_elements(elements, s, &format_ast/2)

  # Set operations — 2-element tuple forms from direct function calls
  def format_ast({:cardinality, set}, s), do: "Cardinality(#{format_set(set, s, &format_expr/2)})"

  def format_ast({:set_of, elements}, s) when is_list(elements),
    do: format_elements(elements, s, &format_expr/2)

  # Set difference — AST form and direct call form
  def format_ast({:difference, meta, [a, b]}, s) when is_list(meta),
    do: "(#{set_operand(a, s, &format_ast/2)} \\ #{set_operand(b, s, &format_ast/2)})"

  def format_ast({:difference, a, b}, s),
    do: "(#{set_operand(a, s, &format_expr/2)} \\ #{set_operand(b, s, &format_expr/2)})"

  # Set image / set_map — {expr : var \in set}
  def format_ast({:set_map, meta, [var, set, inner]}, s) when is_list(meta),
    do:
      "{#{operand(inner, s, &format_ast/2, :before_colon)} : #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_ast/2)}}"

  def format_ast({:set_map, var, set, inner}, s),
    do:
      "{#{operand(inner, s, &format_expr/2, :before_colon)} : #{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_expr/2)}}"

  # Power set — SUBSET s
  def format_ast({:power_set, meta, [set]}, s) when is_list(meta),
    do: "SUBSET #{set_operand(set, s, &format_ast/2, :closed)}"

  def format_ast({:power_set, set}, s),
    do: "SUBSET #{set_operand(set, s, &format_expr/2, :closed)}"

  # Distributed union — UNION s (flatten set of sets)
  def format_ast({:distributed_union, meta, [set]}, s) when is_list(meta),
    do: "UNION #{set_operand(set, s, &format_ast/2, :closed)}"

  def format_ast({:distributed_union, set}, s),
    do: "UNION #{set_operand(set, s, &format_expr/2, :closed)}"

  # Sequence concatenation — s \o t
  def format_ast({:concat, meta, [l, r]}, s) when is_list(meta),
    do: "(#{operand(l, s, &format_ast/2, :set)} \\o #{operand(r, s, &format_ast/2, :set)})"

  def format_ast({:seq_concat, l, r}, s),
    do: "(#{operand(l, s, &format_expr/2, :set)} \\o #{operand(r, s, &format_expr/2, :set)})"

  # Seq(s) — type of finite sequences over s
  def format_ast({:seq_set, meta, [set]}, s) when is_list(meta),
    do: "Seq(#{format_set(set, s, &format_ast/2)})"

  def format_ast({:seq_set, set}, s), do: "Seq(#{format_set(set, s, &format_expr/2)})"

  # SelectSeq — filter a sequence via a LAMBDA predicate
  def format_ast({:select_seq, meta, [var, seq, pred]}, s) when is_list(meta),
    do: "SelectSeq(#{format_ast(seq, s)}, LAMBDA #{Atom.to_string(var)}: #{format_ast(pred, s)})"

  def format_ast({:seq_select, var, seq, pred}, s),
    do:
      "SelectSeq(#{format_expr(seq, s)}, LAMBDA #{Atom.to_string(var)}: #{format_expr(pred, s)})"

  # Tuple literal — <<a, b, c>>
  def format_ast({:tuple, meta, [elements]}, s) when is_list(meta) and is_list(elements),
    do: "<<#{Enum.map_join(elements, ", ", &format_ast(&1, s))}>>"

  def format_ast({:tuple, elements}, s) when is_list(elements),
    do: "<<#{Enum.map_join(elements, ", ", &format_expr(&1, s))}>>"

  # Function constructor — [var \in set |-> expr]
  def format_ast({:fn_of, meta, [var, set, expr]}, s) when is_list(meta),
    do:
      "[#{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_ast/2)} |-> #{format_ast(expr, s)}]"

  def format_ast({:fn_of, var, set, expr}, s),
    do:
      "[#{Atom.to_string(var)} #{s.member} #{format_pick_set(set, s, &format_expr/2)} |-> #{format_expr(expr, s)}]"

  # Function set (type) — [domain -> range]
  def format_ast({:fn_set, meta, [domain, range]}, s) when is_list(meta),
    do: "[#{format_ast(domain, s)} -> #{format_ast(range, s)}]"

  def format_ast({:fn_set, domain, range}, s),
    do: "[#{format_expr(domain, s)} -> #{format_expr(range, s)}]"

  # Cartesian product — (a \X b)
  def format_ast({:cross, meta, [a, b]}, s) when is_list(meta),
    do: "(#{set_operand(a, s, &format_ast/2)} \\X #{set_operand(b, s, &format_ast/2)})"

  def format_ast({:cross, a, b}, s),
    do: "(#{set_operand(a, s, &format_expr/2)} \\X #{set_operand(b, s, &format_expr/2)})"

  # A variable from a macro
  def format_ast({name, _meta, ctx}, _s) when is_atom(name) and is_atom(ctx),
    do: Atom.to_string(name)

  # Literals
  def format_ast(int, _s) when is_integer(int), do: Integer.to_string(int)
  def format_ast(true, s), do: s.true
  def format_ast(false, s), do: s.false
  def format_ast(atom, s) when is_atom(atom), do: format_atom(atom, s)
  def format_ast(list, s) when is_list(list), do: format_list(list, s, &format_ast/2)
  def format_ast(other, s), do: format_term(other, s)

  @doc """
  Format the set that `pick`, `forall` and similar range over. A bare atom there
  is the name of a set, in every output format.
  """
  def format_pick_set(set, s, format \\ &format_expr/2)

  def format_pick_set(set, %{atom: convention}, _format)
      when is_atom(set) and convention != :elixir,
      do: Atom.to_string(set)

  def format_pick_set(set, s, format), do: set_operand(set, s, format, :before_colon)

  @doc """
  Format the value in `x = value` or `x' = value`. Without brackets, a comparison
  there gives `x' = a = b`, which TLA+ does not accept.
  """
  def format_assigned(expr, s), do: operand(expr, s, &format_expr/2, :assigned)

  defp format_record([], s, _format), do: format_value(%{}, s)

  defp format_record(pairs, %{atom_keys: :fields} = s, format),
    do: "[#{Enum.map_join(pairs, ", ", fn {k, v} -> "#{k} |-> #{format.(v, s)}" end)}]"

  defp format_record(pairs, s, format) do
    pairs =
      Enum.map_join(pairs, " @@ ", fn {k, v} ->
        "#{format_value(k, s)} :> #{operand(v, s, format, :pair)}"
      end)

    "(#{pairs})"
  end

  # --- Brackets ---

  defp set_operand(set, s, format, place \\ :set) do
    text = format_set(set, s, format)
    if brackets?(kind(set), place), do: "(#{text})", else: text
  end

  # Writes an operand. `place` says what is around it. Too many brackets do no
  # harm, and a missing one changes the meaning.
  defp operand(ast, s, format, place) do
    text = format.(ast, s)
    if brackets?(kind(ast), place), do: "(#{text})", else: text
  end

  # Only these are left without brackets, apart from what has its own.
  defp brackets?(:closed, _place), do: false
  # `~b \in s` is `~(b \in s)`.
  defp brackets?(:not, place) when place in [:assigned, :before_colon, :case, :logic], do: false
  defp brackets?({:arithmetic, op}, {_, :left, op}) when op in [:+, :*], do: false
  defp brackets?(kind, {place, :left, _op}), do: brackets?(kind, place)
  defp brackets?(:comparison, :logic), do: false
  defp brackets?({:arithmetic, _}, place) when place in [:comparison, :range, :logic], do: false
  defp brackets?(kind, place) when kind in [:range, :prefix] and place == :comparison, do: false
  defp brackets?(kind, :assigned), do: kind == :comparison
  # Before the `:` of a set, `x \\in S` would name a bound variable.
  defp brackets?(kind, :before_colon), do: kind in [:open, :comparison]
  # A `CASE` inside another would take the arms that follow it.
  defp brackets?(kind, :case), do: kind == :open
  defp brackets?(_kind, _place), do: true

  @arithmetic [:+, :-, :*, :div, :rem, :**]
  @comparison [:==, :!=, :<, :<=, :>, :>=]
  # These reach as far to the right as they can.
  @open [:if, :ite, :let_in, :choose, :forall, :exists, :case_of]

  defp kind({:expr, ast}), do: kind(ast)
  defp kind({:e, _meta, [ast]}), do: kind(ast)
  defp kind({_, meta, context}) when is_list(meta) and context in [nil, Elixir], do: :closed
  defp kind({op, _, args}) when op in @arithmetic and is_list(args), do: {:arithmetic, op}
  defp kind({op, _, [_, _]}) when op in @comparison, do: :comparison
  defp kind({:not, _, [_]}), do: :not
  defp kind(number) when is_integer(number) and number < 0, do: {:arithmetic, :-}

  defp kind(term) when is_tuple(term) and tuple_size(term) > 1 do
    case elem(term, 0) do
      op when op in @open -> :open
      op when op in [:in_set, :member, :and_members] -> :comparison
      :range -> :range
      op when op in [:domain, :power_set, :distributed_union] -> :prefix
      _ -> :closed
    end
  end

  defp kind(_term), do: :closed

  # One line of Elixir
  defp elixir_source(ast) do
    ast
    |> Macro.prewalk(fn
      {:expr, inner} -> inner
      {:case_of, clauses} when is_list(clauses) -> {:case_of, [], [clauses]}
      # Elixir would print a block of several lines, or leave out the brackets of the
      # call. Without them, `if` takes the arguments that follow it.
      {:if, meta, args} when is_list(args) -> {:__if__, meta, args}
      {:do, value} -> {:__do__, value}
      {:else, value} -> {:__else__, value}
      other -> other
    end)
    |> Code.quoted_to_algebra()
    |> Inspect.Algebra.format(:infinity)
    |> IO.iodata_to_binary()
    |> String.replace("__do__:", "do:")
    |> String.replace("__else__:", "else:")
    |> String.replace("__if__(", "if(")
  end

  # Where TLA+ needs a set, a plain list means a set. Elsewhere it is a sequence.
  defp format_set(set, %{atom: :elixir} = s, format), do: format.(set, s)
  defp format_set({:expr, ast}, s, _format), do: format_set(ast, s, &format_ast/2)
  defp format_set({:e, _meta, [ast]}, s, _format), do: format_set(ast, s, &format_ast/2)

  defp format_set(list, s, format) when is_list(list),
    do: format_elements(list, s, format)

  defp format_set(set, s, format), do: format.(set, s)

  # `{x \in s, y}` would be a set filter.
  defp format_elements(elements, s, format),
    do: "{#{Enum.map_join(elements, ", ", &operand(&1, s, format, :before_colon))}}"

  defp format_list(list, %{atom: :elixir} = s, format),
    do: "[#{Enum.map_join(list, ", ", &format.(&1, s))}]"

  defp format_list(list, s, format),
    do: "<< #{Enum.map_join(list, ", ", &format.(&1, s))} >>"

  # Maps and sets written as plain Elixir terms
  defp format_term(%{} = term, %{atom: convention} = s) when convention != :elixir,
    do: format_value(term, s)

  defp format_term(other, _s), do: inspect(other)

  defp format_case_clause({:otherwise, expr}, fmt), do: "OTHER -> #{fmt.(expr)}"
  defp format_case_clause({cond, expr}, fmt), do: "#{fmt.(cond)} -> #{fmt.(expr)}"

  @doc """
  Format a high-level expression (may contain `{:expr, ast}` wrappers,
  `:member`, `:and_members`, etc.).
  """
  def format_expr({:expr, ast}, s), do: format_ast(ast, s)
  def format_expr({:forall, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:exists, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:ite, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:let_in, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:at, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:except, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:choose, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:filter, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:case_of, _} = q, s), do: format_ast(q, s)
  def format_expr({:domain, _} = q, s), do: format_ast(q, s)
  def format_expr({:record, _} = q, s), do: format_ast(q, s)
  def format_expr({:except_many, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:implies, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:equiv, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:range, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_len, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_append, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_head, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_tail, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_sub_seq, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_concat, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_set, _} = q, s), do: format_ast(q, s)
  def format_expr({:seq_select, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:difference, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:set_map, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:power_set, _} = q, s), do: format_ast(q, s)
  def format_expr({:distributed_union, _} = q, s), do: format_ast(q, s)
  def format_expr({:tuple, _} = q, s), do: format_ast(q, s)
  def format_expr({:fn_of, _, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:fn_set, _, _} = q, s), do: format_ast(q, s)
  def format_expr({:cross, _, _} = q, s), do: format_ast(q, s)

  def format_expr({:union, a, b}, s),
    do: "(#{set_operand(a, s, &format_expr/2)} \\union #{set_operand(b, s, &format_expr/2)})"

  def format_expr({:intersect, a, b}, s),
    do: "(#{set_operand(a, s, &format_expr/2)} \\intersect #{set_operand(b, s, &format_expr/2)})"

  def format_expr({:subset, a, b}, s),
    do: "(#{set_operand(a, s, &format_expr/2)} \\subseteq #{set_operand(b, s, &format_expr/2)})"

  def format_expr({:in_set, a, b}, s),
    do:
      "#{operand(a, s, &format_expr/2, :comparison)} #{s.member} #{set_operand(b, s, &format_expr/2, :comparison)}"

  def format_expr({:cardinality, set}, s),
    do: "Cardinality(#{format_set(set, s, &format_expr/2)})"

  def format_expr({:set_of, elements}, s) when is_list(elements),
    do: format_elements(elements, s, &format_expr/2)

  def format_expr({:member, var, values}, s) do
    vals = Enum.map_join(values, ", ", &format_atom(&1, s))
    "#{Atom.to_string(var)} #{s.member} {#{vals}}"
  end

  def format_expr({:and_members, clauses}, s) do
    Enum.map_join(clauses, " #{s.and} ", fn {var, values} ->
      vals = Enum.map_join(values, ", ", &format_atom(&1, s))
      "#{Atom.to_string(var)} #{s.member} {#{vals}}"
    end)
  end

  def format_expr(val, _s) when is_integer(val), do: Integer.to_string(val)
  def format_expr(true, s), do: s.true
  def format_expr(false, s), do: s.false
  def format_expr(val, s) when is_atom(val), do: format_atom(val, s)
  def format_expr(list, s) when is_list(list), do: format_list(list, s, &format_expr/2)

  # A quoted variable, where the rest is not quoted
  def format_expr({name, meta, context} = ast, s)
      when is_atom(name) and is_list(meta) and is_atom(context),
      do: format_ast(ast, s)

  def format_expr(other, s), do: format_term(other, s)

  @doc """
  Format a default value for variable declarations.
  """
  def format_value(val, _s) when is_integer(val), do: Integer.to_string(val)

  def format_value(val, s) when is_atom(val) and val not in [true, false],
    do: format_atom(val, s)

  def format_value(true, s), do: s.true
  def format_value(false, s), do: s.false
  def format_value(val, _s) when is_binary(val), do: inspect(val)

  def format_value(val, s) when is_list(val),
    do: "<< #{Enum.map_join(val, ", ", &format_value(&1, s))} >>"

  def format_value(%MapSet{} = val, s),
    do: "{#{val |> MapSet.to_list() |> Enum.map_join(", ", &format_value(&1, s))}}"

  def format_value(%{} = val, _s) when map_size(val) == 0, do: "[key_ \\in {} |-> 0]"

  def format_value(%{} = val, s) do
    if s.atom_keys == :fields and record?(val) do
      "[#{Enum.map_join(val, ", ", fn {k, v} -> "#{k} |-> #{format_value(v, s)}" end)}]"
    else
      pairs =
        Enum.map_join(val, " @@ ", fn {k, v} ->
          "#{format_value(k, s)} :> #{format_value(v, s)}"
        end)

      "(#{pairs})"
    end
  end

  def format_value(val, _s), do: inspect(val)

  # The keys of a TLA+ record are names.
  defp record?(map), do: map |> Map.keys() |> Enum.all?(&(is_atom(&1) and not is_boolean(&1)))

  @doc """
  The modules that the TLA+ text of a spec needs: `TLC` defines `:>` and `@@`, for maps.
  `records` are the keys of each record in its expressions.
  """
  def modules_for(variables, records) do
    map? = Enum.any?(variables, &(&1.has_default? and map?(&1.default)))
    if map? or Enum.any?(records, &(&1 != [])), do: [:TLC], else: []
  end

  defp map?(%MapSet{} = set), do: Enum.any?(set, &map?/1)
  defp map?(list) when is_list(list), do: Enum.any?(list, &map?/1)
  defp map?(%{} = map), do: map_size(map) > 0
  defp map?(_value), do: false

  @doc "Unwrap an `{:expr, ast}` tuple, passing through other values."
  def unwrap_expr({:expr, ast}), do: ast
  def unwrap_expr(other), do: other

  # Atom rendering depends on the emitter's convention
  defp format_atom(atom, %{atom: :unquoted}), do: Atom.to_string(atom)
  defp format_atom(nil, %{atom: :elixir}), do: "nil"
  defp format_atom(atom, %{atom: :elixir}), do: ":#{atom}"
end
