# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.GeneratedExpressions do
  @moduledoc """
  Random nested expressions, to test that what TLX writes means what it was given.

  Every expression has a value, which is an integer or a boolean and does not depend
  on an arbitrary choice. They use the variables `n` (an integer) and `b` (a boolean).
  The same seed gives the same expressions.
  """

  # Written by hand. With `n = 1`, 16 of them had another value in TLC before v0.5.12.
  @by_hand [
    "(if n > 0, do: 1, else: 2) + 10 == 11",
    "10 + (if n > 0, do: 1, else: 2) == 11",
    "(if n > 0, do: 1, else: 2) == 1",
    "(if n > 0, do: true, else: true) and n > 5",
    "ite(n > 0, 1, 2) == 1",
    "forall(:p, set_of([1, 2]), p > 1) or n == 1",
    "exists(:p, set_of([1, 2]), p == n) and n > 5",
    "exists(:p, set_of([]), p == 1) or n == 1",
    "implies(forall(:p, set_of([1, 2]), p > 1), n == 5)",
    "let_in(:t, 1, t) + 1 == 2",
    "choose(:p, set_of([1]), p > 0) == 1",
    "case_of([{n > 0, 1}, {n <= 0, 2}]) == 1",
    "case_of([{n > 0, 1}, {n <= 0, 2}]) + 10 == 11",
    "(n + 2) * 3 == 9",
    "10 - (n - 1) == 10",
    "div(n + 3, 2) == 2",
    "rem(n + 3, 3) == 1",
    "-(n + 1) * 2 == -4",
    "3 - -n == 4",
    "(n + 1) ** 2 == 4",
    "not (n == 2) and n == 1",
    "implies(implies(n == 2, n == 3), n == 9)",
    "implies(n == 1, n == 9) or n == 1",
    "equiv(n == 1, n == 1) == true",
    "(n == 1 and n == 2) == false",
    "(n > 0) == true",
    "cardinality(difference(set_of([1, 2]), union(set_of([1]), set_of([2])))) == 0",
    "cardinality(difference(set_of([1, 2]), difference(set_of([1, 2]), set_of([1])))) == 1",
    "in_set(n, union(set_of([1]), set_of([2])))",
    "in_set(n, range(1, n + 1))",
    "at(fn_of(:p, set_of([1]), p), n) == 1",
    "in_set(not b, set_of([true, false]))",
    "(not b) == false",
    "cardinality(set_of([in_set(n, set_of([1])), b])) == 1",
    "at(record(k1: not b, k2: 2), :k2) == 2",
    "at(record(k1: n == 1, k2: 2), :k1)",
    "record(k1: n + 1, k2: n) == record(k2: 1, k1: 2)",
    "at(except(record(k1: 1, k2: 2), :k2, n), :k2) == 1",
    "in_set(:k1, domain(record(k1: (if n > 0, do: 1, else: 2))))",
    "cardinality(set_of([record(k1: 1), record(k1: n)])) == 1"
  ]

  def by_hand, do: Enum.map(@by_hand, &Code.string_to_quoted!/1)

  @doc "Returns `count` quoted expressions."
  def list(count, seed) do
    state = :rand.seed(:exsss, {seed, 1, 1})

    {expressions, _} =
      Enum.map_reduce(1..count, state, fn i, state ->
        :rand.seed(state)
        Process.put(:names, 0)
        expression = if rem(i, 2) == 0, do: int(4, []), else: bool(4, [])
        {expression, :rand.export_seed()}
      end)

    expressions
  end

  @doc """
  Creates a spec whose only step gives each `r1`, `r2`... the value of an expression.
  With `:direct`, the TLX functions are called outside `e(...)` where that is possible.
  """
  def spec(name, expressions, form) do
    results = for i <- 1..length(expressions), do: :"r#{i}"

    variables = for name <- results, do: quote(do: variable(unquote(name), 0))

    steps =
      for {name, expression} <- Enum.zip(results, expressions) do
        value =
          if form == :direct, do: direct(expression), else: quote(do: e(unquote(expression)))

        quote(do: next(unquote(name), unquote(value)))
      end

    contents =
      quote do
        use TLX.Spec
        extends([:Sequences])
        variable(:n, 1)
        variable :b, true
        variable :finished, 0
        unquote_splicing(variables)

        action :go do
          guard e(finished == 0)
          next :finished, 1
          unquote_splicing(steps)
        end

        # Violated after the step, so that the trace shows the values
        invariant :running, e(finished == 0)
      end

    {:module, module, _, _} = Module.create(name, contents, Macro.Env.location(__ENV__))
    module
  end

  @direct ~w(ite let_in at choose case_of implies equiv forall exists union intersect
             difference cardinality in_set set_of range filter set_map fn_of len append
             tuple concat head except subset record domain)a

  defp direct({op, _, args}) when op in @direct and is_list(args),
    do: {op, [], Enum.map(args, &direct/1)}

  defp direct({_, _, _} = ast), do: quote(do: e(unquote(ast)))
  defp direct({left, right}), do: {direct(left), direct(right)}
  defp direct(list) when is_list(list), do: Enum.map(list, &direct/1)
  defp direct(literal), do: literal

  # --- Integers ---

  defp int(0, scope), do: pick([0, 1, 2, 3, {:n, [], nil} | scope])

  # One line for each kind of expression
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  defp int(d, scope) do
    case :rand.uniform(20) do
      n when n in 1..2 ->
        call(:+, [int(d - 1, scope), int(d - 1, scope)])

      n when n in 3..5 ->
        call(:-, [int(d - 1, scope), int(d - 1, scope)])

      6 ->
        call(:*, [int(d - 1, scope), int(1, scope)])

      7 ->
        call(:-, [int(d - 1, scope)])

      8 ->
        call(:div, [int(d - 1, scope), pick([1, 2, 3])])

      9 ->
        call(:rem, [int(d - 1, scope), pick([1, 2, 3])])

      10 ->
        call(:**, [int(1, scope), pick([1, 2])])

      11 ->
        {:if, [], [bool(d - 1, scope), [do: int(d - 1, scope), else: int(d - 1, scope)]]}

      12 ->
        call(:ite, [bool(d - 1, scope), int(d - 1, scope), int(d - 1, scope)])

      13 ->
        bind(scope, &call(:let_in, [&1, int(d - 1, scope), int(d - 1, [&2 | scope])]))

      14 ->
        call(:cardinality, [set(d - 1, scope)])

      # One member, so that there is only one choice
      15 ->
        bind(
          scope,
          &call(:choose, [&1, call(:set_of, [[int(d - 1, scope)]]), call(:==, [&2, &2])])
        )

      16 ->
        call(:case_of, [
          [{bool(d - 1, scope), int(d - 1, scope)}, {:otherwise, int(d - 1, scope)}]
        ])

      17 ->
        function_value(scope, &int(d - 1, &1))

      18 ->
        call(:len, [sequence(d - 1, scope)])

      19 ->
        call(:head, [call(:concat, [call(:tuple, [[int(d - 1, scope)]]), sequence(d - 1, scope)])])

      20 ->
        record_value(&int(d - 1, &1), scope)
    end
  end

  # Sometimes with a new value, which replaces the first one
  defp function_value(scope, value) do
    index = int(1, scope)

    bind(scope, fn name, var ->
      function = call(:fn_of, [name, call(:set_of, [[index]]), value.([var | scope])])
      updated = call(:except, [function, index, value.(scope)])
      call(:at, [pick([function, updated]), index])
    end)
  end

  # The other key has a value of another kind.
  defp record_value(value, scope) do
    record = call(:record, [[k1: value.(scope), k2: bool(1, scope)]])
    updated = call(:except, [record, :k1, value.(scope)])
    call(:at, [pick([record, updated]), :k1])
  end

  defp sequence(d, scope) do
    case :rand.uniform(3) do
      1 ->
        call(:tuple, [[int(d, scope)]])

      2 ->
        call(:append, [call(:tuple, [[int(0, scope)]]), int(d, scope)])

      3 ->
        {:if, [],
         [bool(d, scope), [do: call(:tuple, [[1]]), else: call(:tuple, [[int(d, scope), 2]])]]}
    end
  end

  # --- Booleans ---

  defp bool(0, scope), do: pick([true, false, {:b, [], nil}, call(:>, [int(0, scope), 1])])

  # One line for each kind of expression
  # credo:disable-for-next-line Credo.Check.Refactor.CyclomaticComplexity
  defp bool(d, scope) do
    case :rand.uniform(17) do
      1 ->
        call(:and, [bool(d - 1, scope), bool(d - 1, scope)])

      2 ->
        call(:or, [bool(d - 1, scope), bool(d - 1, scope)])

      3 ->
        call(:not, [bool(d - 1, scope)])

      4 ->
        call(:implies, [bool(d - 1, scope), bool(d - 1, scope)])

      5 ->
        call(:equiv, [bool(d - 1, scope), bool(d - 1, scope)])

      n when n in 6..7 ->
        call(pick([:==, :!=, :<, :<=, :>, :>=]), [int(d - 1, scope), int(d - 1, scope)])

      8 ->
        call(pick([:==, :!=]), [bool(d - 1, scope), bool(d - 1, scope)])

      9 ->
        call(:in_set, [int(d - 1, scope), set(d - 1, scope)])

      10 ->
        bind(scope, &call(:forall, [&1, set(d - 1, scope), bool(d - 1, [&2 | scope])]))

      11 ->
        bind(scope, &call(:exists, [&1, set(d - 1, scope), bool(d - 1, [&2 | scope])]))

      12 ->
        {:if, [], [bool(d - 1, scope), [do: bool(d - 1, scope), else: bool(d - 1, scope)]]}

      14 ->
        function_value(scope, &bool(d - 1, &1))

      13 ->
        call(:subset, [set(d - 1, scope), set(d - 1, scope)])

      15 ->
        record_value(&bool(d - 1, &1), scope)

      16 ->
        record = fn -> call(:record, [[k1: int(d - 1, scope), k2: bool(1, scope)]]) end
        call(pick([:==, :!=]), [record.(), record.()])

      17 ->
        call(:in_set, [bool(d - 1, scope), call(:set_of, [[bool(d - 1, scope), bool(1, scope)]])])
    end
  end

  # --- Sets of integers ---

  defp set(0, scope), do: pick([call(:range, [0, 2]), call(:set_of, [[int(0, scope)]])])

  defp set(d, scope) do
    case :rand.uniform(8) do
      1 -> call(:union, [set(d - 1, scope), set(d - 1, scope)])
      2 -> call(:intersect, [set(d - 1, scope), set(d - 1, scope)])
      3 -> call(:difference, [set(d - 1, scope), set(d - 1, scope)])
      4 -> call(:set_of, [[int(d - 1, scope), int(d - 1, scope)]])
      5 -> call(:range, [int(0, scope), int(1, scope)])
      6 -> bind(scope, &call(:filter, [&1, set(d - 1, scope), bool(d - 1, [&2 | scope])]))
      7 -> bind(scope, &call(:set_map, [&1, set(d - 1, scope), int(d - 1, [&2 | scope])]))
      8 -> {:if, [], [bool(d - 1, scope), [do: set(d - 1, scope), else: set(d - 1, scope)]]}
    end
  end

  # A new name for each binder, because TLA+ does not let one hide another
  defp bind(_scope, build) do
    number = Process.get(:names) + 1
    Process.put(:names, number)
    name = :"v#{number}"
    build.(name, {name, [], nil})
  end

  defp call(op, args), do: {op, [], args}
  defp pick(list), do: Enum.random(list)
end
