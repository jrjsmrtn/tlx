# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Emitter.AtomsTest do
  use ExUnit.Case, async: true

  alias TLX.Emitter.Atoms

  defmodule Places do
    use TLX.Spec

    variable :state, :in_default
    variable :seen, MapSet.new([:in_set_default])
    variable :info, %{field: :in_map_default}

    initial do
      constraint(e(state != :in_initial))
    end

    action :go do
      guard(e(state == :in_guard))
      next :state, :in_next
    end

    action :choose do
      branch :left do
        guard(e(state == :in_branch_guard))
        next :state, :in_branch
      end
    end

    action :pick_one do
      pick :p, e(set_of([:in_pick_set])) do
        next :state, :in_pick
      end
    end

    invariant :inv, e(state != :in_invariant)
    property :prop, always(eventually(e(state == :in_property)))
  end

  defmodule Constructs do
    use TLX.Spec

    variable :x, 0
    variable :f, %{}

    invariant :i_case, case_of([{e(x == :case_cond), :case_value}, {:otherwise, :case_else}])
    invariant :i_case_ast, e(case_of([{x == :case_ast, 1}]))
    invariant :i_record, record(status: :record_value)
    invariant :i_record_ast, e(record(status: :record_ast))
    invariant :i_except, except_many(e(f), [{e(:except_key), :except_value}])
    invariant :i_if, e(if x == 0, do: :then_value, else: :else_value)
    invariant :i_at, e(at(f, :at_key))
    invariant :i_tuple, tuple([:tuple_value, 1])
    invariant :i_implies, implies(e(x == :implies_left), e(x == :implies_right))
  end

  # Atoms here are names of things, not model values.
  defmodule Names do
    use TLX.Spec

    constant :nodes
    constant :limit
    variable :x, 0

    action :go do
      pick :picked, :nodes do
        next :x, e(picked)
      end
    end

    invariant :i_forall, forall(:n, :nodes, e(n != 0))
    invariant :i_forall_ast, e(forall(:m, :undeclared_set, m != 0))
    invariant :i_filter, e(cardinality(filter(:k, :undeclared_set, k != 0)) >= 0)
    invariant :i_let, let_in(:tmp, e(x + 1), e(tmp > limit))
    invariant :i_bound, e(forall(:b, :nodes, at(x, :b)))
    invariant :i_var, subset(:x, :nodes)
    invariant :i_bool, e(x == true or x == nil)
  end

  test "collects atoms wherever a spec can use a value" do
    assert Atoms.collect(Places) == [
             :field,
             :in_branch,
             :in_branch_guard,
             :in_default,
             :in_guard,
             :in_initial,
             :in_invariant,
             :in_map_default,
             :in_next,
             :in_pick,
             :in_pick_set,
             :in_property,
             :in_set_default
           ]
  end

  test "collects atoms from every kind of expression" do
    assert Atoms.collect(Constructs) == [
             :at_key,
             :case_ast,
             :case_cond,
             :case_else,
             :case_value,
             :else_value,
             :except_key,
             :except_value,
             :implies_left,
             :implies_right,
             :record_ast,
             :record_value,
             :status,
             :then_value,
             :tuple_value
           ]
  end

  test "ignores bound names, set names, variables and constants" do
    # `nil` is a value, unlike the names and booleans.
    assert Atoms.collect(Names) == [nil]
  end
end
