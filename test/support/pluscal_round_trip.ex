# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.PlusCalRoundTrip do
  @moduledoc "Writes a spec to PlusCal and imports it back, for the importer tests."

  alias TLX.Importer.PlusCalParser

  # {module, verdict, constants}
  @examples [
    {Examples.DoorLock, :holds, []},
    {Examples.Mutex, :holds, []},
    {Examples.MutexBuggy, :violated, []},
    {Examples.ProducerConsumer, :holds, [max_buf: 3, max_items: 5]},
    {Examples.RaftLeader, :holds, [max_term: 2]},
    {Examples.TwoPhaseCommit, :holds, []},
    {Examples.CacheSpec, :holds, []},
    {Examples.ConnectionSpec, :holds, []},
    {Examples.AppSupervisorSpec, :holds, []}
  ]

  @doc "The examples, loaded. PlusCal does not write the value of a constant, so it is given here."
  def examples do
    for file <- ~w(door_lock mutex producer_consumer raft_leader two_phase_commit
                  patterns/gen_server patterns/state_machine patterns/supervisor),
        do: Code.require_file("examples/#{file}.ex", File.cwd!())

    @examples
  end

  @doc "Returns the source that the importer writes for the PlusCal of `module`."
  def source(module, emitter),
    do: module |> emitter.emit() |> PlusCalParser.parse() |> PlusCalParser.to_tlx()

  @doc "Compiles an imported source under a name of its own."
  def compile(source) do
    name = "Imported#{System.unique_integer([:positive])}"
    source = String.replace(source, ~r/defspec \w+ do/, "defspec #{name} do", global: false)
    [{module, _} | _] = Code.compile_string(source)
    module
  end
end
