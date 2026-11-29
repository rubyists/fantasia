defmodule Mix.BootstrapTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  @tag :tmp_dir
  test "initializes only uninitialized submodules", %{tmp_dir: root} do
    prepare_git_repo(root)
    parent = self()

    git = fn args, dir, opts ->
      send(parent, {:git, args, dir, opts})

      case args do
        ["submodule", "status"] ->
          {"""
           -237dfbb8f72f3ab18722441bb90013400a3b2a1c vendor/Continuum
            f34a2fe99112d4183a702920447455547b92b96c vendor/stokowski (heads/main)
           -70fc0f017529cc622889e15f15cf6bccbdd71284 vendor/linear-cli
           +56f47b917cf577fb2c8bd1a16ff2428a07f9f993 vendor/ash (heads/main)
           """, 0}

        ["submodule", "update", "--init", "--", "vendor/Continuum", "vendor/linear-cli"] ->
          {"", 0}
      end
    end

    output =
      capture_io(fn ->
        assert :ok = Fantasia.MixProject.bootstrap_submodules(root, git)
      end)

    assert output =~ "Initializing submodules: vendor/Continuum, vendor/linear-cli"
    assert_received {:git, ["submodule", "status"], ^root, stream: false}

    assert_received {:git,
                     [
                       "submodule",
                       "update",
                       "--init",
                       "--",
                       "vendor/Continuum",
                       "vendor/linear-cli"
                     ], ^root, stream: true}
  end

  @tag :tmp_dir
  test "does not update when all submodules are already initialized", %{tmp_dir: root} do
    prepare_git_repo(root)
    parent = self()

    git = fn args, dir, opts ->
      send(parent, {:git, args, dir, opts})

      {" 237dfbb8f72f3ab18722441bb90013400a3b2a1c vendor/Continuum (heads/main)\n" <>
         "+70fc0f017529cc622889e15f15cf6bccbdd71284 vendor/linear-cli (heads/main)\n", 0}
    end

    assert :ok = Fantasia.MixProject.bootstrap_submodules(root, git)
    assert_received {:git, ["submodule", "status"], ^root, stream: false}
    refute_received {:git, ["submodule", "update" | _], _, _}
  end

  @tag :tmp_dir
  test "skips submodule bootstrap when .git or .gitmodules is absent", %{tmp_dir: root} do
    assert :ok =
             Fantasia.MixProject.bootstrap_submodules(root, fn _args, _dir, _opts ->
               flunk("git should not be called outside a submodule checkout")
             end)
  end

  @tag :tmp_dir
  test "raises when git submodule update fails", %{tmp_dir: root} do
    prepare_git_repo(root)

    git = fn args, _dir, _opts ->
      case args do
        ["submodule", "status"] ->
          {"-237dfbb8f72f3ab18722441bb90013400a3b2a1c vendor/Continuum\n", 0}

        ["submodule", "update" | _] ->
          {"fatal: remote error\n", 128}
      end
    end

    assert_raise Mix.Error, ~r/git submodule update --init failed with status 128/, fn ->
      capture_io(fn -> Fantasia.MixProject.bootstrap_submodules(root, git) end)
    end
  end

  test "rejects unexpected arguments to mix bootstrap" do
    assert_raise Mix.Error, ~r/mix bootstrap does not accept arguments/, fn ->
      Fantasia.MixProject.bootstrap_submodules(["--bad"])
    end
  end

  test "root aliases wire bootstrap and setup" do
    aliases = Fantasia.MixProject.project()[:aliases]
    assert [bootstrap_fun] = aliases[:bootstrap]
    assert is_function(bootstrap_fun, 1)
    assert aliases[:setup] == ["deps.get", "compile", "linear.setup"]
  end

  @tag :tmp_dir
  test "setup_fresh? returns true when outputs and stamp are newer than sources", %{tmp_dir: root} do
    seed_setup_tree(root, 1_700_000_000, 1_700_000_010)
    assert Fantasia.MixProject.setup_fresh?(root, :dev)
  end

  @tag :tmp_dir
  test "setup_fresh? returns false when a source file is newer than the stamp", %{tmp_dir: root} do
    seed_setup_tree(root, 1_700_000_020, 1_700_000_010)
    refute Fantasia.MixProject.setup_fresh?(root, :dev)
  end

  @tag :tmp_dir
  test "setup_fresh? returns false when a required output is missing", %{tmp_dir: root} do
    seed_setup_tree(root, 1_700_000_000, 1_700_000_010)
    File.rm!(Path.join([root, "vendor", "linear-cli", "deps", "req", "mix.exs"]))
    refute Fantasia.MixProject.setup_fresh?(root, :dev)
  end

  defp seed_setup_tree(root, source_mtime, stamp_mtime) do
    sources = [
      "mix.exs",
      "mix.lock",
      "apps/repo_management/mix.exs",
      "apps/repo_management/lib/mix/tasks/lc.ex",
      "vendor/linear-cli/mix.exs",
      "vendor/linear-cli/mix.lock",
      "vendor/linear-cli/app/mix.exs",
      "vendor/linear-cli/app/mix.lock"
    ]

    outputs = [
      "_build/dev/lib/repo_management/ebin/Elixir.Mix.Tasks.Lc.beam",
      "_build/dev/lib/repo_management/ebin/Elixir.Mix.Tasks.Linear.Profile.beam",
      "vendor/linear-cli/deps/req/mix.exs",
      "vendor/linear-cli/app/deps/ash/mix.exs"
    ]

    for rel <- sources do
      path = Path.join(root, rel)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, "source\n")
      File.touch!(path, source_mtime)
    end

    for rel <- outputs do
      path = Path.join(root, rel)
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, "output\n")
      File.touch!(path, stamp_mtime)
    end

    stamp = Path.join([root, "_build", ".fantasia-setup.stamp"])
    File.mkdir_p!(Path.dirname(stamp))
    File.write!(stamp, "")
    File.touch!(stamp, stamp_mtime)
  end

  defp prepare_git_repo(root) do
    File.mkdir_p!(Path.join(root, ".git"))
    File.write!(Path.join(root, ".gitmodules"), "[submodule \"vendor/Continuum\"]\n")
  end
end
