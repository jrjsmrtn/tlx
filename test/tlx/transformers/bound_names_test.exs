# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Transformers.BoundNamesTest do
  use ExUnit.Case, async: true

  @base """
  variable :n, 0
  variable :q, default: []
  constant :limit, 3
  action :go do
    guard e(n < limit)
    next :n, e(n + 1)
  end
  """

  defp compile(body) do
    Code.compile_string("""
    defmodule #{inspect(__MODULE__)}.S#{System.unique_integer([:positive])} do
      use TLX.Spec
      #{body}
    end
    """)
  end

  for {binder, text} <- [
        forall: "e(forall(:NAME, set_of([1]), NAME > 0))",
        forall_outside: "forall(:NAME, [1], e(NAME > 0))",
        exists: "e(exists(:NAME, set_of([1]), NAME > 0))",
        let_in: "e(let_in(:NAME, 1, NAME) > 0)",
        choose: "e(choose(:NAME, set_of([1]), true) > 0)",
        filter: "e(cardinality(filter(:NAME, set_of([1]), NAME > 0)) > 0)",
        set_map: "e(cardinality(set_map(:NAME, set_of([1]), NAME)) > 0)",
        fn_of: "e(at(fn_of(:NAME, set_of([1]), 1), 1) > 0)",
        select_seq: "e(len(select_seq(:NAME, q, NAME > 0)) == 0)"
      ] do
    test "#{binder} cannot bind a name that is taken" do
      body = &(@base <> "invariant :ok, " <> String.replace(unquote(text), "NAME", &1))

      for {name, kind} <- [{"n", "a variable"}, {"limit", "a constant"}, {"go", "an action"}] do
        assert_raise Spark.Error.DslError,
                     ~r/invariant :ok binds :#{name}, which is also #{kind}/,
                     fn -> compile(body.(name)) end
      end

      assert [_] = compile(body.("free"))
    end
  end

  test "pick cannot bind a name that is taken" do
    for {name, kind} <- [n: "a variable", limit: "a constant"] do
      body = @base <> "action :p do\n pick :#{name}, [1] do\n next :n, 1\n end\nend"

      assert_raise Spark.Error.DslError,
                   ~r/action :p binds :#{name}, which is also #{kind}/,
                   fn ->
                     compile(body)
                   end
    end
  end

  test "a name cannot be bound twice, one inside the other" do
    for body <- [
          "invariant :ok, e(forall(:p, set_of([1]), exists(:p, set_of([2]), p > 0)))",
          "action :a do\n pick :p, [1] do\n next :n, e(cardinality(filter(:p, set_of([1]), p > 0)))\n end\nend",
          "action :a do\n pick :p, [1] do\n next :n, 1\n end\n pick :p, [2] do\n next :q, [1]\n end\nend"
        ] do
      assert_raise Spark.Error.DslError, ~r/binds :p, which is also a name bound around it/, fn ->
        compile(@base <> body)
      end
    end
  end

  test "an atom used as a value is taken" do
    body = @base <> "variable :s, :idle\ninvariant :ok, e(exists(:idle, set_of([1]), n == 0))"
    assert_raise Spark.Error.DslError, ~r/:idle, which is also a value/, fn -> compile(body) end
  end

  test "names that SANY accepts are accepted" do
    for body <- [
          # one after the other, and in the set of the other
          "invariant :ok, e(exists(:p, set_of([1]), p > 0) and exists(:p, set_of([1]), p > 0))",
          "invariant :ok, e(exists(:p, filter(:p, set_of([1]), p > 0), p > 0))",
          # its own name, and one that is defined below
          "invariant :ok, e(exists(:ok, set_of([1]), ok > 0))",
          "invariant :ok, e(exists(:later, set_of([1]), later > 0))\ninvariant :later, e(n >= 0)"
        ] do
      assert [_] = compile(@base <> body)
    end
  end

  test "a default map cannot mix kinds of keys" do
    for map <- [~s(%{1 => 0, "k" => 0}), "%{1 => 0, a: 0}", "%{1 => %{true => 1, a: 1}}"] do
      assert_raise Spark.Error.DslError,
                   ~r/default of :m has a map that mixes kinds of keys/,
                   fn ->
                     compile(@base <> "variable :m, #{map}")
                   end
    end
  end
end
