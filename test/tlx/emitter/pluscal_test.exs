# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.PlusCalTest do
  @moduledoc """
  What PlusCal output contains, leaves out and refuses (ADR-0019).
  `TLX.Integration.VerdictTest` checks with TLC that it means the same as TLA+.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias TLX.Emitter.{Config, PlusCal, PlusCalC, PlusCalP}
  alias TLX.Importer.PlusCalParser
  alias TLX.{PlusCalRoundTrip, VerdictSpecs}

  defp compile(body) do
    name = "#{inspect(__MODULE__)}.S#{System.unique_integer([:positive])}"
    [{module, _}] = Code.compile_string("defmodule #{name} do\nuse TLX.Spec\n#{body}\nend")
    module
  end

  @go "action :go do\n next :x, e(x + 1)\nend\n"

  describe "fairness" do
    test "is left out with the properties that can depend on it, and the file says so" do
      module =
        compile("""
        variable :x, 0
        action :go do
          fairness :weak
          next :x, 1
        end
        property :gets_there, always(eventually(e(x == 1)))
        property :never_two, always(e(x != 2))
        """)

      for syntax <- [:c, :p] do
        output = PlusCal.emit(module, syntax)
        assert output =~ "\\* Left out: fairness of go."
        assert output =~ "\\* Left out: property gets_there."
        refute output =~ "gets_there =="
        assert output =~ "never_two == []("
      end

      config = Config.emit(module, format: :pluscal)
      assert config =~ "PROPERTY never_two"
      refute config =~ "gets_there"
      assert Config.emit(module) =~ "PROPERTY gets_there"
    end

    test "a spec without fairness keeps every property" do
      module = compile("variable :x, 0\n#{@go}property :p, always(eventually(e(x == 1)))")
      output = PlusCalC.emit(module)
      assert output =~ "p == [](<>("
      refute output =~ "Left out"
      assert Config.emit(module, format: :pluscal) =~ "PROPERTY p"
    end

    test "of a process counts for each of its actions" do
      module =
        compile("""
        variable :z, 0
        process :worker do
          set [1, 2]
          fairness :weak
          variable :c, 0
          action :step do
            next :c, 1
          end
        end
        """)

      assert PlusCal.left_out(module).fairness == [:step]
    end
  end

  test "a refinement is left out, and the .cfg does not name it" do
    abstract = compile("variable :x, 0\n#{@go}")

    concrete =
      compile("""
      variable :y, 0
      action :up do
        next :y, e(y + 1)
      end
      refines #{inspect(abstract)} do
        mapping :x, e(y)
      end
      """)

    assert PlusCalC.emit(concrete) =~ "\\* Left out: refinement of S"
    assert Config.emit(concrete) =~ "PROPERTY"
    refute Config.emit(concrete, format: :pluscal) =~ "PROPERTY"
  end

  describe "initial" do
    test "gives a variable one value or one set" do
      module =
        compile("""
        variable :x, type: :integer
        variable :s, type: :any
        initial do
          constraint e(x == 1 and in_set(s, set_of([:a, :b])))
        end
        #{@go}
        """)

      for emitter <- [PlusCalC, PlusCalP] do
        assert emitter.emit(module) =~ "variables\n    x = 1,\n    s \\in {a, b};"
      end
    end

    test "can repeat the default" do
      module = compile("variable :x, 0\ninitial do\n constraint e(x == 0)\nend\n#{@go}")
      assert PlusCalC.emit(module) =~ "variables\n    x = 0;"
    end

    test "raises for anything else" do
      for {variable, constraint} <- [
            {"variable :x, type: :integer", "x > 1"},
            {"variable :x, type: :integer", "x == 1 or x == 2"},
            {"variable :x, type: :integer", "x == 1 and x == 2"},
            {"variable :x, 0", "x == 1"},
            {"variable :x, 0", "in_set(x, set_of([0, 1]))"}
          ] do
        module = compile("#{variable}\ninitial do\n constraint e(#{constraint})\nend\n#{@go}")

        # The message shows the constraint as it was written, or the part at fault.
        assert_raise ArgumentError, ~r/`initial` constraint `(x|in_set\(x)[^{]*` of/, fn ->
          PlusCalC.emit(module)
        end
      end
    end
  end

  test "raises for a name that is a PlusCal keyword" do
    for {keyword, body} <- [
          {:await, "variable :x, 0\naction :await do\n next :x, 1\nend"},
          {:with, "variable :with, 0\naction :go do\n next :with, 1\nend"},
          {:skip, "variable :x, :skip\naction :go do\n next :x, :skip\nend"},
          {:call, "variable :x, 0\naction :go do\n pick :call, [1] do\n next :x, 1\n end\nend"}
        ] do
      module = compile(body)

      for emitter <- [PlusCalC, PlusCalP] do
        assert_raise ArgumentError, ~r/#{inspect(keyword)} as a name/, fn ->
          emitter.emit(module)
        end
      end
    end
  end

  describe "the importer reads it back" do
    # Writing the imported spec again gives the same text, apart from brackets and
    # spaces. That covers names, guards, branches, choices, processes and sets.
    for {module, _, _} <- VerdictSpecs.for_tlc() ++ PlusCalRoundTrip.examples(),
        emitter <- [PlusCalC, PlusCalP] do
      test "#{inspect(module)} through #{inspect(emitter)}" do
        source = PlusCalRoundTrip.source(unquote(module), unquote(emitter))
        refute source =~ "not imported"
        again = PlusCalRoundTrip.compile(source)

        assert normal(unquote(emitter).emit(again)) ==
                 normal(unquote(emitter).emit(unquote(module)))
      end
    end

    # The importer does not read EXTENDS. Atoms are imported as constants too, so
    # the order of CONSTANTS can change. Fairness is not in the file.
    defp normal(text) do
      text
      |> String.split("\n")
      |> Enum.reject(&(&1 =~ ~r/^(EXTENDS|CONSTANTS|\\\* Left out)/))
      |> Enum.join()
      |> String.replace(~r/MODULE \w+|algorithm \w+|[()\s]/, "")
    end
  end

  test "the importer still reads the form of TLX 0.5.10" do
    c = """
    ---- MODULE Old ----
    (* --algorithm Old {
    variables
        s = "idle",
        n = 0;

    {
        main:
        while (TRUE) {
            either {
                start:
                    await s = "idle";
                    s := "busy";
                    n := n + 1;
            }
            or {
                stop:
                    s := "idle";
            }
        }
    }
    } *)
    ====
    """

    p = """
    ---- MODULE Old ----
    (* --algorithm Old
    variables
        s = "idle",
        n = 0;

    begin
        main:
        while TRUE do
            either
                start:
                    await s = "idle";
                    s := "busy";
                    n := n + 1;
            or
                stop:
                    s := "idle";
            end either;
        end while;
    end algorithm; *)
    ====
    """

    for text <- [c, p] do
      source = import_text(text)
      assert source =~ "variable(:s, :idle)"
      assert source =~ ~r/action :start do\s+await\(e\(s == :idle\)\)\s+next\(:s, :busy\)/
      assert source =~ "next(:n, e(n + 1))"
      assert source =~ ~r/action :stop do\s+next\(:s, :idle\)/
      refute source =~ ":main"
      refute source =~ "not imported"
    end
  end

  test "the importer says what it leaves out of a hand-written algorithm" do
    source =
      import_text("""
      ---- MODULE Hand ----
      (* --algorithm Hand {
      variables
          processed = {1, 2}, x = 0;

      macro go() {
          await x = 0;
          await 1 \\in processed;
          with (v = 3) { x := v; }
      }

      fair process (worker \\in {1, 2})
      variables y \\in {1, 2};
      {
          lp:
          while (TRUE) { go(); x := 9; }
      }
      } *)
      ====
      """)

    assert source =~ "variable(:processed, MapSet.new([1, 2]))"
    assert source =~ "await(e(x == 0 and in_set(1, processed)))"
    assert source =~ "pick :v, e(set_of([3])) do"
    assert source =~ ~s(not imported: "fair process worker")
    assert source =~ "not imported: \"y \\\\in {1, 2}\""
    assert source =~ ~r/not imported: ".*x := 9/
  end

  defp import_text(text) do
    {source, _log} = with_log(fn -> text |> PlusCalParser.parse() |> PlusCalParser.to_tlx() end)
    source
  end
end
