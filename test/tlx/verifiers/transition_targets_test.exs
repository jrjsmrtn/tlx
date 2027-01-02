# SPDX-FileCopyrightText: 2026 Georges Martin
# SPDX-License-Identifier: MIT

defmodule TLX.Verifiers.TransitionTargetsTest do
  # Captures :stderr, which is shared between tests, so this must not be async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureIO

  alias Spark.Error.DslError
  alias TLX.Verifiers.TransitionTargets

  # Compiles a spec from source and returns what the compiler printed together
  # with the verifier's own result.
  defp verify(name, body) do
    module = Module.concat(__MODULE__, name)

    source = """
    defmodule #{inspect(module)} do
      use TLX.Spec
      #{body}
    end
    """

    output = capture_io(:stderr, fn -> Code.compile_string(source) end)
    refute output =~ "Exception while verifying"

    {TransitionTargets.verify(module.spark_dsl_config()), output}
  end

  defp assert_undeclared({result, output}, action, variable) do
    expected = "Action #{inspect(action)} references undeclared variable #{inspect(variable)}"

    assert {:error, %DslError{message: message}} = result
    assert message =~ expected
    assert output =~ expected
    message
  end

  describe "global actions" do
    test "accepts declared targets" do
      assert {:ok, ""} =
               verify(:GlobalValid, """
               variable :x, 0

               action :inc do
                 next :x, e(x + 1)
               end
               """)
    end

    test "reports an undeclared target and suggests the closest name" do
      message =
        verify(:GlobalTypo, """
        variable :count, 0

        action :inc do
          next :coutn, e(count + 1)
        end
        """)
        |> assert_undeclared(:inc, :coutn)

      assert message =~ "Did you mean :count?"
    end

    test "reports an undeclared target inside a branch" do
      verify(:BranchTypo, """
      variable :x, 0

      action :choose do
        branch :left do
          next :typo, 1
        end
      end
      """)
      |> assert_undeclared(:choose, :typo)
    end

    test "reports an undeclared target inside pick" do
      verify(:PickTypo, """
      variable :x, 0

      action :choose do
        pick :v, [1, 2] do
          next :typo, e(v)
        end
      end
      """)
      |> assert_undeclared(:choose, :typo)
    end

    test "accepts a declared target inside pick" do
      assert {:ok, ""} =
               verify(:PickValid, """
               variable :x, 0

               action :choose do
                 pick :v, [1, 2] do
                   next :x, e(v)
                 end
               end
               """)
    end
  end

  describe "process actions" do
    test "accepts a process with no actions" do
      assert {:ok, ""} =
               verify(:ProcessEmpty, """
               variable :x, 0

               process :p do
                 set [:n1]
               end
               """)
    end

    test "accepts global and process-local targets" do
      assert {:ok, ""} =
               verify(:ProcessValid, """
               variable :x, 0

               process :p do
                 set [:n1]
                 variable :local, 0

                 action :step do
                   next :x, e(x + 1)
                   next :local, 1
                 end
               end
               """)
    end

    test "reports an undeclared target" do
      verify(:ProcessTypo, """
      variable :x, 0

      process :p do
        set [:n1]

        action :step do
          next :typo, 1
        end
      end
      """)
      |> assert_undeclared(:step, :typo)
    end

    test "reports an undeclared target inside pick" do
      verify(:ProcessPickTypo, """
      variable :x, 0

      process :p do
        set [:n1]

        action :step do
          pick :v, [1, 2] do
            next :typo, e(v)
          end
        end
      end
      """)
      |> assert_undeclared(:step, :typo)
    end

    test "checks every process, and keeps local variables private to their process" do
      verify(:SecondProcess, """
      variable :x, 0

      process :first do
        set [:n1]
        variable :local, 0

        action :own do
          next :local, 1
        end
      end

      process :second do
        set [:n2]

        action :foreign do
          next :local, 1
        end
      end
      """)
      |> assert_undeclared(:foreign, :local)
    end
  end
end
