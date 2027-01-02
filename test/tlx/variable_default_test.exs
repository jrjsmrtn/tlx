# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.VariableDefaultTest do
  use ExUnit.Case, async: true

  alias Spark.Dsl.Extension
  alias TLX.Emitter.{Config, PlusCalC, PlusCalP, TLA}
  alias TLX.Emitter.Elixir, as: ElixirEmitter
  alias TLX.Verifiers.InitialValue

  defp compile(name, body) do
    [{module, _} | _] =
      Code.compile_string(
        "defmodule #{inspect(__MODULE__)}.#{name} do\nuse TLX.Spec\n#{body}\nend"
      )

    module
  end

  defp default(module) do
    [variable] = Extension.get_entities(module, [:variables])
    {variable.has_default?, variable.default}
  end

  for {name, declaration, expected, init} <- [
        {:Nil, "variable :v, nil", {true, nil}, "v = nil"},
        {:NilOption, "variable :v, default: nil", {true, nil}, "v = nil"},
        {:NilBlock, "variable :v do\n default nil\nend", {true, nil}, "v = nil"},
        {:NilTyped, "variable :v, nil, type: :atom", {true, nil}, "v = nil"},
        {:EmptyOption, "variable :v, default: []", {true, []}, "v = <<  >>"},
        {:EmptyBlock, "variable :v do\n default []\nend", {true, []}, "v = <<  >>"},
        {:Zero, "variable :v, 0", {true, 0}, "v = 0"},
        {:False, "variable :v, false", {true, false}, "v = FALSE"}
      ] do
    test "#{declaration} |> Init" do
      module = compile(unquote(name), unquote(declaration) <> "\naction :go do\n next :v, 1\nend")
      assert default(module) == unquote(Macro.escape(expected))
      assert TLA.emit(module) =~ "    /\\ " <> unquote(init) <> "\n"
      assert InitialValue.verify(module.spark_dsl_config()) == :ok

      source =
        ElixirEmitter.emit(module)
        |> String.replace("#{unquote(name)} do", "#{unquote(name)}Again do")

      assert [{again, _}] = Code.compile_string(source)
      assert default(again) == default(module)
    end
  end

  describe "no initial value" do
    test "warns, and names the fix for an empty list" do
      for {name, declaration} <- [{:Bare, "variable :v"}, {:EmptyList, "variable :v, []"}] do
        module = compile(name, declaration <> "\naction :go do\n next :v, 1\nend")
        assert default(module) == {false, nil}
        assert {:warn, [warning]} = InitialValue.verify(module.spark_dsl_config())
        assert warning =~ "variable :v, default: []"
      end
    end

    test "does not warn when `initial` constrains the variable" do
      module = compile(:Constrained, "variable :v\ninitial do\n constraint(e(v == 1))\nend")
      assert InitialValue.verify(module.spark_dsl_config()) == :ok
    end
  end

  describe "nil as a value (ADR-0017)" do
    test "is declared as a model value, without listing it in atoms" do
      module =
        compile(:Declared, "atoms [:a]\nvariable :v, nil\naction :go do\n next :v, :a\nend")

      assert TLA.emit(module) =~ "CONSTANTS a, nil\n"
      assert Config.emit(module) =~ "CONSTANT nil = nil\n"
      assert PlusCalC.emit(module) =~ "CONSTANTS a, nil\n"
      assert PlusCalC.emit(module) =~ "v = nil"
      assert PlusCalP.emit(module) =~ "v = nil"
    end

    test "is not declared in a spec that does not use it" do
      module = compile(:Unused, "variable :v, 0\naction :go do\n next :v, 1\nend")
      refute TLA.emit(module) =~ "nil"
      refute Config.emit(module) =~ "nil"
    end
  end
end
