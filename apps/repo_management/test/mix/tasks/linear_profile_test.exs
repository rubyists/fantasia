defmodule Mix.Tasks.Linear.ProfileTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Mix.Tasks.Linear.Profile

  @tag :tmp_dir
  test "skips profile setup when LINEAR_API_KEY is unset", %{tmp_dir: root} do
    parent = self()

    output =
      capture_io(fn ->
        assert :ok =
                 Profile.run([], root,
                   api_key: nil,
                   mix: "mix",
                   runner: fn mix, args, dir ->
                     send(parent, {:run, mix, args, dir})
                     {"", 0}
                   end
                 )
      end)

    assert output =~ "LINEAR_API_KEY not set, skipping Linear CLI profile setup"
    refute_received {:run, _, _, _}
  end

  @tag :tmp_dir
  test "skips profile setup when LINEAR_API_KEY is blank", %{tmp_dir: root} do
    assert :ok =
             Profile.run([], root,
               api_key: "   ",
               mix: "mix",
               runner: fn _mix, _args, _dir -> flunk("runner should not execute") end
             )
  end

  @tag :tmp_dir
  test "fails fast when vendor/linear-cli is missing", %{tmp_dir: root} do
    assert_raise Mix.Error, ~r/git submodule update --init vendor\/linear-cli/, fn ->
      Profile.run([], root, api_key: "lin_api_test", mix: "mix")
    end
  end

  @tag :tmp_dir
  test "activates the existing fantasia profile in one invocation", %{tmp_dir: root} do
    checkout = prepare_checkout(root)
    parent = self()

    output =
      capture_io(fn ->
        assert :ok =
                 Profile.run([], root,
                   api_key: "lin_api_test",
                   mix: "mix",
                   runner: fn mix, args, dir ->
                     send(parent, {:run, mix, args, dir})
                     {"Switched to profile fantasia\n", 0}
                   end
                 )
      end)

    assert output =~ "Linear CLI profile fantasia is active"
    assert_received {:run, "mix", ["lc", "profile", "use", "fantasia"], ^checkout}
    refute_received {:run, _, _, _}
  end

  @tag :tmp_dir
  test "creates and activates the fantasia profile when missing", %{tmp_dir: root} do
    checkout = prepare_checkout(root)
    parent = self()

    runner = fn mix, args, dir ->
      send(parent, {:run, mix, args, dir})

      case args do
        ["lc", "profile", "use", "fantasia"] ->
          if Process.get(:created?) do
            {"Switched to profile fantasia\n", 0}
          else
            {"No profile named fantasia\n", 66}
          end

        ["lc", "profile", "create", "--team", "EXT", "--project", "Fantasia", "fantasia"] ->
          Process.put(:created?, true)
          {"Created profile fantasia\n", 0}
      end
    end

    output =
      capture_io(fn ->
        assert :ok = Profile.run([], root, api_key: "lin_api_test", mix: "mix", runner: runner)
      end)

    assert output =~ "Created and activated Linear CLI profile fantasia (EXT / Fantasia)"
    assert_received {:run, "mix", ["lc", "profile", "use", "fantasia"], ^checkout}

    assert_received {:run, "mix",
                     [
                       "lc",
                       "profile",
                       "create",
                       "--team",
                       "EXT",
                       "--project",
                       "Fantasia",
                       "fantasia"
                     ], ^checkout}

    assert_received {:run, "mix", ["lc", "profile", "use", "fantasia"], ^checkout}
  end

  @tag :tmp_dir
  test "raises with detail when creating the profile fails", %{tmp_dir: root} do
    prepare_checkout(root)

    runner = fn _mix, args, _dir ->
      case args do
        ["lc", "profile", "use", "fantasia"] -> {"No profile named fantasia\n", 66}
        ["lc", "profile", "create" | _] -> {"compile failure\n", 1}
      end
    end

    assert_raise Mix.Error,
                 ~r/could not create Linear CLI profile fantasia.*compile failure/s,
                 fn ->
                   Profile.run([], root, api_key: "lin_api_test", mix: "mix", runner: runner)
                 end
  end

  @tag :tmp_dir
  test "skips nested mix when vendored CLI is compiled and fantasia is already active", %{
    tmp_dir: root
  } do
    checkout = prepare_compiled_checkout(root)
    db_path = Path.join([checkout, "app", "profiles_dev.db"])

    assert :ok =
             Profile.run([], root,
               api_key: "lin_api_test",
               env: :dev,
               mix: "mix",
               active_check: fn ^db_path -> "fantasia" end,
               runner: fn _mix, _args, _dir -> flunk("runner should not execute") end
             )
  end

  @tag :tmp_dir
  test "forces activation with --force even when fantasia is already active", %{tmp_dir: root} do
    checkout = prepare_compiled_checkout(root)
    parent = self()

    capture_io(fn ->
      assert :ok =
               Profile.run(["--force"], root,
                 api_key: "lin_api_test",
                 env: :dev,
                 mix: "mix",
                 active_check: fn _db_path -> "fantasia" end,
                 runner: fn mix, args, dir ->
                   send(parent, {:run, mix, args, dir})
                   {"Switched to profile fantasia\n", 0}
                 end
               )
    end)

    assert_received {:run, "mix", ["lc", "profile", "use", "fantasia"], ^checkout}
  end

  @tag :tmp_dir
  test "rejects unexpected arguments", %{tmp_dir: root} do
    assert_raise Mix.Error, ~r/accepts only --force/, fn ->
      Profile.run(["--unexpected"], root)
    end
  end

  defp prepare_checkout(root) do
    checkout = Path.join([root, "vendor", "linear-cli"])
    File.mkdir_p!(checkout)
    File.write!(Path.join(checkout, "mix.exs"), "defmodule RepoTasks.MixProject, do: nil\n")
    checkout
  end

  defp prepare_compiled_checkout(root) do
    checkout = prepare_checkout(root)

    beam =
      Path.join([
        checkout,
        "app",
        "_build",
        "dev",
        "lib",
        "linear_cli",
        "ebin",
        "Elixir.LinearCli.CLI.beam"
      ])

    File.mkdir_p!(Path.dirname(beam))
    File.write!(beam, "")
    File.write!(Path.join([checkout, "app", "profiles_dev.db"]), "")
    checkout
  end
end
