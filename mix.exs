defmodule Fantasia.MixProject do
  use Mix.Project

  @version ".version.txt" |> File.read!() |> String.trim()

  def project do
    [
      apps_path: "apps",
      version: @version,
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps()
    ]
  end

  # Dependencies listed here are available only for this
  # project and cannot be accessed from applications inside
  # the apps folder.
  #
  # Run "mix help deps" for examples and options.
  defp deps do
    []
  end

  defp aliases do
    [
      bootstrap: [&bootstrap/1],
      setup: ["deps.get", "compile", "linear.setup"]
    ]
  end

  @doc false
  def bootstrap(args) do
    force? =
      case args do
        [] -> false
        ["--force"] -> true
        _ -> Mix.raise("mix bootstrap accepts only --force")
      end

    bootstrap_submodules(__DIR__, &run_git/3)
    touch_stamp!(__DIR__, ".fantasia-submodules.stamp")

    if force? or not setup_fresh?(__DIR__, Mix.env()) do
      Mix.Task.run("setup")
      touch_stamp!(__DIR__, ".fantasia-setup.stamp")
    else
      ensure_repo_management_loaded!(__DIR__, Mix.env())
    end

    Mix.Task.run("linear.profile", args)
  end

  @doc false
  def bootstrap_submodules([]), do: bootstrap_submodules(__DIR__, &run_git/3)

  def bootstrap_submodules(_args) do
    Mix.raise("mix bootstrap does not accept arguments")
  end

  @doc false
  def bootstrap_submodules(root, git) do
    if File.exists?(Path.join(root, ".git")) and File.regular?(Path.join(root, ".gitmodules")) do
      case uninitialized_submodules!(root, git) do
        [] ->
          :ok

        paths ->
          Mix.shell().info("Initializing submodules: #{Enum.join(paths, ", ")}")

          case git.(["submodule", "update", "--init", "--" | paths], root, stream: true) do
            {_output, 0} ->
              :ok

            {output, status} ->
              detail = String.trim(output)
              suffix = if detail == "", do: "", else: ":\n#{detail}"
              Mix.raise("git submodule update --init failed with status #{status}#{suffix}")
          end
      end
    end

    :ok
  end

  @doc false
  def setup_fresh?(root, env \\ :dev) do
    stamp = stamp_path(root, ".fantasia-setup.stamp")
    outputs = setup_outputs(root, env)
    sources = setup_sources(root)

    with {:ok, %File.Stat{mtime: stamp_mtime}} <- File.stat(stamp, time: :posix),
         true <- Enum.all?(outputs, &File.regular?/1) do
      Enum.all?(sources, fn source ->
        case File.stat(source, time: :posix) do
          {:ok, %File.Stat{mtime: source_mtime}} -> source_mtime <= stamp_mtime
          {:error, _reason} -> false
        end
      end)
    else
      _ -> false
    end
  end

  defp setup_outputs(root, env) do
    ebin = Path.join([root, "_build", to_string(env), "lib", "repo_management", "ebin"])

    [
      Path.join(ebin, "Elixir.Mix.Tasks.Lc.beam"),
      Path.join(ebin, "Elixir.Mix.Tasks.Linear.Profile.beam"),
      Path.join([root, "vendor", "linear-cli", "deps", "req", "mix.exs"]),
      Path.join([root, "vendor", "linear-cli", "app", "deps", "ash", "mix.exs"])
    ]
  end

  defp setup_sources(root) do
    static = [
      Path.join(root, "mix.exs"),
      Path.join(root, "mix.lock"),
      Path.join([root, "vendor", "linear-cli", "mix.exs"]),
      Path.join([root, "vendor", "linear-cli", "mix.lock"]),
      Path.join([root, "vendor", "linear-cli", "app", "mix.exs"]),
      Path.join([root, "vendor", "linear-cli", "app", "mix.lock"])
    ]

    dynamic =
      Path.wildcard(Path.join([root, "apps", "*", "mix.exs"])) ++
        Path.wildcard(Path.join([root, "apps", "repo_management", "lib", "**", "*.ex"]))

    static ++ dynamic
  end

  defp ensure_repo_management_loaded!(root, env) do
    for app <- ["stokowski", "repo_management"] do
      ebin = Path.join([root, "_build", to_string(env), "lib", app, "ebin"])

      if File.dir?(ebin) do
        Code.prepend_path(ebin)
      end
    end
  end

  defp touch_stamp!(root, filename) do
    path = stamp_path(root, filename)
    File.mkdir_p!(Path.dirname(path))
    File.touch!(path)
  end

  defp stamp_path(root, filename) do
    Path.join([root, "_build", filename])
  end

  defp uninitialized_submodules!(root, git) do
    case git.(["submodule", "status"], root, stream: false) do
      {output, 0} ->
        output
        |> String.split("\n", trim: true)
        |> Enum.flat_map(fn
          "-" <> rest ->
            case String.split(rest, ~r/\s+/, parts: 2) do
              [_sha, path] -> [String.trim(path)]
              _ -> []
            end

          _initialized ->
            []
        end)

      {output, status} ->
        detail = String.trim(output)
        suffix = if detail == "", do: "", else: ":\n#{detail}"
        Mix.raise("git submodule status failed with status #{status}#{suffix}")
    end
  end

  defp run_git(args, root, opts) do
    git = System.find_executable("git") || Mix.raise("could not find git on PATH")

    cmd_opts =
      if Keyword.get(opts, :stream, false) do
        [cd: root, into: IO.stream(:stdio, :line), stderr_to_stdout: true]
      else
        [cd: root, stderr_to_stdout: true]
      end

    case System.cmd(git, args, cmd_opts) do
      {output, status} when is_binary(output) -> {output, status}
      {_stream, status} -> {"", status}
    end
  end
end
