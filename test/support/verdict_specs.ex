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
     []},
    {:ProcOne, :holds,
     "constant :procs\nvariable :inside, 0\nprocess :worker do\n set :procs\n variable :state, :idle\n action :enter do\n guard(e(state == :idle))\n next :state, :cs\n next :inside, e(inside + 1)\n end\n action :leave do\n guard(e(state == :cs))\n next :state, :idle\n next :inside, e(inside - 1)\n end\nend\ninvariant :safe, e(inside <= 1)",
     [procs: [1]]},
    {:ProcTwo, :violated,
     "constant :procs\nvariable :inside, 0\nprocess :worker do\n set :procs\n variable :state, :idle\n action :enter do\n guard(e(state == :idle))\n next :state, :cs\n next :inside, e(inside + 1)\n end\n action :leave do\n guard(e(state == :cs))\n next :state, :idle\n next :inside, e(inside - 1)\n end\nend\ninvariant :safe, e(inside <= 1)",
     [procs: [1, 2]]},
    {:ProcThree, :violated,
     "constant :procs\nvariable :inside, 0\nprocess :worker do\n set :procs\n variable :state, :idle\n action :enter do\n guard(e(state == :idle))\n next :state, :cs\n next :inside, e(inside + 1)\n end\n action :leave do\n guard(e(state == :cs))\n next :state, :idle\n next :inside, e(inside - 1)\n end\nend\ninvariant :safe, e(inside <= 2)",
     [procs: [:p1, :p2, :p3]]},
    {:ProcTwoOfThree, :holds,
     "constant :procs\nvariable :inside, 0\nprocess :worker do\n set :procs\n variable :state, :idle\n action :enter do\n guard(e(state == :idle))\n next :state, :cs\n next :inside, e(inside + 1)\n end\n action :leave do\n guard(e(state == :cs))\n next :state, :idle\n next :inside, e(inside - 1)\n end\nend\ninvariant :safe, e(inside <= 2)",
     [procs: [:p1, :p2]]},
    {:ProcLock, :holds,
     "constant :procs\nvariable :lock, nil\nvariable :inside, 0\nprocess :worker do\n set :procs\n action :enter do\n guard(e(lock == nil))\n next :lock, e(self)\n next :inside, e(inside + 1)\n end\n action :leave do\n guard(e(lock == self))\n next :lock, nil\n next :inside, e(inside - 1)\n end\nend\ninvariant :safe, e(inside <= 1)",
     [procs: [:p1, :p2]]},
    {:ProcSelf, :violated,
     "variable :last, 0\nprocess :worker do\n set [1, 2]\n action :go do\n next :last, e(self)\n end\nend\ninvariant :safe, e(last != 2)",
     []},
    {:ProcSets, :violated,
     "variable :n, 0\nprocess :a do\n set [1, 2]\n variable :x, 0\n action :go_a do\n guard(e(x == 0))\n next :x, 1\n next :n, e(n + self)\n end\nend\nprocess :b do\n set range(3, 4)\n variable :y, 0\n action :go_b do\n guard(e(y == 0))\n next :y, 1\n next :n, e(n + self)\n end\nend\ninvariant :safe, e(n < 10)",
     []},
    {:ProcBeside, :violated,
     "variable :n, 0\naction :tick do\n next :n, 1\nend\nprocess :worker do\n set [1]\n action :jump do\n guard(e(n == 1))\n next :n, 9\n end\nend\ninvariant :safe, e(n < 9)",
     []},
    {:ProcRead, :violated,
     "variable :z, 0\nprocess :worker do\n set [1, 2]\n variable :c, 0\n action :inc do\n guard(e(c < 2))\n next :c, e(c + 1)\n end\nend\ninvariant :safe, forall(:p, [1, 2], e(at(c, p) <= 1))",
     []},
    {:ProcReadOk, :holds,
     "variable :z, 0\nprocess :worker do\n set [1, 2]\n variable :c, 0\n action :inc do\n guard(e(c < 2))\n next :c, e(c + 1)\n end\nend\ninvariant :safe, forall(:p, [1, 2], e(at(c, p) <= 2))",
     []},
    {:ProcShared, :holds,
     "variable :n, 0\nprocess :worker do\n set [1, 2]\n action :inc do\n guard(e(n < 3))\n next :n, e(n + 1)\n end\nend\ninvariant :safe, e(n <= 3)",
     []},
    {:ProcPick, :violated,
     "variable :z, 0\nprocess :worker do\n set [1, 2]\n variable :c, 0\n action :choose_one do\n guard(e(c == 0))\n pick :v, [0, 1] do\n next :c, e(v + self)\n end\n end\nend\ninvariant :safe, forall(:p, [1, 2], e(at(c, p) < 3))",
     []},
    {:ProcBranch, :violated,
     "variable :n, 0\nprocess :worker do\n set [1, 2]\n variable :c, 0\n action :go do\n next :n, e(n + 1)\n guard(e(n < 3))\n branch :up do\n guard(e(c == 0))\n next :c, 1\n end\n branch :far do\n guard(e(c == 1))\n next :c, 5\n end\n end\nend\ninvariant :safe, forall(:p, [1, 2], e(at(c, p) != 5))",
     []},
    {:ProcTypeOk, :holds,
     "variable :s, :x1\naction :go do\n next :s, :x2\nend\nprocess :worker do\n set [1, 2]\n variable :state, :start\n action :one do\n guard(e(state == :start))\n next :state, :middle\n end\n action :two do\n guard(e(state == :middle))\n next :state, :stop\n end\nend\ninvariant :safe, e(s != :x3)",
     []},
    {:ProcForms, :holds,
     "variable :z, 0\nprocess :worker do\n set [1, 2]\n variable :c, 1\n variable :m, nil\n action :fill do\n guard(e(m == nil))\n next :m, fn_of(:q, set_of([1, 2]), 0)\n end\n action :go do\n guard(e(m != nil and c == 1 and exists(:q, [1, 2], q == self)))\n next :c, e(if c == 1, do: c + 1, else: 9)\n next :m, except(:m, e(self), e(c))\n end\nend\ninvariant :safe, forall(:p, [1, 2], e(at(c, p) <= 2 and (at(c, p) == 1 or at(at(m, p), p) == 1)))",
     []},
    {:Once, :violated,
     "variable :x, 0\naction :inc do\n guard(e(x < 5))\n next :x, e(x + 1)\nend\ninvariant :safe, e(x < 3)",
     []},
    {:Swap, :holds,
     "variable :a, 1\nvariable :b, 2\naction :swap do\n next :a, e(b)\n next :b, e(a)\nend\naction :keep do\n next :a, e(a)\nend\ninvariant :safe, e(a != b)",
     []},
    {:Toggle, :holds,
     "variable :s, :a1\naction :go do\n guard(e(s == :a1))\n next :s, :b1\nend\naction :back do\n guard(e(s == :b1))\n next :s, :a1\nend\ninvariant :safe, e(s != :c1)",
     []},
    {:ProcSwap, :holds,
     "variable :z, 0\nprocess :worker do\n set [1, 2]\n variable :a, 1\n variable :b, 2\n action :swap do\n next :a, e(b)\n next :b, e(a)\n end\nend\ninvariant :safe, forall(:p, [1, 2], e(at(a, p) != at(b, p)))",
     []},
    {:ProcMain, :violated,
     "variable :n, 0\nprocess :main do\n set [1, 2]\n variable :c, 0\n action :step do\n guard(e(c < 1))\n next :c, e(c + 1)\n end\nend\naction :tick do\n guard(e(n < 2))\n next :n, e(n + 1)\nend\ninvariant :safe, e(n < 2 or at(c, 1) == 0)",
     []},
    {:NameClash, :violated,
     "variable :main, 0\naction :main_ do\n guard(e(main < 3))\n next :main, e(main + 1)\nend\ninvariant :safe, e(main < 3)",
     []},
    {:NoActions, :holds, "variable :x, 0\ninvariant :safe, e(x == 0)", []},
    {:SumTimes, :violated,
     "variable :qty, 0\nvariable :total, 0\naction :add do\n guard(e(qty < 3))\n next :qty, e(qty + 1)\n next :total, e((qty + 1) * 10)\nend\ninvariant :safe, e(total < 30)",
     []},
    {:IfAnd, :violated,
     "variable :mode, :a\nvariable :n, 0\naction :go do\n guard(e(n < 3))\n next :n, e(n + 1)\nend\ninvariant :safe, e((if mode == :a, do: true, else: false) and n < 2)",
     []},
    {:ForallImplies, :holds,
     "variable :n, 0\naction :go do\n next :n, 1\nend\ninvariant :safe, implies(forall(:p, [1, 2], e(p > 1)), e(n == 5))",
     []},
    {:ProcExceptInE, :violated,
     "process :node do\n set [1, 2]\n variable :m, nil\n action :fill do\n  guard(e(m == nil))\n  next :m, e(fn_of(:q, set_of([1, 2]), 0))\n end\n action :go do\n  guard(e(m != nil))\n  next :m, e(except(:m, self, 1))\n end\nend\ninvariant :safe, e(implies(at(m, 1) != nil, at(at(m, 1), 1) == 0))",
     []},
    {:DivNegative, :holds,
     "variable :n, 1\naction :go do\n guard(e(n > -3))\n next :n, e(n - 1)\nend\ninvariant :safe, e(div(n, 2) * 2 + rem(n, 2) == n and rem(n, 2) >= 0)\ninvariant :down, e(div(0 - 3, 2) == 0 - 2)",
     []},
    {:EmptyRange, :holds,
     "variable :n, 0\naction :go do\n next :n, e(cardinality(range(2, 0)))\nend\ninvariant :safe, e(n == 0)",
     []}
  ]

  # The simulator refuses `initial`, so only TLC gives these answers.
  @tlc_rows [
    {:InitialSet, :violated,
     "variable :x, type: :integer\nvariable :y, 0\ninitial do\n constraint e(in_set(x, set_of([1, 2])))\nend\naction :go do\n guard(e(y == 0))\n next :y, e(x)\nend\ninvariant :safe, e(y != 2)",
     []}
  ]

  specs =
    for {name, verdict, body, constants} <- @rows ++ @tlc_rows do
      module = Module.concat(__MODULE__, name)
      contents = Code.string_to_quoted!("use TLX.Spec\n" <> body)
      Module.create(module, contents, Macro.Env.location(__ENV__))
      {module, verdict, constants}
    end

  @specs specs

  @doc "Returns `{module, verdict, constants}` for each spec that the simulator can run."
  def all, do: Enum.take(@specs, length(@rows))

  @doc "Returns the same for each spec that TLC can check, which is all of them."
  def for_tlc, do: @specs
end
