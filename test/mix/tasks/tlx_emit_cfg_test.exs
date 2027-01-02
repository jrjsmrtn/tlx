# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule Mix.Tasks.Tlx.EmitCfgTest do
  use ExUnit.Case

  alias Mix.Tasks.Tlx.Emit
  alias TLX.Emitter.Config

  defmodule Fair do
    use TLX.Spec
    variable :x, 0

    action :go do
      fairness :weak
      next :x, 1
    end

    invariant :ok, e(x >= 0)
    property :done, always(eventually(e(x == 1)))
  end

  setup do
    shell = Mix.shell()
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(shell) end)
    dir = Path.join(System.tmp_dir!(), "tlx_cfg_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    on_exit(fn -> File.rm_rf!(dir) end)
    %{dir: dir}
  end

  test "--cfg writes the configuration that goes with the output", %{dir: dir} do
    for {format, opts} <- [
          {"tla", []},
          {"pluscal-c", [format: :pluscal]},
          {"pluscal-p", [format: :pluscal]}
        ] do
      spec = Path.join(dir, format <> ".tla")
      cfg = Path.join(dir, format <> ".cfg")
      Emit.run([inspect(Fair), "--format", format, "--output", spec, "--cfg", cfg])
      assert File.exists?(spec)
      assert File.read!(cfg) == Config.emit(Fair, opts) <> "\n"
    end

    refute Config.emit(Fair) == Config.emit(Fair, format: :pluscal)
  end

  test "without --cfg, no other file is written", %{dir: dir} do
    Emit.run([
      inspect(Fair),
      "--format",
      "pluscal-c",
      "--output",
      Path.join(dir, "a.tla")
    ])

    assert File.ls!(dir) == ["a.tla"]
  end

  test "--cfg is refused for the other formats, before anything is written", %{dir: dir} do
    for format <- ~w(elixir dot) do
      assert_raise Mix.Error, ~r/--cfg needs --format/, fn ->
        Emit.run([
          inspect(Fair),
          "--format",
          format,
          "--output",
          Path.join(dir, "a"),
          "--cfg",
          Path.join(dir, "b")
        ])
      end
    end

    assert File.ls!(dir) == []
  end
end
