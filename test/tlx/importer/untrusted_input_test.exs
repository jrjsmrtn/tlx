# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Importer.UntrustedInputTest do
  @moduledoc """
  Text from an imported file must never become code that runs when the generated
  spec is compiled.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias TLX.Importer.{Codegen, PlusCalParser, TlaParser}

  @attacks [
    "System.halt(1)",
    "x) ; System.halt(1) ; (x",
    "x)) ; System.halt(1) ; ((x",
    "x) end ; System.halt(1) ; e(x",
    "\"a\" <> \"\#{System.halt(1)}\"",
    "x = 0 @@ System.halt(1)",
    "unquote(System.halt(1))",
    "x # System.halt(1)",
    "(fn -> System.halt(1) end).()"
  ]

  @names ["a) ; System.halt(1) ; (b", "a\nSystem.halt(1)", "a, b: System.halt(1)", "A.B"]

  defp tla(guard, next, invariant) do
    """
    ---- MODULE M ----
    EXTENDS Integers
    VARIABLES x
    Init == x = 0
    go ==
        /\\ #{guard}
        /\\ x' = #{next}
    Next == go
    Spec == Init /\\ [][Next]_x
    inv == #{invariant}
    prop == [](#{invariant})
    ====
    """
  end

  defp pluscal(guard, next, invariant) do
    """
    ---- MODULE M ----
    EXTENDS Integers
    (* --algorithm M {
    variables
        x = 0;

    {
        go:
            await #{guard};
            x := #{next};
    }
    } *)
    \\* BEGIN TRANSLATION
    \\* END TRANSLATION
    inv == #{invariant}
    ====
    """
  end

  defp import_with(parser, text) do
    capture_log(fn -> send(self(), {:source, text |> parser.parse() |> Codegen.to_tlx()}) end)
    assert_received {:source, source}
    source
  end

  # Only these calls may appear outside `e(...)`. What is inside is quoted.
  @dsl ~w(import defspec variable constant action await next invariant property
          process set branch guard pick initial constraint always eventually leads_to do e)a

  defp assert_inert(source) do
    ast = Code.string_to_quoted!(source)

    {_, calls} =
      Macro.traverse(
        ast,
        [],
        fn
          {:e, _, [body]}, acc -> {nil, nested_calls(body) ++ acc}
          {name, _, args} = node, acc when is_list(args) -> {node, [name | acc]}
          node, acc -> {node, acc}
        end,
        &{&1, &2}
      )

    assert Enum.uniq(calls) -- [:__block__, :__aliases__ | @dsl] == [],
           "runs code:\n" <> source
  end

  # A remote call or an anonymous function inside e(...) is not TLX.
  defp nested_calls(body) do
    {_, found} =
      Macro.prewalk(body, [], fn
        {{:., _, _}, _, _} = node, acc ->
          {node, [:remote_call | acc]}

        {name, _, args} = node, acc when name in [:fn, :unquote, :<<>>] and is_list(args) ->
          {node, [name | acc]}

        node, acc ->
          {node, acc}
      end)

    found
  end

  for {name, parser, file} <- [{"TLA+", TlaParser, :tla}, {"PlusCal", PlusCalParser, :pluscal}] do
    test "#{name}: crafted expressions stay inert" do
      for attack <- @attacks, position <- 0..2 do
        [guard, next, invariant] = List.replace_at(["x = 0", "1", "x = 1"], position, attack)
        text = unquote(file)(guard, next, invariant)
        source = import_with(unquote(parser), text)
        assert_inert(source)
        # It is reported, rather than dropped in silence.
        if attack == "System.halt(1)", do: assert(source =~ ~r/# .* not imported: .*System\.halt/)
      end
    end
  end

  test "PlusCal: crafted branches stay inert" do
    for attack <- @attacks do
      text =
        pluscal("x = 0", "1", "x = 1")
        |> String.replace(
          "x := 1;",
          "either { await #{attack}; x := #{attack}; }\n or { x := 2; }"
        )

      assert text =~ "either"
      source = import_with(PlusCalParser, text)
      assert source =~ "branch"
      assert_inert(source)
    end
  end

  test "PlusCal: crafted macros, choices, processes and initial sets stay inert" do
    for attack <- @attacks, syntax <- [:c, :p] do
      text = crafted_algorithm(attack, syntax)
      source = import_with(PlusCalParser, text)
      assert source =~ "action"
      assert_inert(source)
    end
  end

  defp crafted_algorithm(attack, :c) do
    """
    ---- MODULE M ----
    (* --algorithm M {
    variables
        x \\in #{attack};

    macro go() {
        await #{attack};
        with (v \\in #{attack}) {
            x := #{attack} || y := v;
        }
    }

    process (worker \\in {1, 2})
    variables
        y = #{attack};
    {
        worker_loop:
        while (TRUE) {
            go();
        }
    }
    } *)
    ====
    """
  end

  defp crafted_algorithm(attack, :p) do
    """
    ---- MODULE M ----
    (* --algorithm M
    variables
        x \\in #{attack};

    macro go() begin
        await #{attack};
        with v \\in #{attack} do
            x := #{attack} || y := v;
        end with;
    end macro;

    process worker \\in {1, 2}
    variables
        y = #{attack};
    begin
        worker_loop:
        while TRUE do
            go();
        end while;
    end process;
    end algorithm; *)
    ====
    """
  end

  test "ordinary expressions are still imported" do
    for {parser, text} <- [
          {TlaParser, tla("x < 3 /\\ x # 7", "x + 1", "x >= 0")},
          {PlusCalParser, pluscal("x < 3 /\\ x # 7", "x + 1", "x >= 0")}
        ] do
      source = import_with(parser, text)
      refute source =~ "not imported"
      assert source =~ "x < 3 and x != 7"
      assert source =~ "x + 1"
      assert source =~ "x >= 0"
    end
  end

  test "a definition that is not imported is reported, and the rest is kept" do
    text =
      tla("x = 0", "1", "x >= 0")
      |> String.replace("Next ==", "odd(a, b) ==\n    a # b\nNext ==")

    source = import_with(TlaParser, text)
    assert_inert(source)
    assert source =~ ~S|# definition not imported: "odd(a, b) ==|
    assert source =~ "invariant(:inv, e(x >= 0))"

    unread = String.replace(text, "Init ==", "ASSUME System.halt(1)\nInit ==")
    source = import_with(TlaParser, unread)
    assert_inert(source)
    assert source =~ ~S|# definition not imported: "ASSUME System.halt(1)|
  end

  test "crafted names are refused" do
    base = %{module_name: "M", variables: ["x"], init: []}

    for name <- @names,
        parsed <- [
          %{base | module_name: name},
          %{base | variables: [name]},
          Map.put(base, :constants, [name]),
          Map.put(base, :invariants, [%{name: name, expr: "x"}]),
          Map.put(base, :properties, [%{name: name, expr: "x"}]),
          Map.put(base, :actions, [%{name: name, transitions: []}]),
          Map.put(base, :actions, [%{name: "a", transitions: [%{variable: name, expr: "1"}]}]),
          Map.put(base, :processes, [%{name: name, set: "s", actions: []}]),
          Map.put(base, :processes, [%{name: "p", set: name, actions: []}]),
          Map.put(base, :processes, [%{name: "p", set: "s", variables: [%{name: name}]}])
        ] do
      assert_raise ArgumentError, ~r/is not a name/, fn -> Codegen.to_tlx(parsed) end
    end
  end
end
