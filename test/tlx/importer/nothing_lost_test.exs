# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.NothingLostTest do
  @moduledoc """
  What an importer does not read, it reports. What it does read means the same.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Spark.Dsl.Extension
  alias TLX.Emitter.TLA
  alias TLX.Importer.{PlusCalParser, TlaParser}
  alias TLX.{PlusCalRoundTrip, VerdictSpecs}

  defp tla(text) do
    {source, _log} = with_log(fn -> text |> TlaParser.parse() |> TlaParser.to_tlx() end)
    source
  end

  describe "TLA+ that TLX wrote comes back the same" do
    # ADR-0018: processes are not read back from TLA+. ADR-0013: nor are refinements.
    for {module, _, _} <- VerdictSpecs.for_tlc() ++ PlusCalRoundTrip.examples(),
        Code.ensure_loaded!(module),
        Extension.get_entities(module, [:processes]) == [],
        Extension.get_entities(module, [:refinements]) == [] do
      test inspect(module) do
        text = TLA.emit(unquote(module))
        source = tla(text)
        again = PlusCalRoundTrip.compile(source)
        refute source =~ "not imported"
        assert normal(TLA.emit(again)) == normal(text)
      end
    end

    defp normal(text) do
      text
      |> String.split("\n")
      |> Enum.reject(&(&1 =~ ~r/^CONSTANTS/))
      |> Enum.join()
      |> String.replace(~r/MODULE \w+|[()\s]/, "")
    end
  end

  describe "a TLA+ action" do
    defp action(body, more \\ "") do
      tla("""
      ---- MODULE Hand ----
      EXTENDS Naturals, Sequences
      VARIABLES x, y
      Init == x \\in 0..3 /\\ y = 0
      #{body}
      Next == go
      #{more}
      ====
      """)
    end

    test "on one line is read" do
      source = action("go == x = 0 /\\ x' = 1 /\\ y' = y")
      assert source =~ "await(e(x == 0))"
      assert source =~ "next(:x, 1)"
      assert source =~ "next(:y, e(y))"
      assert source =~ "constraint(e(in_set(x, range(0, 3))))"
      assert source =~ "variable(:y, 0)"
      assert source =~ "extends([:Sequences])"
      refute source =~ "not imported"
    end

    test "with the list on the line of its name is read" do
      source =
        action(
          "go == /\\ x = 0\n      /\\ \\/ x' = 1\n         \\/ /\\ y = 1\n            /\\ x' = 2"
        )

      assert source =~ "branch :branch_2 do\n      guard(e(y == 1))\n      next(:x, 2)"
      refute source =~ "not imported"
    end

    for {what, body} <- [
          {"two values for one variable", "go ==\n    /\\ x' = 1\n    /\\ x' = 2"},
          {"a condition on a next value", "go ==\n    /\\ x' \\in {1, 2}\n    /\\ y' = 0"},
          {"IF around the next values", "go == IF x = 0 THEN x' = 1 ELSE x' = 2"},
          {"a next value that reads another", "go ==\n    /\\ x' = 1\n    /\\ y' = x'"},
          {"a guard inside a choice", "go == \\E v \\in 1..3 :\n    /\\ v > x\n    /\\ x' = v"},
          {"a choice inside a branch", "go ==\n    \\/ x' = 1\n    \\/ \\E v \\in 1..3 : x' = v"}
        ] do
      test "with #{what} is reported as a whole" do
        source = action(unquote(body))
        assert source =~ "# action go not imported: "
        refute source =~ "action :go"
        refute source =~ "next("
      end
    end

    test "has the fairness that the module gives it" do
      assert action("go == x' = 1", "Fairness == SF_vars(go)") =~ "fairness(:strong)"
      source = action("go == x' = 1", "Spec == Init /\\ [][Next]_vars /\\ WF_vars(Next)")
      assert source =~ "# fairness in Spec not imported: "
    end
  end

  test "a part of Next that is not an action is reported" do
    source = tla("---- MODULE M ----\nVARIABLES x\ngo == x' = 1\nNext == go \\/ x' = 2\n====\n")
    assert source =~ "# part of Next not imported: "
  end

  # --- PlusCal ---

  defp pluscal(body, syntax, above \\ "", below \\ "") do
    {opening, closing} =
      if syntax == :c, do: {"{\n", "}\n} *)"}, else: {"begin\n", "end algorithm; *)"}

    algorithm = "(* --algorithm M#{if syntax == :c, do: " {"}\nvariables x = 0, y = 0, f = 0;\n"

    """
    ---- MODULE M ----
    EXTENDS Integers, Sequences
    #{above}
    #{algorithm}#{opening}#{body}
    #{closing}
    \\* BEGIN TRANSLATION
    VARIABLES x, y, f, pc
    \\* END TRANSLATION
    #{below}
    ====
    """
    |> PlusCalParser.parse()
    |> PlusCalParser.to_tlx()
  end

  for syntax <- [:c, :p] do
    describe "PlusCal #{syntax}-syntax" do
      test "EXTENDS is read" do
        source = pluscal("go:\n x := 1;", unquote(syntax))
        assert source =~ "extends([:Sequences])"
        refute source =~ "not imported"
      end

      test "an assignment to one element is read" do
        assert pluscal("go:\n f[x + 1] := y;", unquote(syntax)) =~
                 "next(:f, e(except(f, x + 1, y)))"
      end

      test "simultaneous assignments are read" do
        source = pluscal("go:\n x := y || y := x;", unquote(syntax))
        assert source =~ "next(:x, e(y))\n    next(:y, e(x))"
        refute source =~ "not imported"
      end

      test "print and assert are reported, and the action kept" do
        source =
          pluscal("go:\n print <<\"a; b\", x>>;\n x := 1;\n assert x = 1;", unquote(syntax))

        assert source =~ "next(:x, 1)"
        assert source =~ ~S|# statement of action go not imported: "print <<\"a; b\", x>>"|
        assert source =~ ~S|# statement of action go not imported: "assert x = 1"|
      end

      for {what, text} <- [
            {"a field", "x := 1; f.a := 1;"},
            {"two values", "x := 1; x := x + 1;"},
            {"a value that reads a new one", "x := 1; y := x;"},
            {"two elements at once", "f[1] := 1 || f[2] := 2;"},
            {"goto", "x := 1; goto go;"},
            {"call", "x := 1; call p(1);"},
            {"a late await", "x := 1; await y = 0;"}
          ] do
        test "an action with #{what} is reported as a whole" do
          source = pluscal("go:\n #{unquote(text)}", unquote(syntax))
          assert source =~ "# action go not imported: "
          refute source =~ "next("
        end
      end

      test "the order of labels is reported" do
        source = pluscal("one:\n x := 1;\ntwo:\n y := 1;", unquote(syntax))
        assert source =~ ~S|# order of the labels not imported: "one, two"|
      end

      test "steps without a label are reported" do
        assert pluscal(" x := 1;", unquote(syntax)) =~ "not imported: \"x := 1;\""
      end

      test "what is around the algorithm is read or reported" do
        source =
          pluscal("go:\n x := 1;", unquote(syntax), "Max(a, b) == a\n\nASSUME TRUE", """
          ok ==
              /\\ x >= 0
              /\\ y >= 0

          Min(a, b) == b
          """)

        assert source =~ "invariant(:ok, e(x >= 0 and y >= 0))"
        for text <- ["Max(a, b)", "ASSUME TRUE", "Min(a, b)"], do: assert(source =~ ": \"#{text}")
        # The translation is the algorithm again.
        refute source =~ "pc"
      end
    end
  end

  for {syntax, what, text} <- [
        {:c, "if", "if (x = 0) { x := 1; } else { x := 2; };"},
        {:p, "if", "if x = 0 then x := 1; else x := 2; end if;"},
        {:c, "a loop", "while (x < 3) { x := x + 1; };"},
        {:p, "a loop", "while x < 3 do x := x + 1; end while;"},
        {:c, "a step after either", "either { x := 1; } or { x := 2; }; y := 1;"},
        {:p, "a step after either", "either x := 1; or x := 2; end either; y := 1;"},
        {:c, "a step before either", "y := 1; either { x := 1; } or { x := 2; };"},
        {:p, "a step before either", "y := 1; either x := 1; or x := 2; end either;"},
        {:c, "a step after with", "with (v \\in {1}) { x := v; }; y := 1;"},
        {:p, "a step after with", "with v \\in {1} do x := v; end with; y := 1;"}
      ] do
    test "PlusCal #{syntax}-syntax: an action with #{what} is reported as a whole" do
      source = pluscal("go:\n #{unquote(text)}", unquote(syntax))
      assert source =~ "# action go not imported: "
      refute source =~ "next("
    end
  end

  test "a macro with parameters, and one that is never called, are reported" do
    source =
      "---- MODULE M ----\n(* --algorithm M {\nvariables x = 0;\nmacro put(v) { x := v; }\n" <>
        "macro idle() { x := 0; }\nmacro go() { x := 1; }\n{\nmain: while (TRUE) { go(); put(2); }\n}\n} *)\n====\n"

    source = source |> PlusCalParser.parse() |> PlusCalParser.to_tlx()
    assert source =~ "action :go"
    assert source =~ "# macro idle, which is never called, not imported: "
    assert source =~ "put(2)"
  end

  test "a string stays a string, in the initial value and in an expression" do
    [{module, _}] =
      Code.compile_string("""
      defmodule #{inspect(__MODULE__)}.Strings do
        use TLX.Spec
        variable :s, "idle"
        action :go do
          guard e(s == "idle")
          next :s, "busy"
        end
      end
      """)

    for source <- [tla(TLA.emit(module)), PlusCalRoundTrip.source(module, TLX.Emitter.PlusCalP)] do
      assert source =~ ~S|variable(:s, "idle")|
      assert source =~ ~S|s == "idle"|
      assert source =~ ~S|"busy"|
    end
  end

  describe "an initial map" do
    for map <- [
          %{1 => 0, 2 => 5},
          %{"k" => 1},
          %{true => 0},
          %{a: 1, b: [1, 2]},
          %{},
          %{1 => %{2 => %{}}}
        ] do
      test "#{inspect(map)} comes back from both outputs" do
        [{module, _}] =
          Code.compile_string("""
          defmodule #{inspect(__MODULE__)}.Map#{System.unique_integer([:positive])} do
            use TLX.Spec
            variable :m, #{inspect(unquote(Macro.escape(map)))}
            variable :x, 0
            action :go do
              next :x, 1
            end
          end
          """)

        for source <- [
              tla(TLA.emit(module)),
              PlusCalRoundTrip.source(module, TLX.Emitter.PlusCalC)
            ] do
          [variable | _] =
            source |> PlusCalRoundTrip.compile() |> Extension.get_entities([:variables])

          assert variable.default == unquote(Macro.escape(map))
        end
      end
    end
  end
end
