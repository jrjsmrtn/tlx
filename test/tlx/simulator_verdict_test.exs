# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.SimulatorVerdictTest do
  @moduledoc "The simulator must never report OK for something it did not check."
  use ExUnit.Case, async: true

  alias TLX.Simulator

  for {module, verdict, constants} <- TLX.VerdictSpecs.all() do
    test "#{inspect(module)}: the invariant is #{verdict}" do
      opts = [runs: 200, steps: 12, seed: 7, constants: Map.new(unquote(constants))]
      result = Simulator.simulate(unquote(module), opts)

      case unquote(verdict) do
        :holds -> assert {:ok, _} = result
        :violated -> assert {:error, {:invariant, :safe}, _trace} = result
      end
    end
  end

  defp compile(name, body) do
    [{module, _} | _] =
      Code.compile_string(
        "defmodule #{inspect(__MODULE__)}.#{name} do\nuse TLX.Spec\n#{body}\nend"
      )

    module
  end

  defp assert_refused(name, body, message) do
    module = compile(name, body)
    error = assert_raise ArgumentError, fn -> Simulator.simulate(module, runs: 5, steps: 5) end
    assert error.message =~ message
  end

  describe "raises instead of skipping" do
    test "a process variable with no initial value" do
      assert_refused(
        :ProcNoDefault,
        "variable :x, 0\nprocess :p do\n set [1]\n variable :y\n action :go do\n next :y, 1\n end\nend",
        ":y"
      )
    end

    test "a process over a constant that has no set" do
      assert_refused(
        :ProcNoSet,
        "constant :procs\nvariable :x, 0\nprocess :p do\n set :procs\n action :go do\n next :x, 1\n end\nend",
        ":procs"
      )
    end

    test "initial constraints" do
      assert_refused(
        :Init,
        "variable :x\ninitial do\n constraint(e(x == 5))\nend\naction :go do\n next :x, 5\nend",
        "`initial`"
      )
    end

    test "a pick from a constant that has no set" do
      assert_refused(
        :NoSet,
        "constant :nodes\nvariable :x, 0\naction :go do\n pick :v, :nodes do\n next :x, e(v)\n end\nend",
        ":nodes"
      )
    end

    test "a variable with no initial value" do
      assert_refused(:NoDefault, "variable :x\naction :go do\n next :x, 1\nend", ":x")
    end

    test "arithmetic comparison with an unbound constant" do
      assert_refused(
        :Unbound,
        "constant :max\nvariable :x, 0\naction :go do\n guard(e(x < max))\n next :x, 1\nend",
        "max"
      )
    end

    test "an expression it does not know" do
      assert_refused(
        :Unknown,
        "variable :x, 0\naction :go do\n next :x, 1\nend\ninvariant :i, e(mystery(x))",
        "mystery"
      )
    end

    test "an invariant that is not true or false" do
      assert_refused(
        :NotBoolean,
        "variable :x, 0\naction :go do\n next :x, 1\nend\ninvariant :i, e(x + 1)",
        ":i"
      )
    end

    test "branch and pick in one action" do
      assert_refused(
        :Mixed,
        "variable :x, 0\naction :go do\n branch :a do\n next :x, 1\n end\n pick :v, [1] do\n next :x, e(v)\n end\nend",
        ":go"
      )
    end
  end

  test "the generated type_ok invariant is checked" do
    module = compile(:TypeOk, "variable :s, :a\naction :go do\n next :s, :b\nend")
    assert {:ok, _} = Simulator.simulate(module, runs: 5, steps: 5)
  end
end
