# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.VerdictSpecs do
  @moduledoc """
  Small specs with a known answer: does the invariant `safe` hold?

  The simulator and TLC must both give that answer. Add a row for each construct
  that either of them has to understand.
  """

  # {name, :holds | :violated, body, constants}
  @rows [
    {:Plain, :violated,
     "variable :x, 0\naction :go do\n next :x, 1\nend\ninvariant :safe, e(x == 0)", []},
    {:BranchBad, :violated,
     "variable :x, 0\naction :go do\n branch :a do\n next :x, 1\n end\n branch :b do\n next :x, 2\n end\nend\ninvariant :safe, e(x != 2)",
     []},
    {:BranchGuard, :holds,
     "variable :x, 0\naction :go do\n branch :a do\n next :x, 1\n end\n branch :b do\n guard(e(x > 5))\n next :x, 2\n end\nend\ninvariant :safe, e(x != 2)",
     []},
    {:BranchShared, :violated,
     "variable :x, 0\nvariable :n, 0\naction :go do\n guard(e(n < 3))\n next :n, e(n + 1)\n branch :a do\n next :x, 1\n end\n branch :b do\n next :x, 2\n end\nend\ninvariant :safe, e(n < 3)",
     []},
    {:PickList, :violated,
     "variable :x, 0\naction :go do\n pick :v, [1, 2] do\n next :x, e(v)\n end\nend\ninvariant :safe, e(x != 2)",
     []},
    {:PickSetOf, :violated,
     "variable :x, 0\naction :go do\n pick :v, set_of([1, 2]) do\n next :x, e(v)\n end\nend\ninvariant :safe, e(x != 2)",
     []},
    {:PickRange, :holds,
     "variable :x, 1\naction :go do\n pick :v, range(1, 3) do\n next :x, e(v)\n end\nend\ninvariant :safe, e(x >= 1 and x <= 3)",
     []},
    {:PickExpr, :violated,
     "variable :x, 1\naction :go do\n pick :v, e(range(1, x + 1)) do\n next :x, e(v)\n end\nend\ninvariant :safe, e(x < 3)\naction :stop do\n guard(e(x > 3))\n next :x, 1\nend",
     []},
    {:PickConstant, :violated,
     "constant :nodes\nvariable :x, 0\naction :go do\n pick :v, :nodes do\n next :x, e(v)\n end\nend\ninvariant :safe, e(x != 2)",
     [nodes: [1, 2]]},
    {:PickShared, :violated,
     "variable :x, 0\nvariable :n, 0\naction :go do\n guard(e(n < 3))\n next :n, e(n + 1)\n pick :v, [1, 2] do\n next :x, e(v)\n end\nend\ninvariant :safe, e(n < 3)",
     []},
    {:TwoPicks, :violated,
     "variable :x, 0\nvariable :y, 0\naction :go do\n pick :v, [1, 2] do\n next :x, e(v)\n end\n pick :w, [3, 4] do\n next :y, e(w)\n end\nend\ninvariant :safe, e(not (x == 2 and y == 3))",
     []},
    {:PickEmpty, :holds,
     "variable :x, 0\naction :go do\n pick :v, [] do\n next :x, 1\n end\nend\ninvariant :safe, e(x == 0)",
     []},
    {:PickAtoms, :holds,
     "variable :s, :a\naction :go do\n pick :v, [:b, :c] do\n next :s, e(v)\n end\nend\naction :back do\n next :s, :a\nend\naction :on do\n next :s, :b\nend\ninvariant :safe, e(s != :d)",
     []},
    {:NilDefault, :holds,
     "variable :v, nil\naction :go do\n guard(e(v == nil))\n next :v, 1\nend\ninvariant :safe, e(v == nil or v == 1)",
     []},
    {:NilBad, :violated,
     "variable :v, 0\naction :go do\n next :v, nil\nend\ninvariant :safe, e(v != nil)", []},
    {:Constant, :holds,
     "constant :max, 3\nvariable :x, 0\naction :inc do\n guard(e(x < max))\n next :x, e(x + 1)\nend\ninvariant :safe, e(x <= 3)",
     []},
    {:ConstantGiven, :violated,
     "constant :max, 3\nvariable :x, 0\naction :inc do\n guard(e(x < max))\n next :x, e(x + 1)\nend\ninvariant :safe, e(x <= 3)",
     [max: 5]},
    {:ListValues, :violated,
     "extends [:Sequences]\nvariable :q, default: []\naction :fill do\n guard(e(len(q) < 2))\n next :q, [1, 2]\nend\naction :drain do\n next :q, []\nend\ninvariant :safe, e(len(q) != 2)",
     []},
    {:ForallBad, :violated,
     "variable :x, 0\naction :go do\n next :x, 2\nend\ninvariant :safe, forall(:i, [1, 2], e(i != x))",
     []},
    {:ForallInside, :violated,
     "variable :x, 0\naction :go do\n next :x, 2\nend\ninvariant :safe, e(forall(:i, [1, 2], i != x))",
     []},
    {:ExistsGuard, :holds,
     "variable :x, 0\naction :go do\n guard(exists(:i, [5, 6], e(i == x)))\n next :x, 1\nend\ninvariant :safe, e(x == 0)",
     []},
    {:DirectSetCall, :violated,
     "variable :x, 1\naction :go do\n next :x, 3\nend\ninvariant :safe, in_set(e(x), set_of([1, 2]))",
     []}
  ]

  specs =
    for {name, verdict, body, constants} <- @rows do
      module = Module.concat(__MODULE__, name)
      contents = Code.string_to_quoted!("use TLX.Spec\n" <> body)
      Module.create(module, contents, Macro.Env.location(__ENV__))
      {module, verdict, constants}
    end

  @specs specs

  @doc "Returns `{module, verdict, constants}` for each spec."
  def all, do: @specs
end
