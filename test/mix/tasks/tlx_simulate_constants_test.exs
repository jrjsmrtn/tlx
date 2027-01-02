# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule Mix.Tasks.Tlx.SimulateConstantsTest do
  use ExUnit.Case

  import ExUnit.CaptureIO

  alias Mix.Tasks.Tlx.{Simulate, Watch}

  @opts ["--runs", "100", "--steps", "12", "--seed", "3"]

  defp simulate(spec, args) do
    capture_io(:stderr, fn ->
      capture_io(fn ->
        Simulate.run([inspect(Module.concat(TLX.VerdictSpecs, spec)) | args ++ @opts])
      end)
    end)
  end

  test "--constant overrides the declared value" do
    simulate(Constant, [])
    assert_raise Mix.Error, fn -> simulate(Constant, ["--constant", "max=5"]) end
  end

  test "--model-values gives a constant its set" do
    assert_raise ArgumentError, ~r/:nodes/, fn -> simulate(PickConstant, []) end
    assert_raise Mix.Error, fn -> simulate(PickConstant, ["--model-values", "nodes=1,2"]) end
    simulate(PickConstant, ["-m", "nodes=n1,n3"])
  end

  test "malformed options are refused" do
    assert_raise Mix.Error, ~r/name=value/, fn -> simulate(Constant, ["--constant", "max"]) end
    assert_raise Mix.Error, ~r/name=v1,v2/, fn -> simulate(Constant, ["-m", "nodes"]) end
  end

  test "tlx.watch says which dependency is missing" do
    assert_raise Mix.Error, ~r/\{:file_system, /, fn ->
      Watch.require_file_system!(NotInstalled)
    end

    assert Watch.require_file_system!(FileSystem) == nil
  end
end
