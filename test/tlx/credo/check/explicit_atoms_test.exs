# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Credo.Check.ExplicitAtomsTest do
  use Credo.Test.Case

  alias TLX.Credo.Check.ExplicitAtoms
  alias TLX.Emitter.Atoms

  for example <- ~w(mutex producer_consumer raft_leader two_phase_commit) do
    Code.require_file("examples/#{example}.ex", File.cwd!())
  end

  setup_all do
    {:ok, _} = Application.ensure_all_started(:credo)
    :ok
  end

  defp issues(source), do: source |> to_source_file() |> run_check(ExplicitAtoms)

  defp spec(body), do: "defmodule Door do\n  use TLX.Spec\n#{body}\nend\n"

  describe "reports a spec without atoms that uses an atom" do
    for {where, body} <- [
          {"as a variable default", "variable :state, :closed"},
          {"as a default option", "variable :state, type: :atom, default: :closed"},
          {"as a default in a block", "variable :state do\n  default :closed\nend"},
          {"in a list or map default", "variable :state, %{1 => [:closed]}"},
          {"in next", "action :go do\n  next :state, :closed\nend"},
          {"in a conditional",
           "action :go do\n  next :s, e(if x > 1, do: :closed, else: 0)\nend"},
          {"in a case", "action :go do\n  next :s, e(case x do\n 1 -> :closed\n end)\nend"},
          {"in a comparison", "invariant :ok, e(state != :closed)"},
          {"in a guard", "action :go do\n  guard(e(in_set(x, set_of([:closed]))))\nend"},
          {"in an initial constraint", "initial do\n  constraint(e(x == :closed))\nend"},
          {"in a picked set",
           "action :go do\n  pick :v, set_of([:closed]) do\n    next :x, 1\n  end\nend"},
          {"in a record", "invariant :ok, e(r == record(closed: 1))"},
          {"as a key of a map default", "variable :state, %{closed: 1}"},
          {"in a refinement mapping", "refines Other do\n  mapping(:phase, :closed)\nend"},
          {"in a process", "process :p do\n  variable :local, :closed\nend"}
        ] do
      test where do
        unquote(body)
        |> spec()
        |> issues()
        |> assert_issue(fn issue ->
          assert issue.line_no == 1
          assert issue.trigger == "Door"
          assert issue.message =~ "(:closed)"
        end)
      end
    end

    test "written with defspec" do
      "import TLX\n\ndefspec Door do\n  variable :state, :closed\nend\n"
      |> issues()
      |> assert_issue(&assert(&1.line_no == 3))
    end

    test "once per spec, naming each atom once" do
      (spec("variable :a, :on\nvariable :b, :off\nvariable :c, :on") <>
         String.replace(spec("variable :a, :up"), "Door", "Lift"))
      |> issues()
      |> assert_issues(fn issues ->
        assert ["(:off, :on)", "(:up)"] ==
                 issues
                 |> Enum.sort_by(& &1.line_no)
                 |> Enum.map(&hd(Regex.run(~r/\(.*?\)/, &1.message)))
      end)
    end
  end

  describe "does not report" do
    for {what, body} <- [
          {"a spec with atoms", "atoms [:closed]\nvariable :state, :closed"},
          {"a spec with an empty atoms list", "atoms []\nvariable :state, :closed"},
          {"atoms declared with constant", "constant :closed\nvariable :state, :closed"},
          {"names, types and set names",
           "variable :x, 0, type: :integer\naction :go do\n  fairness :weak\n  pick :v, :nodes do\n    next :x, e(v)\n  end\nend\nproperty :p, always(forall(:n, :nodes, e(x > 0)))"},
          {"nil and booleans", "variable :a, nil\nvariable :b, true\ninvariant :i, e(a == nil)"},
          {"a variable name used as a value", "variable :a, 0\naction :go do\n  next :a, :a\nend"}
        ] do
      test what do
        unquote(body) |> spec() |> issues() |> refute_issues()
      end
    end

    test "modules that are not specs" do
      "defmodule Door do\n  def go(state), do: state == :closed\nend"
      |> issues()
      |> refute_issues()
    end

    test "code that generates specs" do
      """
      defmodule Pattern do
        defmacro __using__(_) do
          quote do
            use TLX.Spec
            variable :state, :closed
          end
        end
      end
      """
      |> issues()
      |> refute_issues()
    end
  end

  test "has the tags that select it, and a documented message" do
    assert :tlx in ExplicitAtoms.tags()
    assert :tla_formality in ExplicitAtoms.tags()
    assert ExplicitAtoms.category() == :readability
    assert ExplicitAtoms.explanation() =~ "atoms ["
  end

  # The check reads source and the collector reads compiled specs. They must
  # agree on hand-written specs, or the check would mislead.
  test "agrees with the compiled examples" do
    for module <-
          [Examples.Mutex, Examples.MutexBuggy, Examples.RaftLeader] ++
            [Examples.TwoPhaseCommit, Examples.ProducerConsumer] do
      file = module.module_info(:compile)[:source] |> to_string()
      name = inspect(module)

      # Without its `atoms` line, the example must be reported with exactly the
      # atoms the collector finds.
      source = file |> File.read!() |> String.replace(~r/^  atoms(\(| )\[.*?\]\)?$/ms, "")
      issue = source |> issues() |> List.wrap() |> Enum.find(&(&1.trigger == name))

      case List.delete(Atoms.used(module), nil) do
        [] -> assert issue == nil
        atoms -> assert issue.message =~ "(#{Enum.map_join(atoms, ", ", &inspect/1)})"
      end

      refute file |> File.read!() |> issues() |> List.wrap() |> Enum.any?(&(&1.trigger == name)),
             "#{name} should list its atoms"
    end
  end
end
