# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.AtomKeysTest do
  @moduledoc """
  A key of a map or a record is the same atom everywhere (ADR-0022). That TLC and the
  simulator agree is in the `Key...` rows of `TLX.VerdictSpecs`.
  """
  use ExUnit.Case, async: true

  alias Spark.Error.DslError
  alias TLX.Emitter.{Atoms, Config, PlusCalC, PlusCalP, Symbols, TLA}
  alias TLX.Importer.{ExprParser, PlusCalParser, TlaParser}
  alias TLX.PlusCalRoundTrip

  @go "action :go do\n  guard e(n == 0)\n  next :n, 1\nend\n"

  defp compile(body) do
    [{module, _}] =
      Code.compile_string("""
      defmodule #{inspect(__MODULE__)}.S#{System.unique_integer([:positive])} do
        use TLX.Spec
        variable :n, 0
        #{body}
      end
      """)

    module
  end

  describe "a map or a record" do
    test "is written with model values as keys" do
      module =
        compile(
          "variable :m, %{a: 0}\n#{@go}invariant :ok, e(m == record(a: n + 1, b: not true))"
        )

      for emitter <- [TLA, PlusCalC, PlusCalP] do
        text = emitter.emit(module)
        assert text =~ "m = (a :> 0)"
        assert text =~ "m = (a :> (n + 1) @@ b :> (~(TRUE)))"
        assert text =~ ~r/^EXTENDS Integers, FiniteSets, TLC$/m
        assert text =~ ~r/^CONSTANTS a, b$/m
        refute text =~ "|->"
      end

      assert Config.emit(module) =~ "CONSTANT a = a\nCONSTANT b = b"
    end

    test "is enough to need the TLC module, in an expression or in a default" do
      for body <- [
            "invariant :ok, e(record(a: 1) == record(a: 1))",
            "invariant :ok, record(a: 1)",
            "variable :m, [%{a: 1}]",
            "process :p do\n set set_of([:one])\n variable :m, %{a: 1}\nend"
          ] do
        assert TLA.emit(compile(@go <> body)) =~ ~r/^EXTENDS .*, TLC$/m
      end

      for body <- ["", "variable :m, %{}", "invariant :ok, e(n == 0)"],
          do: refute(TLA.emit(compile(@go <> body)) =~ "TLC")
    end

    test "without keys is the empty function" do
      assert TLA.emit(compile(@go <> "invariant :ok, e(record([]) == record([]))")) =~
               "ok == [key_ \\in {} |-> 0] = [key_ \\in {} |-> 0]"
    end

    test "keeps its fields in the symbols output" do
      module = compile("variable :m, %{a: 0}\n#{@go}invariant :ok, e(m == record(a: 1))")
      assert Symbols.emit(module) =~ "[a |-> 1]"
    end
  end

  describe "a key that is also another name" do
    for {where, body} <- [
          record: "invariant :ok, e(record(NAME: 1) == record(NAME: 2))",
          record_outside: "invariant :ok, record(NAME: 1)",
          inner_record: "invariant :ok, e(at(record(a: record(NAME: 1)), :a) == 1)",
          next: "action :other do\n  next :n, e(record(NAME: n))\nend",
          default: "variable :m, %{NAME: 1}",
          inner_default: "variable :m, [%{1 => %{NAME: 1}}]"
        ] do
      test "is a compile error: #{where}" do
        for {name, kind} <- [{"n", "a variable"}, {"limit", "a constant"}] do
          body = "constant :limit, 3\n" <> @go <> String.replace(unquote(body), "NAME", name)

          assert_raise DslError,
                       ~r/:#{name} is the name of #{kind} and also a key of a map or a record/,
                       fn -> compile(body) end
        end

        assert_raise DslError, ~r/:go is the name of an action and also a value/, fn ->
          compile(@go <> String.replace(unquote(body), "NAME", "go"))
        end

        assert compile(@go <> String.replace(unquote(body), "NAME", "free"))
      end
    end

    test "is a compile error for a bound name, and for a variable of a process" do
      assert_raise DslError, ~r/binds :k, which is also a value/, fn ->
        compile(@go <> "invariant :ok, e(forall(:k, set_of([1]), at(record(k: k), :a) == 1))")
      end

      assert_raise DslError, ~r/:local is the name of a variable and also a key/, fn ->
        compile(
          "process :p do\n set set_of([:one])\n variable :local, 0\nend\ninvariant :ok, record(local: 1)"
        )
      end
    end

    test "is a compile error for a key of a refined spec" do
      abstract = compile(@go <> "invariant :ok, e(record(state: 1) == record(state: 1))")

      assert_raise DslError, ~r/:state is the name of a variable and also a key/, fn ->
        compile(
          "variable :state, 0\n#{@go}refines #{inspect(abstract)} do\n mapping :n, e(n)\nend"
        )
      end
    end
  end

  test "a record cannot have a key twice" do
    assert_raise DslError, ~r/A record has the key :a more than once/, fn ->
      compile(@go <> "invariant :ok, e(record(a: 1, b: 2, a: 3) == 1)")
    end
  end

  test "an `atoms` list must have the keys" do
    for body <- ["variable :m, %{a: 1}", "invariant :ok, record(a: 1)"] do
      assert_raise DslError, ~r/not listed in `atoms`: :a/, fn ->
        compile("atoms [:b]\n" <> @go <> body)
      end

      assert :a in Atoms.collect(compile("atoms [:a]\n" <> @go <> body))
    end
  end

  describe "the importers" do
    test "read a map in an expression" do
      assert {:ok, {:record, [], [[a: 1]]}} = ExprParser.parse("(a :> 1)")

      assert {:ok, {:record, [], [[a: 1, b: {:+, _, _}]]}} =
               ExprParser.parse("( a :> 1 @@ b :> x + 2 )")

      assert {:ok, {:record, [], [[{true, 1}, {nil, 2}]]}} =
               ExprParser.parse("(TRUE :> 1 @@ nil :> 2)")

      # Without brackets, and with keys that `record` cannot hold
      assert {:error, _} = ExprParser.parse("a :> 1 @@ b :> 2")
      assert {:error, _} = ExprParser.parse("(1 :> 2)")
    end

    defp hand(text), do: text |> TlaParser.parse() |> TlaParser.to_tlx()

    test "read the records of TLX 0.5.13 and earlier" do
      source =
        hand("""
        ---- MODULE Old ----
        EXTENDS Integers
        CONSTANTS a, other
        VARIABLES m
        Init == m = [a |-> 0, b |-> 1]
        go == m' = [m EXCEPT ![a] = 7]
        Next == go
        ok == m # [a |-> 7, b |-> 1] /\\ m # other
        ====
        """)

      # The order of the keys is not fixed.
      assert source =~ ~r/variable\(:m, %{(a: 0, b: 1|b: 1, a: 0)}\)/
      assert source =~ "constant(:other)"
      refute source =~ "constant(:a)"

      assert TLA.emit(PlusCalRoundTrip.compile(source)) =~
               ~r/m = \((a :> 0 @@ b :> 1|b :> 1 @@ a :> 0)\)/
    end

    test "keep a constant that cannot be an atom, so that the clash is reported" do
      for use <- ["x < N", "x = N + 1", "x \\in N", "\\A v \\in N : v > 0", "x \\in 1..N"] do
        source =
          hand("""
          ---- MODULE Hand ----
          CONSTANTS N
          VARIABLES x
          Init == x = 0
          go == x' = 1
          Next == go
          ok == #{use}
          rec == [N |-> 1] = [N |-> 1]
          ====
          """)

        assert source =~ "constant(:N)", use

        assert_raise DslError, ~r/:N is the name of a constant/, fn ->
          PlusCalRoundTrip.compile(source)
        end
      end
    end

    test "keep a string key as a string" do
      source =
        "---- MODULE M ----\n(* --algorithm M {\nvariables m = [a |-> 1], x = 0;\nmacro go() { x := m[\"a\"]; }\n{\nmain: while (TRUE) { go(); }\n}\n} *)\n====\n"

      assert source |> PlusCalParser.parse() |> PlusCalParser.to_tlx() =~ ~S|at(m, "a")|
    end
  end
end
