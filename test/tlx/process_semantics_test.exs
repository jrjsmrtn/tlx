# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.ProcessSemanticsTest do
  @moduledoc """
  What a process means (ADR-0018). `TLX.VerdictSpecs` checks the meaning itself,
  with the simulator and TLC. These tests check the text and the errors.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Spark.Error.DslError
  alias TLX.Emitter
  alias TLX.Emitter.{Symbols, TLA}
  alias TLX.Importer.TlaParser

  defp compile(body) do
    name = "#{inspect(__MODULE__)}.S#{System.unique_integer([:positive])}"
    code = "defmodule #{name} do\nuse TLX.Spec\n#{body}\nend"

    send(
      self(),
      {:warnings, capture_io(:stderr, fn -> send(self(), {:compiled, build(code)}) end)}
    )

    assert_received {:compiled, result}

    case result do
      {:ok, module} -> module
      {:error, error} -> raise error
    end
  end

  defp build(code) do
    [{module, _} | _] = Code.compile_string(code)
    {:ok, module}
  rescue
    error -> {:error, error}
  end

  defp refuses(body, message) do
    error = assert_raise DslError, fn -> compile(body) end
    assert Exception.message(error) =~ message
  end

  @worker """
  constant :procs
  variable :inside, 0
  process :worker do
    set :procs
    fairness :weak
    variable :state, :idle
    action :enter do
      guard(e(state == :idle))
      next :state, :cs
      next :inside, e(inside + 1)
    end
    action :leave do
      fairness :strong
      guard(e(state == :cs))
      next :state, :idle
    end
  end
  """

  test "each member has its own variables and its own fairness" do
    tla = @worker |> compile() |> TLA.emit()

    for line <- [
          "inside = 0",
          "state = [self \\in procs |-> idle]",
          "enter(self) ==",
          "/\\ state[self] = idle",
          "/\\ state' = [state EXCEPT ![self] = cs]",
          "/\\ inside' = inside + 1",
          "\\/ \\E self \\in procs : enter(self) \\/ leave(self)",
          "/\\ \\A self \\in procs : WF_vars(enter(self))",
          "/\\ \\A self \\in procs : SF_vars(leave(self))"
        ],
        do: assert(tla =~ line, "missing #{line} in:\n#{tla}")
  end

  test "the generated type_ok covers every member" do
    tla = @worker |> compile() |> TLA.emit()
    assert tla =~ ~r/type_ok == \\A self \\in procs : .*state\[self\] \\in \{cs, idle\}/
  end

  test "text output keeps any process set, and the fairness" do
    for {set, text} <- [
          {"[:p1, :p2]", "[:p1, :p2]"},
          {"range(1, 2)", "range(1, 2)"},
          {":procs", ":procs"}
        ] do
      module = @worker |> String.replace("set :procs", "set #{set}") |> compile()
      assert Emitter.Elixir.emit(module) =~ "set #{text}"
      assert Emitter.Elixir.emit(module) =~ "fairness :weak"
      assert Symbols.emit(module) =~ "fairness :weak"
      assert is_binary(Symbols.emit(module))
    end
  end

  test "the Elixir output of a process means the same" do
    module = @worker |> String.replace("set :procs", "set [:p1, :p2]") |> compile()
    [_, body] = module |> Emitter.Elixir.emit() |> String.split(~r/^defmodule .+ do\n/)
    again = body |> String.trim() |> String.replace_suffix("end", "") |> compile()
    body_of = &(&1 |> TLA.emit() |> String.split("\n") |> Enum.drop(1))
    assert body_of.(again) == body_of.(module)
  end

  # The importer does not read processes back, and must say so (ADR-0018).
  test "importing the TLA+ of a process reports its actions" do
    tla = (@worker <> "invariant :safe, e(inside <= 1)") |> compile() |> TLA.emit()

    {source, log} =
      ExUnit.CaptureLog.with_log(fn -> tla |> TlaParser.parse() |> TlaParser.to_tlx() end)

    assert source =~ ~S|# definition not imported: "enter(self) ==|
    assert source =~ ~S|# definition not imported: "leave(self) ==|
    assert source =~ "invariant(:safe, e(inside <= 1))"
    assert log =~ "did not import: enter(self)"
  end

  test "a spec may refine one defined later in the same file" do
    body = "use TLX.Spec\nvariable :a, :x1\naction :go do\n next :a, :x2\nend\n"

    assert [_, _] =
             Code.compile_string("""
             defmodule #{inspect(__MODULE__)}.Concrete do
               #{body}
               refines #{inspect(__MODULE__)}.Abstract do
                 mapping :a, e(a)
               end
             end
             defmodule #{inspect(__MODULE__)}.Abstract do
               #{body}
             end
             """)
             |> Enum.map(&elem(&1, 0))
             |> Enum.filter(&function_exported?(&1, :spark_dsl_config, 0))
  end

  describe "refuses" do
    test "a process variable used as one value" do
      message = ":state, which has one value for each member of process :worker"
      refuses(@worker <> "invariant :bad, e(state != :cs)", message)
      refuses(@worker <> "property :bad, always(eventually(e(state == :cs)))", message)

      refuses(
        @worker <> "action :peek do\n guard(e(state == :cs))\n next :inside, 0\nend",
        message
      )

      refuses(@worker <> "action :peek do\n next :inside, e(state)\nend", message)
      # Both forms of a quantifier
      refuses(@worker <> "invariant :bad, e(forall(:p, :procs, state == :cs))", message)
    end

    test "but accepts reading one member" do
      for invariant <- [
            "forall(:p, :procs, e(at(state, p) != :other))",
            "e(forall(:p, :procs, at(state, p) != :other))",
            "forall(:p, :procs, e(at(:state, p) != :other))"
          ] do
        assert compile(@worker <> "invariant :good, " <> invariant)
      end
    end

    test "a name declared twice" do
      refuses("variable :state, 0\n" <> @worker, ":state is declared more than once")

      refuses(
        @worker <> "action :enter do\n next :inside, 0\nend",
        ":enter is declared more than once"
      )
    end

    test "`self` as another name" do
      refuses("variable :self, 0\n" <> @worker, "`self` is the member")
      refuses(@worker <> "action :x do\n next :inside, :self\nend", "`self` is the member")
    end

    test "an action, invariant or property with the name of an atom" do
      base = "variable :s, :open\naction :go do\n next :s, :closed\nend\n"
      refuses(base <> "action :open do\n next :s, :open\nend", ":open is the name of an action")
      refuses(base <> "invariant :open, e(s != :x)", ":open is the name of an invariant")
      refuses(base <> "property :closed, always(e(s != :x))", ":closed is the name of a property")
      assert compile(base)
    end
  end
end
