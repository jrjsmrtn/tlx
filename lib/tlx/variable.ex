# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Variable do
  @moduledoc """
  IR struct for a `variable` DSL entity — holds name, default, and type annotation.

  `nil` is a valid default, so `has_default?` tells it apart from no default.
  """

  @not_given :__tlx_not_given__

  defstruct [
    :name,
    :type,
    :value,
    :__identifier__,
    :__spark_metadata__,
    default: @not_given,
    has_default?: true
  ]

  @doc false
  def not_given, do: @not_given

  @doc false
  # A default can be the second argument (`value`) or the `default` option.
  #
  # Spark drops an argument that is `nil`, and passes `not_given/0` when there is
  # no argument. So a `nil` value here means that the spec says `nil`.
  def set_default(%__MODULE__{default: @not_given, value: @not_given} = variable),
    do: {:ok, %{variable | default: nil, value: nil, has_default?: false}}

  def set_default(%__MODULE__{default: @not_given} = variable),
    do: {:ok, %{variable | default: variable.value, value: nil}}

  def set_default(variable), do: {:ok, %{variable | value: nil}}
end
