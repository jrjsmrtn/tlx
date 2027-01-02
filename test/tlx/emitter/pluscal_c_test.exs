# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.PlusCalCTest do
  use ExUnit.Case

  alias TLX.Emitter.PlusCalC

  defmodule Counter do
    use TLX.Spec

    variable(:x, type: :integer, default: 0)

    constant(:max)

    action :increment do
      guard(e(x < max))
      next(:x, e(x + 1))
    end

    action :reset do
      next(:x, 0)
    end

    invariant(:non_negative, e(x >= 0))
  end

  defmodule Provisioner do
    use TLX.Spec

    variable(:state, :reachable)

    action :provision do
      guard(e(state == :reachable))

      branch :success do
        next(:state, :provisioned)
      end

      branch :failure do
        next(:state, :degraded)
      end
    end
  end

  defmodule MutexSpec do
    use TLX.Spec

    variable(:flag, default: [])

    constant(:procs)

    process :worker do
      set(:procs)
      variable(:local_state, :idle)

      action :try_enter do
        guard(e(local_state == :idle))
        next(:local_state, :waiting)
      end

      action :enter_cs do
        guard(e(local_state == :waiting))
        next(:local_state, :in_cs)
      end
    end
  end

  test "writes a process with its own variables" do
    output = PlusCalC.emit(MutexSpec)
    assert output =~ ~r/process \(worker \\in procs\)\nvariables\n    local_state = idle;?\n\{/
    assert output =~ "worker_loop:"
  end

  describe "PlusCal emission" do
    test "emits valid PlusCal structure" do
      output = PlusCalC.emit(Counter)

      assert output =~ "---- MODULE Counter ----"
      assert output =~ "EXTENDS Integers, FiniteSets"
      assert output =~ "CONSTANTS max"
      assert output =~ "(* --algorithm Counter {"
      assert output =~ "variables"
      assert output =~ "x = 0"
      assert output =~ "} *)"
      assert output =~ "\\* BEGIN TRANSLATION"
      assert output =~ "\\* END TRANSLATION"
      assert output =~ "===="
    end

    test "emits a macro for each action, and calls it" do
      output = PlusCalC.emit(Counter)

      assert output =~ "macro increment() {"
      assert output =~ "reset();"
    end

    test "emits await from guards" do
      output = PlusCalC.emit(Counter)

      assert output =~ "await x < max;"
    end

    test "emits assignments with :=" do
      output = PlusCalC.emit(Counter)

      assert output =~ "x := x + 1;"
      assert output =~ "x := 0;"
    end

    test "emits either/or for branched actions" do
      output = PlusCalC.emit(Provisioner)

      assert output =~ "macro provision() {"
      assert output =~ ~s(await state = reachable;)
      assert output =~ "either {"
      assert output =~ ~s(state := provisioned;)
      assert output =~ "or {"
      assert output =~ ~s(state := degraded;)
    end

    test "emits invariants after algorithm block" do
      output = PlusCalC.emit(Counter)

      assert output =~ "non_negative == x >= 0"
    end
  end
end
