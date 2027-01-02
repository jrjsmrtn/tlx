# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.PlusCalExamplesTest do
  @moduledoc """
  Every example, written to PlusCal and imported back, keeps its meaning.
  `TLX.Integration.VerdictTest` compares the two with TLC.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias Spark.Dsl.Extension
  alias TLX.Emitter.{PlusCalC, PlusCalP}
  alias TLX.Importer.PlusCalParser
  alias TLX.{PlusCalRoundTrip, Simulator}

  for {module, verdict, constants} <- PlusCalRoundTrip.examples(),
      emitter <- [PlusCalC, PlusCalP] do
    test "#{inspect(module)} through #{inspect(emitter)}" do
      source = PlusCalRoundTrip.source(unquote(module), unquote(emitter))
      refute source =~ "not imported"
      refute source =~ "action :main"

      again = PlusCalRoundTrip.compile(source)
      assert shape(again) == shape(unquote(module))
      opts = [runs: 300, steps: 40, seed: 7, constants: Map.new(unquote(constants))]

      case unquote(verdict) do
        :holds -> assert {:ok, _} = Simulator.simulate(again, opts)
        :violated -> assert {:error, {:invariant, _}, _} = Simulator.simulate(again, opts)
      end
    end
  end

  # Each action, with the variables it sets and those of each of its branches
  defp shape(module) do
    for action <- Extension.get_entities(module, [:actions]) do
      {action.name, variables(action), action.guard != nil,
       Enum.map(action.branches, &{variables(&1), &1.guard != nil})}
    end
  end

  defp variables(%{transitions: transitions}),
    do: transitions |> Enum.map(& &1.variable) |> Enum.sort()

  defp import_action(body) do
    text = """
    ---- MODULE M ----
    (* --algorithm M {
    variables
        x = 0;

    {
        go:
    #{body}
    }
    } *)
    ====
    """

    {source, _log} = with_log(fn -> text |> PlusCalParser.parse() |> PlusCalParser.to_tlx() end)
    source
  end

  test "reads atoms, sets, quantifiers and function values" do
    for {pluscal, tlx} <- [
          {~S(x = "idle"), "x == :idle"},
          {~S(x = "nil"), "x == nil"},
          {~S(x \in {"a", "b"}), "in_set(x, set_of([:a, :b]))"},
          {~S(\A i \in {1, 2} : i # x), "forall(:i, set_of([1, 2]), i != x)"},
          {~S(f[x] = 1), "at(f, x) == 1"},
          # Not the name of an atom, so it stays a string
          {~S(x = "two words"), ~S(x == "two words")},
          {~S(x = "true"), ~S(x == "true")},
          {~S(x = "a \" b"), ~S(x == "a \" b")}
        ] do
      assert import_action("        await #{pluscal};\n        x := 1;") =~ "await(e(#{tlx}))"
      assert import_action("        x := (#{pluscal});") =~ "next(:x, e(#{tlx}))"
    end
  end

  test "keeps the branches of an action, with their guards" do
    source =
      import_action("""
              either {
                  await x = 0;
                  x := {1, 2};
              }
              or {
                  x := "done";
              }
      """)

    assert source =~
             ~r/branch :branch_1 do\s+guard\(e\(x == 0\)\)\s+next\(:x, e\(set_of\(\[1, 2\]\)\)\)/

    assert source =~ ~r/branch :branch_2 do\s+next\(:x, :done\)/
  end
end
