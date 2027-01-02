# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.AtomsDeclarationTest do
  @moduledoc "The rules of ADR-0016, in order."
  use ExUnit.Case, async: true

  alias Spark.Error.DslError
  alias TLX.Emitter.{Atoms, Config, PlusCalC, Symbols, TLA}
  alias TLX.Emitter.Elixir, as: ElixirEmitter

  defmodule Door do
    use TLX.Spec

    atoms([:open, :closed, :jammed])
    constant :max_cycles, 3

    variable :state, :closed
    variable :cycles, 0

    action :open_door do
      guard(e(state == :closed and cycles < max_cycles))
      next :state, :open
      next :cycles, e(cycles + 1)
    end
  end

  # Declares its model values with `constant`, one of them bound to a number.
  defmodule Abstract do
    use TLX.Spec

    constant :waiting
    constant :limit, 4
    variable :phase, :waiting

    action :finish do
      guard(e(phase == :waiting and limit > 0))
      next :phase, :finished
    end
  end

  defmodule Concrete do
    use TLX.Spec

    atoms([:low, :high])
    variable :level, :low

    action :rise do
      guard(e(level == :low))
      next :level, :high
    end

    refines Abstract do
      mapping(:phase, e(if level == :low, do: :waiting, else: :finished))
    end
  end

  defp compile(name, body) do
    Code.compile_string("""
    defmodule #{inspect(Module.concat(__MODULE__, name))} do
      use TLX.Spec
      #{body}
    end
    """)
  end

  defp compile_error(name, body), do: assert_raise(DslError, fn -> compile(name, body) end)

  describe "without atoms" do
    test "atoms are derived and nothing is rejected" do
      assert [{module, _}] =
               compile(:Implicit, """
               constant :idle
               variable :state, :idle
               action :go do
                 next :state, :actve
               end
               """)

      assert Atoms.collect(module) == [:actve]
    end
  end

  describe "with atoms, the list is closed" do
    test "rejects an unlisted atom and suggests the closest one" do
      error =
        compile_error(:Typo, """
        atoms [:idle, :active]
        variable :state, :idle
        action :go do
          next :state, :actve
        end
        """)

      assert error.message =~ ":actve (did you mean :active?)"
      assert error.path == [:atoms]
    end

    test "reports every unlisted atom, with no suggestion when none is close" do
      error =
        compile_error(:Several, """
        atoms [:idle]
        variable :state, :idle
        action :go do
          next :state, :running
        end
        invariant :ok, e(state != :broken)
        """)

      assert error.message =~ ":broken"
      assert error.message =~ ":running"
      refute error.message =~ "did you mean"
    end

    test "checks process actions and their variables" do
      error =
        compile_error(:InProcess, """
        atoms [:idle]
        process :p do
          set [1, 2]
          variable :local, :idle
          action :go do
            next :local, :gone
          end
        end
        """)

      assert error.message =~ ":gone"
    end

    test "an empty list allows no atom at all" do
      error = compile_error(:Empty, "atoms []\nvariable :state, :idle")
      assert error.message =~ ":idle"
    end

    test "accepts an atom declared with constant instead" do
      assert [_] =
               compile(:ViaConstant, """
               atoms [:idle]
               constant :active
               variable :state, :idle
               action :go do
                 next :state, :active
               end
               """)
    end
  end

  describe "listed but unused" do
    test "is allowed and declared" do
      assert Atoms.collect(Door) == [:closed, :jammed, :open]
      assert TLA.emit(Door) =~ "CONSTANTS max_cycles, closed, jammed, open\n"
      assert Config.emit(Door) =~ "CONSTANT jammed = jammed"
    end
  end

  describe "name conflicts" do
    test "rejects a name that is also a constant" do
      error = compile_error(:BothConstant, "atoms [:idle]\nconstant :idle\nvariable :x, 0")
      assert error.message =~ ":idle is also declared as a constant"
    end

    test "rejects a name that is also a variable" do
      error = compile_error(:BothVariable, "atoms [:x]\nvariable :x, 0")
      assert error.message =~ ":x is also declared as a variable"
    end
  end

  describe "refinement" do
    test "the abstract spec's atoms and constants need not be listed" do
      assert TLA.emit(Concrete) =~ "CONSTANTS waiting, limit, finished, high, low\n"
    end

    test "an inherited constant keeps its value, and can be overridden" do
      assert Config.emit(Concrete) =~ "CONSTANT limit = 4\n"
      assert Config.emit(Concrete) =~ "CONSTANT waiting = waiting\n"
      assert Config.emit(Concrete, constant_values: %{limit: 9}) =~ "CONSTANT limit = 9\n"
    end

    test "each name is declared once" do
      names =
        ~r/^CONSTANT (\w+) =/m
        |> Regex.scan(Config.emit(Concrete), capture: :all_but_first)
        |> List.flatten()

      assert names == Enum.uniq(names)
    end
  end

  describe "other emitters" do
    test "Elixir output keeps atoms and constant values, and compiles" do
      output = ElixirEmitter.emit(Door)
      assert output =~ "atoms [:open, :closed, :jammed]"
      assert output =~ "constant :max_cycles, 3"

      source =
        String.replace(output, "AtomsDeclarationTest.Door", "AtomsDeclarationTest.DoorAgain")

      assert [{again, _}] = Code.compile_string(source)
      assert Atoms.collect(again) == Atoms.collect(Door)
      assert Config.emit(again) =~ "CONSTANT max_cycles = 3"
    end

    test "symbols output keeps atoms and constant values" do
      output = Symbols.emit(Door)
      assert output =~ "atoms [:open, :closed, :jammed]"
      assert output =~ "constant :max_cycles, 3"
    end

    test "PlusCal declares atoms as constants, as TLA+ does" do
      output = PlusCalC.emit(Door)
      assert output =~ "CONSTANTS max_cycles, closed, jammed, open\n"
      assert output =~ "state = closed"
    end
  end
end
