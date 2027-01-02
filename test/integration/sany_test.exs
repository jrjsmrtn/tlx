# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Integration.SANYTest do
  use ExUnit.Case

  @moduletag :integration

  alias TLX.Emitter.{Config, TLA}
  alias TLX.SANYHelper

  # All TLX.Spec modules whose TLA+ output should pass SANY validation.
  # Nested modules are fully qualified (parent.child).
  #
  # Excluded (refinement INSTANCE references abstract module file):
  #   ConcreteCounter
  # Excluded (not a Spark DSL module):
  #   MutexBuggy
  @specs [
    # Expressiveness test specs
    TLX.ExpressivenessTest.IteSpec,
    TLX.ExpressivenessTest.IfSpec,
    TLX.ExpressivenessTest.SetSpec,
    TLX.ExpressivenessTest.LetInSpec,
    TLX.ExpressivenessTest.InitSpec,
    TLX.ExpressivenessTest.PickSpec,
    TLX.ExpressivenessTest.FuncSpec,
    TLX.ExpressivenessTest.ChooseSpec,
    TLX.ExpressivenessTest.FilterSpec,
    TLX.ExpressivenessTest.CaseSpec,
    TLX.ExpressivenessTest.ImpliesSpec,
    TLX.ExpressivenessTest.RangeSpec,
    TLX.ExpressivenessTest.SeqSpec,
    TLX.ExpressivenessTest.DomainSpec,
    TLX.ExpressivenessTest.ExtendsSpec,
    TLX.ExpressivenessTest.RecordSpec,
    TLX.ExpressivenessTest.ExceptManySpec,
    # Emitter test specs
    TLX.Emitter.TLATest.Counter,
    TLX.Emitter.TLATest.TwoVarSpec,
    TLX.Emitter.TLATest.BranchedSpec,
    TLX.Emitter.PlusCalCTest.Counter,
    TLX.Emitter.PlusCalCTest.Provisioner,
    TLX.Emitter.PlusCalCTest.MutexSpec,
    TLX.Emitter.PlusCalPTest.Counter,
    TLX.Emitter.PlusCalPTest.Provisioner,
    TLX.Emitter.PlusCalPTest.MutexSpec,
    TLX.Emitter.ConfigTest.CounterSpec,
    # Explicit atoms (ADR-0016)
    TLX.AtomsDeclarationTest.Door,
    # DSL test
    TLX.DslTest.Counter,
    # Process test
    TLX.ProcessTest.MutualExclusion,
    # Property test
    TLX.PropertyTest.LivenessSpec,
    # Refinement test (abstract only — concrete needs abstract .tla file present)
    TLX.RefinementTest.AbstractCounter,
    # Simulator test
    TLX.SimulatorTest.CorrectCounter,
    TLX.SimulatorTest.BuggyCounter,
    # Edge cases
    TLX.EdgeCasesTest.EmptySpec,
    TLX.EdgeCasesTest.InvariantOnly,
    # TypeOK transformer
    TLX.Transformers.TypeOKTest.EnumSpec,
    TLX.Transformers.TypeOKTest.IntegerSpec,
    TLX.Transformers.TypeOKTest.MixedSpec,
    TLX.Transformers.TypeOKTest.ManualTypeOK,
    # Round-trip test specs
    TLX.Importer.RoundTripTest.Counter,
    TLX.Importer.RoundTripTest.Provisioner,
    # Example specs
    Examples.Mutex,
    Examples.ProducerConsumer,
    Examples.RaftLeader,
    Examples.TwoPhaseCommit
  ]

  setup do
    if SANYHelper.available?() do
      dir = SANYHelper.tmp_dir("tlx_sany")
      on_exit(fn -> File.rm_rf!(dir) end)
      {:ok, dir: dir}
    else
      IO.puts("Skipping SANY integration tests: tla2tools.jar not found")
      :skip
    end
  end

  # Without these, a helper that accepts everything would go unnoticed.
  describe "the SANY check itself" do
    test "accepts a valid module", %{dir: dir} do
      assert {:ok, _} = check(dir, "Good", "VARIABLE x\nInit == x = 0")
    end

    test "rejects an unknown operator, which SANY reports with exit code 0", %{dir: dir} do
      assert {:error, output} = check(dir, "Unknown", "Init == undeclared = 0")
      assert output =~ "Unknown operator"
    end

    test "rejects a syntax error", %{dir: dir} do
      assert {:error, _} = check(dir, "Syntax", "Init == = =")
    end

    defp check(dir, name, body) do
      path = Path.join(dir, "#{name}.tla")
      File.write!(path, "---- MODULE #{name} ----\nEXTENDS Integers\n#{body}\n====\n")
      SANYHelper.sany_check(path)
    end
  end

  test "SANY accepts a refinement whose abstract spec declares constants", %{dir: dir} do
    for spec <- [TLX.AtomsDeclarationTest.Abstract, TLX.AtomsDeclarationTest.Concrete] do
      name = spec |> Module.split() |> List.last()
      File.write!(Path.join(dir, "#{name}.tla"), TLA.emit(spec) <> "\n")
    end

    tla_path = Path.join(dir, "Concrete.tla")
    cfg_path = Path.join(dir, "Concrete.cfg")
    config = Config.emit(TLX.AtomsDeclarationTest.Concrete)

    assert {:ok, _} = SANYHelper.sany_check(tla_path)

    File.write!(cfg_path, config)
    assert {:ok, _} = TLX.TLC.check(tla_path, cfg_path, tlc_opts())

    # The inherited value is really used: at limit = 0 the abstract spec cannot
    # take its step, so the refinement no longer holds.
    assert config =~ "CONSTANT limit = 4"
    File.write!(cfg_path, String.replace(config, "limit = 4", "limit = 0"))
    assert {:error, _, _} = TLX.TLC.check(tla_path, cfg_path, tlc_opts())
  end

  defp tlc_opts, do: [tla2tools: Path.expand(SANYHelper.tla2tools_path()), deadlock: false]

  for spec <- @specs do
    @tag spec: spec
    test "SANY accepts TLA+ output for #{inspect(spec)}", %{dir: dir} do
      spec = unquote(spec)
      name = spec |> Module.split() |> List.last()
      tla_path = Path.join(dir, "#{name}.tla")

      output = TLA.emit(spec)
      File.write!(tla_path, output <> "\n")

      case SANYHelper.sany_check(tla_path) do
        {:ok, _} ->
          :ok

        {:error, sany_output} ->
          flunk("SANY rejected TLA+ output for #{inspect(spec)}:\n#{sany_output}")
      end
    end
  end
end
