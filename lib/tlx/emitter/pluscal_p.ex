# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.PlusCalP do
  @moduledoc """
  Emits a PlusCal algorithm (P-syntax, with begin and end) from a compiled `TLX.Spec` module, in a
  `.tla` file for `pcal.trans`. See `TLX.Emitter.PlusCal`.
  """

  alias TLX.Emitter.PlusCal

  @doc "Generate a PlusCal `.tla` string from a compiled spec module."
  def emit(module), do: PlusCal.emit(module, :p)
end
