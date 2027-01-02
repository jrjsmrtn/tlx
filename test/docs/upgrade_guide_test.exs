# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Docs.UpgradeGuideTest do
  @moduledoc """
  Each "Before" in the upgrade guide fails with the message that follows it, and each
  "After" compiles.
  """
  use ExUnit.Case, async: true

  alias Spark.Error.DslError
  alias TLX.Emitter.TLA

  @guide "docs/howto/upgrade-from-0.5.7.md"
  @external_resource @guide

  @examples Regex.scan(
              ~r/```elixir\n# Before\n(.*?)```\s+```text\n(.*?)\n```\s+```elixir\n# After\n(.*?)```/s,
              File.read!(@guide),
              capture: :all_but_first
            )

  test "every example is tested" do
    assert length(@examples) == 5
    assert @guide |> File.read!() |> String.split("```elixir") |> length() == 11
  end

  for {[before, message, later], i} <- Enum.with_index(@examples, 1) do
    test "example #{i}: #{message}" do
      error =
        assert_raise DslError, fn ->
          compile(unquote(before), "Before#{unquote(i)}")
        end

      assert Exception.message(error) =~ unquote(message)

      assert [{module, _}] = compile(unquote(later), "After#{unquote(i)}")
      assert TLA.emit(module) =~ "Spec =="
    end
  end

  defp compile(source, name) do
    source = Regex.replace(~r/\Adefspec (\w+)/, source, "defspec #{inspect(__MODULE__)}.#{name}")
    Code.compile_string("import TLX\n" <> source)
  end
end
