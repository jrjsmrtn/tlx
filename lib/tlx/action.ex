# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Action do
  @moduledoc "IR struct for an `action` DSL entity — holds guard, transitions, branches, and fairness."
  defstruct [
    :name,
    :guard,
    :await,
    :fairness,
    :__identifier__,
    :__spark_metadata__,
    transitions: [],
    branches: [],
    with_choices: []
  ]

  @doc false
  # No emitter has a meaning for both in one action, and each would drop one.
  def reject_branch_with_pick!(%__MODULE__{branches: [_ | _], with_choices: [_ | _]} = action) do
    raise ArgumentError,
          "action #{inspect(action.name)} uses both `branch` and `pick`. " <>
            "Split it into one action for each."
  end

  def reject_branch_with_pick!(action), do: action
end
