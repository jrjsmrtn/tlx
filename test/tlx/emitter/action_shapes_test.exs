# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.ActionShapesTest do
  use ExUnit.Case, async: true

  alias TLX.Emitter.{PlusCalC, PlusCalP, TLA}
  alias TLX.Importer.Codegen
  alias TLX.VerdictSpecs, as: V

  test "transitions shared by all branches are part of each branch" do
    tla = TLA.emit(V.BranchShared)
    assert length(String.split(tla, "n' = n + 1")) == 3
    refute tla =~ "UNCHANGED"

    for emitter <- [PlusCalC, PlusCalP],
        do: assert(emitter.emit(V.BranchShared) =~ "n := n + 1 || x := ")
  end

  test "picks are nested, and transitions beside them are kept" do
    assert TLA.emit(V.TwoPicks) =~ "\\E v \\in {1, 2} : \\E w \\in {3, 4} :"
    refute TLA.emit(V.TwoPicks) =~ "UNCHANGED"
    assert TLA.emit(V.PickShared) =~ "n' = n + 1"

    for emitter <- [PlusCalC, PlusCalP],
        do: assert(emitter.emit(V.PickShared) =~ "n := n + 1 || x := ")
  end

  test "pick formats every kind of set" do
    for {spec, set} <- [
          {V.PickList, "{1, 2}"},
          {V.PickSetOf, "{1, 2}"},
          {V.PickRange, "1..3"},
          {V.PickExpr, "1..x + 1"},
          {V.PickConstant, "nodes"},
          {V.PickEmpty, "{}"}
        ] do
      assert TLA.emit(spec) =~ "\\E v \\in #{set} :"
      assert PlusCalC.emit(spec) =~ "with (v \\in #{set})"
      assert PlusCalP.emit(spec) =~ "with v \\in #{set} do"
    end
  end

  test "a list is a sequence as a value, and a set after \\in" do
    assert TLA.emit(V.ListValues) =~ "q' = << 1, 2 >>"
    assert TLA.emit(V.ForallBad) =~ "\\A i \\in {1, 2} :"
  end

  test "type_ok leaves out a variable that pick assigns" do
    refute TLA.emit(V.PickAtoms) =~ "type_ok"
  end

  test "branch and pick in one action are refused" do
    [{module, _}] =
      Code.compile_string("""
      defmodule #{inspect(__MODULE__)}.Mixed do
        use TLX.Spec
        variable :x, 0
        action :go do
          branch :a do
            next :x, 1
          end
          pick :v, [1] do
            next :x, e(v)
          end
        end
      end
      """)

    for emitter <- [TLA, PlusCalC, PlusCalP],
        do: assert_raise(ArgumentError, ~r/:go/, fn -> emitter.emit(module) end)
  end

  test "the importer writes list, set and nil defaults as Elixir" do
    source =
      Codegen.to_tlx(%{
        module_name: "D",
        variables: ~w(a b c d e),
        init: ["a = <<  >>", "b = << 1, 2 >>", "c = {1, 2}", "d = nil", "e = [x \\in {} |-> 0]"]
      })

    assert source =~ "variable(:a, default: [])"
    assert source =~ "variable(:b, [1, 2])"
    assert source =~ "variable(:c, MapSet.new([1, 2]))"
    assert source =~ "variable(:d, nil)"
    assert source =~ "variable(:e, %{})"
  end

  test "the importer never turns a default into code" do
    attacks = [
      "a); System.halt(1",
      "<<1, a); System.halt(1)>>",
      "{1]) ; System.halt(1)}",
      "1\nSystem.halt(1)",
      "\"a\#{System.halt(1)}\""
    ]

    for attack <- attacks do
      source = Codegen.to_tlx(%{module_name: "D", variables: ["a"], init: ["a = " <> attack]})
      {_ast, calls} = Macro.prewalk(Code.string_to_quoted!(source), [], &{&1, [&1 | &2]})
      refute Enum.any?(calls, &match?({:., _, [{:__aliases__, _, [:System]}, _]}, &1)), source
    end
  end
end
