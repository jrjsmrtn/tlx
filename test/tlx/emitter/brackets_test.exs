# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.BracketsTest do
  @moduledoc """
  Nested expressions keep their meaning in every output.
  `TLX.Integration.VerdictTest` evaluates generated ones with TLC.
  """
  use ExUnit.Case, async: true

  alias TLX.Emitter.Elixir, as: ElixirEmitter
  alias TLX.Emitter.{Format, TLA}
  alias TLX.GeneratedExpressions
  alias TLX.Importer.ExprParser

  @count 1500

  defp tla(source),
    do: source |> Code.string_to_quoted!() |> Format.format_ast(Format.tla_symbols())

  test "an operand gets brackets where it needs them" do
    for {source, tla} <- [
          {"(a + b) * c", "(a + b) * c"},
          {"a + b * c", "a + (b * c)"},
          {"a - (b - c)", "a - (b - c)"},
          {"a + b + c", "a + b + c"},
          {"-(a + b)", "-(a + b)"},
          {"(a + b) ** 2", "(a + b) ^ 2"},
          {"div(a + b, 2)", "(a + b) \\div 2"},
          {"a + 1 > b and c", "(a + 1 > b /\\ c)"},
          {"(a > b) == true", "(a > b) = TRUE"},
          {"(if c, do: 1, else: 2) == 1", "(IF c THEN 1 ELSE 2) = 1"},
          {"(if c, do: true, else: b) and d", "((IF c THEN TRUE ELSE b) /\\ d)"},
          {"implies(forall(:p, s, p > 1), q)", "((\\A p \\in s : p > 1) => q)"},
          {"choose(:p, s, p > 0) == 1", "(CHOOSE p \\in s : p > 0) = 1"},
          {"case_of([{a, 1}, {:otherwise, 2}]) + 1", "(CASE a -> 1 [] OTHER -> 2) + 1"},
          {"let_in(:t, 1, t) + 1", "(LET t == 1 IN t) + 1"},
          {"in_set(n, range(1, n + 1))", "n \\in 1..n + 1"},
          {"union(range(1, 2), s)", "((1..2) \\union s)"},
          {"at(if(c, do: f, else: g), 1)", "(IF c THEN f ELSE g)[1]"},
          # `{p \in s : p \in t}` would be the members of s that are in t
          {"set_map(:p, t, in_set(p, s))", "{(p \\in s) : p \\in t}"},
          {"domain(at(f, 1))", "DOMAIN f[1]"},
          {"union(power_set(s), t)", "((SUBSET s) \\union t)"}
        ] do
      assert tla(source) == tla
    end
  end

  test "the direct form of a function is written as the quoted one" do
    import TLX.Expr
    import TLX.Temporal
    s = Format.tla_symbols()

    assert Format.format_expr(implies(forall(:p, [1], e(p > 1)), e(q)), s) ==
             "((\\A p \\in {1} : p > 1) => q)"

    assert Format.format_expr(ite(e(a), ite(e(b), 1, 2), 3), s) ==
             "IF a THEN IF b THEN 1 ELSE 2 ELSE 3"
  end

  # TLC finds these too, in the integration tests.
  test "a member of a set, a negated operand and a value of a map get brackets" do
    for {source, text} <- [
          {"set_of([in_set(n, s), b])", "{(n \\in s), b}"},
          {"in_set(not b, s)", "(~(b)) \\in s"},
          {"(not b) == c", "(~(b)) = c"},
          {"not b and c", "(~(b) /\\ c)"},
          {"record(k1: not b, k2: n == 1)", "(k1 :> (~(b)) @@ k2 :> (n = 1))"},
          {"record(k1: n + 1, k2: [1])", "(k1 :> (n + 1) @@ k2 :> << 1 >>)"}
        ] do
      {{:expr, ast}, _} = Code.eval_string("import TLX.Expr\ne(#{source})")
      assert Format.format_ast(ast, Format.tla_symbols()) == text
    end
  end

  test "generated expressions come back from TLA+ unchanged" do
    # The parser does not read LET, which the importers report in a comment.
    expressions = Enum.reject(GeneratedExpressions.list(@count, 1), &let?/1)
    assert length(expressions) > div(@count, 2)

    for expression <- expressions do
      text = Format.format_ast(expression, Format.tla_symbols())
      assert {:ok, again} = ExprParser.parse(text)
      assert same(again) == same(expression), text
    end
  end

  test "generated expressions come back from Elixir unchanged" do
    for expression <- GeneratedExpressions.list(@count, 2) do
      text = Format.format_ast(expression, Format.elixir_symbols())
      refute text =~ "\n"
      assert same(Code.string_to_quoted!(text)) == same(expression), text
    end
  end

  test "a spec written to Elixir and compiled again gives the same TLA+" do
    for {name, form} <- [{Quoted, :quoted}, {Direct, :direct}] do
      name = Module.concat(__MODULE__, name)
      module = GeneratedExpressions.spec(name, GeneratedExpressions.list(150, 3), form)
      tla = TLA.emit(module)
      source = ElixirEmitter.emit(module)
      :code.purge(module)
      :code.delete(module)
      [{again, _}] = Code.compile_string(source)
      assert TLA.emit(again) == tla
    end
  end

  defp let?(ast) do
    {_, found} = Macro.prewalk(ast, false, &{&1, &2 or match?({:let_in, _, _}, &1)})
    found
  end

  describe "the Elixir output compiled again gives the same TLA+" do
    for {module, _, _} <- TLX.VerdictSpecs.for_tlc() ++ TLX.PlusCalRoundTrip.examples() do
      test inspect(module) do
        name = Module.concat(__MODULE__, "Again#{System.unique_integer([:positive])}")
        header = "defmodule #{inspect(unquote(module))} do"
        source = ElixirEmitter.emit(unquote(module))
        assert String.starts_with?(source, header)
        source = String.replace(source, header, "defmodule #{inspect(name)} do")
        [{again, _} | _] = Code.compile_string(source)
        assert lines(TLA.emit(again)) == lines(TLA.emit(unquote(module)))
      end
    end

    defp lines(tla), do: tla |> String.split("\n") |> tl()
  end

  # Without line numbers, and with the one way of writing each of these
  defp same(ast) do
    Macro.prewalk(ast, fn
      # Elixir puts a block around `not x` in brackets.
      {:__block__, _, [{:not, _, args}]} -> {:not, [], args}
      # An atom has no mark in TLA+. The importers know it from the constants.
      {key, _, context} when key in [:k1, :k2] and is_atom(context) -> key
      {:if, _, [condition, branches]} -> {:ite, [], [condition, branches[:do], branches[:else]]}
      {name, _, context} when is_atom(context) -> {name, [], nil}
      {name, _, args} -> {name, [], args}
      other -> other
    end)
  end
end
