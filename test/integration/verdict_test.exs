# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Integration.VerdictTest do
  @moduledoc """
  TLC gives the answers listed in `TLX.VerdictSpecs`, as the simulator does in
  `TLX.SimulatorVerdictTest`, and accepts every example.
  """
  use ExUnit.Case

  @moduletag :integration

  alias TLX.Emitter.{Config, PlusCalC, PlusCalP, TLA}
  alias TLX.{SANYHelper, TLC, VerdictSpecs}

  for file <- ~w(door_lock mutex producer_consumer raft_leader two_phase_commit
                patterns/gen_server patterns/state_machine patterns/supervisor) do
    Code.require_file("examples/#{file}.ex", File.cwd!())
  end

  # {module, verdict, constants}
  @examples [
    {Examples.DoorLock, :holds, []},
    {Examples.Mutex, :holds, []},
    {Examples.MutexBuggy, :violated, []},
    {Examples.ProducerConsumer, :holds, []},
    {Examples.RaftLeader, :holds, []},
    {Examples.TwoPhaseCommit, :holds, []},
    {Examples.CacheSpec, :holds, []},
    {Examples.ConnectionSpec, :holds, []},
    {Examples.AppSupervisorSpec, :holds, []}
  ]

  setup do
    if SANYHelper.available?() do
      dir = SANYHelper.tmp_dir("tlx_verdict")
      on_exit(fn -> File.rm_rf!(dir) end)
      {:ok, dir: dir}
    else
      IO.puts("Skipping verdict integration tests: tla2tools.jar not found")
      :skip
    end
  end

  test "TLC agrees with the table", %{dir: dir} do
    assert_all(VerdictSpecs.all(), &tlc_verdict(&1, dir))
  end

  test "TLC agrees with the expected result of every example", %{dir: dir} do
    assert_all(@examples, &tlc_verdict(&1, dir))
  end

  for emitter <- [PlusCalC, PlusCalP] do
    test "#{inspect(emitter)} output translates and parses", %{dir: dir} do
      check = fn {module, verdict, _constants} ->
        {tla, _cfg} = write(module, unquote(emitter).emit(module), [], dir)

        with {:ok, _} <- SANYHelper.pcal_trans(tla), {:ok, _} <- SANYHelper.sany_check(tla) do
          verdict
        end
      end

      assert_all(VerdictSpecs.all(), check)
    end
  end

  # Runs the checks in parallel, and reports every disagreement at once.
  defp assert_all(table, check) do
    wrong =
      table
      |> Task.async_stream(&{elem(&1, 0), elem(&1, 1), check.(&1)},
        max_concurrency: 4,
        timeout: 120_000
      )
      |> Enum.flat_map(fn
        {:ok, {_module, same, same}} -> []
        {:ok, {module, expected, got}} -> [{module, expected, got}]
      end)

    assert wrong == []
  end

  defp tlc_verdict({module, _verdict, constants}, dir) do
    {tla, cfg} = write(module, TLA.emit(module), constants, dir)

    # Many of these specs stop on purpose.
    case TLC.check(tla, cfg,
           tla2tools: Path.expand(SANYHelper.tla2tools_path()),
           workers: "1",
           deadlock: false,
           tmp_dir: Path.dirname(tla)
         ) do
      {:ok, _result} -> :holds
      {:error, {:invariant, _name}, _result} -> :violated
      {:error, kind, result} -> {kind, String.slice(result.raw, -1500, 1500)}
    end
  end

  # Each spec gets its own directory, because the tools leave files behind.
  defp write(module, tla, constants, dir) do
    name = module |> Module.split() |> List.last()
    dir = Path.join(dir, name)
    File.mkdir_p!(dir)
    {sets, scalars} = Enum.split_with(constants, fn {_name, value} -> is_list(value) end)

    File.write!(Path.join(dir, name <> ".tla"), tla <> "\n")

    File.write!(
      Path.join(dir, name <> ".cfg"),
      Config.emit(module, model_values: Map.new(sets), constant_values: Map.new(scalars))
    )

    {Path.join(dir, name <> ".tla"), Path.join(dir, name <> ".cfg")}
  end
end
