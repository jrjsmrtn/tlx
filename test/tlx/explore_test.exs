# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.ExploreTest do
  use ExUnit.Case, async: true

  alias TLX.DoorSpec
  alias TLX.Simulator
  alias TLX.VerdictSpecs.PickExpr

  test "finds every state and the steps from it" do
    assert {:ok, steps} = Simulator.explore(DoorSpec)
    # closed, open, and locked with 0 to 3 wrong codes
    assert map_size(steps) == 6

    assert Enum.sort(steps[%{state: :locked, tries: 2}]) == [
             right_code: %{state: :closed, tries: 0},
             wrong_code: %{state: :locked, tries: 3}
           ]

    assert steps[%{state: :locked, tries: 3}] == []
  end

  test "accepts a limit that is just enough, and no less" do
    {:ok, steps} = Simulator.explore(DoorSpec)
    count = steps |> Map.values() |> Enum.concat() |> length()

    assert {:ok, ^steps} = Simulator.explore(DoorSpec, max_states: 6, max_steps: count)
    assert {:error, :max_states} = Simulator.explore(DoorSpec, max_states: 5)
    assert {:error, :max_steps} = Simulator.explore(DoorSpec, max_steps: count - 1)
  end

  test "stops soon on a spec without an end" do
    {time, result} = :timer.tc(fn -> Simulator.explore(PickExpr) end)
    assert {:error, :max_steps} = result
    assert time < 5_000_000
  end
end
