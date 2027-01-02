# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Docs.ConformanceGuideTest do
  @moduledoc """
  The example in the guide fails with the message that the guide shows.
  """
  use ExUnit.Case, async: true

  alias TLX.Conformance.ForbiddenError

  @guide "docs/howto/check-code-against-a-spec.md"
  @external_resource @guide

  test "the example gives the message in the guide" do
    guide = File.read!(@guide)
    [code, test | _] = blocks(guide, "elixir")
    [message] = blocks(guide, "text")

    # Inside this module, so that the names are not taken.
    compile("defmodule #{inspect(__MODULE__)}.Example do\n#{code}\nend")
    [_, body] = Regex.run(~r/ do\n(    door = .*?)\n  end\n/s, test)

    run =
      compile("""
      defmodule #{inspect(__MODULE__)}.Run do
        import ExUnit.Callbacks
        alias #{inspect(__MODULE__)}.Example.{Door, DoorSpec}
        def run do
      #{body}
        end
      end
      """)

    error = assert_raise ForbiddenError, fn -> run.run() end
    assert String.replace(error.message, "#{inspect(__MODULE__)}.Example.", "") == message
  end

  defp blocks(guide, language) do
    ~r/```#{language}\n(.*?)```/s
    |> Regex.scan(guide, capture: :all_but_first)
    |> List.flatten()
  end

  defp compile(source) do
    source |> Code.compile_string() |> List.last() |> elem(0)
  end
end
