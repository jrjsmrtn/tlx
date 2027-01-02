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
  alias TLX.{GeneratedExpressions, PlusCalRoundTrip, SANYHelper, Simulator, TLC, VerdictSpecs}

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
    assert_all(VerdictSpecs.for_tlc(), &tlc_verdict(&1, dir))
  end

  test "TLC agrees with the expected result of every example", %{dir: dir} do
    assert_all(@examples, &tlc_verdict(&1, dir))
  end

  # The same answer, and the same number of states. Properties are left out,
  # because PlusCal output leaves out those that need fairness.
  test "an example imported from PlusCal behaves like the original", %{dir: dir} do
    examples = PlusCalRoundTrip.examples()

    expected =
      examples
      |> Task.async_stream(fn {module, _, _} -> count_states(module, [], dir) end,
        max_concurrency: 4,
        timeout: 120_000
      )
      |> Enum.map(fn {:ok, counted} -> counted end)

    table =
      for {{module, verdict, constants}, counted} <- Enum.zip(examples, expected),
          emitter <- [PlusCalC, PlusCalP] do
        assert counted == verdict or match?({^verdict, n} when is_integer(n), counted)
        again = module |> PlusCalRoundTrip.source(emitter) |> PlusCalRoundTrip.compile()
        {again, counted, constants}
      end

    assert_all(table, fn {module, _counted, constants} ->
      count_states(module, constants, dir)
    end)
  end

  defp count_states(module, constants, dir) do
    {tla, cfg} = write(module, TLA.emit(module), constants, dir)
    File.write!(cfg, String.replace(File.read!(cfg), ~r/^PROPERTY.*$/m, ""))

    {status, result} =
      case TLC.check(tla, cfg, tlc_opts(tla)) do
        {:ok, result} -> {:holds, result}
        {:error, {:invariant, _}, result} -> {:violated, result}
        {:error, kind, result} -> {kind, %{states: String.slice(result.raw, -800, 800)}}
      end

    # TLC stops at the first violation, so the count depends on the order.
    if status == :violated, do: :violated, else: {status, result.states}
  end

  test "SANY accepts the skill's enrichment example", %{dir: dir} do
    path = "usage-rules/skills/formal-spec/examples/enrichment_example.ex"
    [{module, _} | _] = Code.compile_file(path)
    {tla, _cfg} = write(module, TLA.emit(module), [], dir)
    assert {:ok, _} = SANYHelper.sany_check(tla)
  end

  # Every member must leave the start state, so fairness has to cover each one.
  for {name, fairness, verdict} <- [
        {:FairAction, "action :go do\n fairness :weak\n", :holds},
        {:FairProcess, "fairness :weak\n action :go do\n", :holds},
        {:Unfair, "action :go do\n", :violated}
      ] do
    test "a liveness property of a process: #{name}", %{dir: dir} do
      [{module, _} | _] =
        Code.compile_string("""
        defmodule #{inspect(__MODULE__)}.#{unquote(name)} do
          use TLX.Spec
          variable :z, 0
          process :worker do
            set [1, 2]
            variable :c, 0
            #{unquote(fairness)}
              guard(e(c == 0))
              next :c, 1
            end
          end
          property :done, always(eventually(forall(:p, [1, 2], e(at(c, p) == 1))))
        end
        """)

      assert tlc_verdict({module, nil, []}, dir) |> liveness() == unquote(verdict)
    end
  end

  defp liveness({:liveness, _output}), do: :violated
  defp liveness(other), do: other

  for emitter <- [PlusCalC, PlusCalP] do
    test "TLC agrees with the table, through #{inspect(emitter)}", %{dir: dir} do
      assert_all(VerdictSpecs.for_tlc(), &pluscal_verdict(unquote(emitter), &1, false, dir))
    end

    test "TLC agrees with the examples, through #{inspect(emitter)}", %{dir: dir} do
      assert_all(@examples, &pluscal_verdict(unquote(emitter), &1, false, dir))
    end

    test "#{inspect(emitter)} output stops only where the TLA+ does", %{dir: dir} do
      # These never stop, so checking for deadlocks must find none.
      endless = [VerdictSpecs.Toggle, VerdictSpecs.Swap, VerdictSpecs.ProcTwoOfThree]
      table = Enum.filter(VerdictSpecs.for_tlc(), &(elem(&1, 0) in endless))
      assert length(table) == 3
      assert_all(table, &pluscal_verdict(unquote(emitter), &1, true, dir))
    end
  end

  defp pluscal_verdict(emitter, {module, _verdict, constants}, deadlock, dir) do
    {tla, cfg} = write(module, emitter.emit(module), constants, dir, format: :pluscal)

    with {:ok, _} <- SANYHelper.pcal_trans(tla),
         do: verdict(TLC.check(tla, cfg, Keyword.put(tlc_opts(tla), :deadlock, deadlock)))
  end

  # Seeds are fixed, so a failure can be repeated.
  for {seed, form, emitter} <- [
        {:by_hand, :quoted, TLA},
        {11, :quoted, TLA},
        {12, :direct, TLA},
        {13, :quoted, PlusCalC}
      ] do
    test "TLC and the simulator agree on expressions: #{seed}, #{form}, #{inspect(emitter)}",
         %{dir: dir} do
      expressions =
        if unquote(seed) == :by_hand,
          do: GeneratedExpressions.by_hand(),
          else: GeneratedExpressions.list(300, unquote(seed))

      name = Module.concat(__MODULE__, "Expressions_#{unquote(seed)}")
      module = GeneratedExpressions.spec(name, expressions, unquote(form))

      assert {:error, {:invariant, :running}, states} = Simulator.simulate(module, runs: 1)
      {tla, cfg} = write(module, unquote(emitter).emit(module), [], dir)
      if unquote(emitter) == PlusCalC, do: assert({:ok, _} = SANYHelper.pcal_trans(tla))
      result = TLC.check(tla, cfg, tlc_opts(tla))
      assert {:error, {:invariant, "running"}, %{trace: trace}} = result

      wrong =
        for {expression, i} <- Enum.with_index(expressions, 1),
            expected = states |> List.last() |> Map.fetch!(:"r#{i}"),
            [_, value] = Regex.run(~r/^\/\\ r#{i} = (.*)$/m, List.last(trace)),
            value != expected |> to_string() |> String.upcase(),
            do: {Macro.to_string(expression), expected, value}

      assert wrong == []
    end
  end

  test "an invariant that is false in the first state is named, with the state", %{dir: dir} do
    [{module, _}] =
      Code.compile_string("""
      defmodule #{inspect(__MODULE__)}.FalseAtFirst do
        use TLX.Spec
        variable :n, 1
        action :go do
          next :n, 2
        end
        invariant :not_one, e(n != 1)
      end
      """)

    {tla, cfg} = write(module, TLA.emit(module), [], dir)
    assert {:error, {:invariant, "not_one"}, result} = TLC.check(tla, cfg, tlc_opts(tla))
    assert [state] = result.trace
    assert state =~ "n = 1"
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
    verdict(TLC.check(tla, cfg, tlc_opts(tla)))
  end

  defp verdict({:ok, _result}), do: :holds
  defp verdict({:error, {:invariant, _name}, _result}), do: :violated
  defp verdict({:error, kind, result}), do: {kind, String.slice(result.raw, -1500, 1500)}

  defp tlc_opts(tla) do
    [
      tla2tools: Path.expand(SANYHelper.tla2tools_path()),
      workers: "1",
      deadlock: false,
      tmp_dir: Path.dirname(tla)
    ]
  end

  # Each spec gets its own directory, because the tools leave files behind.
  defp write(module, tla, constants, dir, opts \\ []) do
    name = module |> Module.split() |> List.last()
    dir = Path.join(dir, name)
    File.mkdir_p!(dir)
    {sets, scalars} = Enum.split_with(constants, fn {_name, value} -> is_list(value) end)

    File.write!(Path.join(dir, name <> ".tla"), tla <> "\n")

    File.write!(
      Path.join(dir, name <> ".cfg"),
      Config.emit(
        module,
        [model_values: Map.new(sets), constant_values: Map.new(scalars)] ++ opts
      )
    )

    {Path.join(dir, name <> ".tla"), Path.join(dir, name <> ".cfg")}
  end
end
