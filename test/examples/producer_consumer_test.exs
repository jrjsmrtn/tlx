# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule Examples.ProducerConsumerTest do
  use ExUnit.Case

  alias TLX.Emitter.Config
  alias TLX.Emitter.TLA
  alias TLX.Simulator

  Code.require_file("examples/producer_consumer.ex", File.cwd!())

  describe "producer-consumer compilation" do
    test "emits valid TLA+" do
      output = TLA.emit(Examples.ProducerConsumer)

      assert output =~ "---- MODULE ProducerConsumer ----"
      assert output =~ "CONSTANTS max_buf"
      assert output =~ "VARIABLES buf_size, produced, consumed"
      assert output =~ "produce =="
      assert output =~ "consume =="
      assert output =~ "buffer_bounded =="
      assert output =~ "consumption_valid =="
      assert output =~ "WF_vars(produce)"
      assert output =~ "WF_vars(consume)"
    end

    test "emits config with constants and invariants" do
      output = Config.emit(Examples.ProducerConsumer, model_values: %{max_buf: ["3"]})

      assert output =~ "CONSTANT max_buf = {3}"
      assert output =~ "INVARIANT buffer_bounded"
      assert output =~ "INVARIANT consumption_valid"
      assert output =~ "PROPERTY eventually_consumed"
    end
  end

  describe "producer-consumer simulation" do
    test "invariants hold under random walks" do
      assert {:ok, stats} =
               Simulator.simulate(Examples.ProducerConsumer,
                 runs: 500,
                 steps: 100,
                 seed: 42
               )

      assert stats.runs == 500
    end
  end
end
