# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Integration.ExploreTest do
  @moduledoc """
  `Simulator.explore/2` finds as many distinct states as TLC.
  """
  use ExUnit.Case, async: true

  alias TLX.Emitter.Config
  alias TLX.Emitter.TLA
  alias TLX.SANYHelper
  alias TLX.Simulator
  alias TLX.TLC
  alias TLX.VerdictSpecs

  @moduletag :integration

  for file <- ~w(door_lock mutex producer_consumer raft_leader two_phase_commit) do
    Code.require_file("examples/#{file}.ex", File.cwd!())
  end

  @examples [
    Examples.DoorLock,
    Examples.Mutex,
    Examples.MutexBuggy,
    Examples.ProducerConsumer,
    Examples.RaftLeader,
    Examples.TwoPhaseCommit
  ]

  setup do
    if SANYHelper.available?() do
      dir = SANYHelper.tmp_dir("tlx_explore")
      on_exit(fn -> File.rm_rf!(dir) end)
      {:ok, dir: dir}
    else
      flunk("tla2tools.jar not found. Set TLA2TOOLS or install it.")
    end
  end

  test "explore and TLC find the same number of states", %{dir: dir} do
    specs = VerdictSpecs.all() ++ for(module <- @examples, do: {module, nil, []})

    results =
      specs
      |> Task.async_stream(&compare(&1, dir), max_concurrency: 4, timeout: 60_000)
      |> Enum.map(fn {:ok, result} -> result end)

    # Without its invariant, this one has no end.
    assert for({module, :endless} <- results, do: module) == [VerdictSpecs.PickExpr]
    assert for({_, mine, tlc} = result when mine != tlc <- results, do: result) == []
    assert length(results) == length(specs)
  end

  defp compare({module, _verdict, constants}, dir) do
    case Simulator.explore(module, constants: constants) do
      {:ok, steps} -> {module, map_size(steps), tlc_states(module, constants, dir)}
      {:error, _limit} -> {module, :endless}
    end
  end

  defp tlc_states(module, constants, dir) do
    name = module |> Module.split() |> List.last()
    dir = Path.join(dir, name)
    File.mkdir_p!(dir)
    {sets, scalars} = Enum.split_with(constants, fn {_name, value} -> is_list(value) end)
    cfg = Config.emit(module, model_values: Map.new(sets), constant_values: Map.new(scalars))

    # TLC stops at the first violation, so it must not know the invariants.
    cfg = cfg |> String.split("\n") |> Enum.reject(&(&1 =~ ~r/^(INVARIANT|PROPERTY)/))

    File.write!(Path.join(dir, name <> ".tla"), TLA.emit(module) <> "\n")
    File.write!(Path.join(dir, name <> ".cfg"), Enum.join(cfg, "\n"))

    result =
      TLC.check(Path.join(dir, name <> ".tla"), Path.join(dir, name <> ".cfg"),
        tla2tools: Path.expand(SANYHelper.tla2tools_path()),
        workers: "1",
        deadlock: false,
        tmp_dir: dir
      )

    case result do
      {:ok, %{states: states}} -> states
      {:error, kind, %{raw: raw}} -> {kind, String.slice(raw, -800, 800)}
    end
  end
end
