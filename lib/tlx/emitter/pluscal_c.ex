# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.PlusCalC do
  @moduledoc """
  Emits a PlusCal algorithm (C-syntax, with braces) from a compiled `TLX.Spec` module, in a
  `.tla` file for `pcal.trans`. See `TLX.Emitter.PlusCal`.
  """

  alias TLX.Emitter.PlusCal

  @doc "Generate a PlusCal `.tla` string from a compiled spec module."
  def emit(module), do: PlusCal.emit(module, :c)
end
