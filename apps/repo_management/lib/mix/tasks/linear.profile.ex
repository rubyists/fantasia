defmodule Mix.Tasks.Linear.Profile do
  @shortdoc "Creates and activates the Fantasia Linear CLI profile"

  @moduledoc """
  #{@shortdoc}.

      mix linear.profile [--force]

  Activates the `fantasia` profile in `vendor/linear-cli` for team `EXT` and
  project `Fantasia`. If the profile does not exist, this task creates it
  first and then activates it.

  When the vendored CLI is already compiled and `fantasia` is already the
  active profile, this task exits without invoking nested Mix unless
  `--force` is given.

  If `LINEAR_API_KEY` is unset or empty, this task skips profile setup and
  exits cleanly.
  """

  use Mix.Task

  @profile_name "fantasia"
  @team "EXT"
  @project "Fantasia"

  @impl Mix.Task
  def run(args) do
    run(args, repository_root())
  end

  @doc false
  def run(args, root, opts \\ []) do
    force? =
      case args do
        [] -> false
        ["--force"] -> true
        _ -> Mix.raise("mix linear.profile accepts only --force")
      end

    api_key = Keyword.get_lazy(opts, :api_key, fn -> System.get_env("LINEAR_API_KEY") end)
    runner = Keyword.get(opts, :runner, &run_lc/3)
    env = Keyword.get(opts, :env, Mix.env())
    active_check = Keyword.get(opts, :active_check, &active_profile_via_sqlite/1)

    if blank?(api_key) do
      Mix.shell().info("LINEAR_API_KEY not set, skipping Linear CLI profile setup")
      :ok
    else
      checkout = Path.join([root, "vendor", "linear-cli"])

      unless File.regular?(Path.join(checkout, "mix.exs")) do
        Mix.raise(
          "vendored Linear CLI is missing; run git submodule update --init vendor/linear-cli"
        )
      end

      if not force? and profile_already_active?(checkout, env, active_check) do
        :ok
      else
        mix = Keyword.get_lazy(opts, :mix, &find_mix!/0)
        ensure_profile!(mix, checkout, runner)
      end
    end
  end

  @doc false
  def profile_already_active?(checkout, env, active_check \\ &active_profile_via_sqlite/1) do
    beam =
      Path.join([
        checkout,
        "app",
        "_build",
        to_string(env),
        "lib",
        "linear_cli",
        "ebin",
        "Elixir.LinearCli.CLI.beam"
      ])

    db_path = profile_db_path(checkout, env)

    File.regular?(beam) and File.regular?(db_path) and active_check.(db_path) == @profile_name
  end

  defp profile_db_path(_checkout, :prod) do
    Path.join([System.user_home!(), ".linear_cli", "profiles.db"])
  end

  defp profile_db_path(checkout, _env) do
    Path.join([checkout, "app", "profiles_dev.db"])
  end

  defp active_profile_via_sqlite(db_path) do
    case System.find_executable("sqlite3") do
      nil ->
        nil

      sqlite3 ->
        args = [
          "-init",
          "/dev/null",
          "-batch",
          "-noheader",
          "-cmd",
          ".mode list",
          db_path,
          "SELECT name FROM profiles WHERE active = 1;"
        ]

        case System.cmd(sqlite3, args, stderr_to_stdout: true) do
          {output, 0} -> String.trim(output)
          {_output, _status} -> nil
        end
    end
  end

  defp ensure_profile!(mix, checkout, runner) do
    case runner.(mix, ["lc", "profile", "use", @profile_name], checkout) do
      {_output, 0} ->
        Mix.shell().info("Linear CLI profile #{@profile_name} is active")
        :ok

      {_output, _status} ->
        create_args = [
          "lc",
          "profile",
          "create",
          "--team",
          @team,
          "--project",
          @project,
          @profile_name
        ]

        case runner.(mix, create_args, checkout) do
          {_output, 0} ->
            activate_created_profile!(mix, checkout, runner)

          {output, status} ->
            raise_profile_error("create", status, output)
        end
    end
  end

  defp activate_created_profile!(mix, checkout, runner) do
    case runner.(mix, ["lc", "profile", "use", @profile_name], checkout) do
      {_output, 0} ->
        Mix.shell().info(
          "Created and activated Linear CLI profile #{@profile_name} (#{@team} / #{@project})"
        )

        :ok

      {output, status} ->
        raise_profile_error("activate", status, output)
    end
  end

  defp raise_profile_error(action, status, output) do
    detail = String.trim(output)
    suffix = if detail == "", do: "", else: ":\n#{detail}"

    Mix.raise(
      "could not #{action} Linear CLI profile #{@profile_name} (exited with status #{status})#{suffix}"
    )
  end

  defp run_lc(mix, args, checkout) do
    System.cmd(mix, args,
      cd: checkout,
      env: [{"MIX_QUIET", "1"}],
      stderr_to_stdout: true
    )
  end

  defp find_mix! do
    System.find_executable("mix") || Mix.raise("could not find mix on PATH")
  end

  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_value), do: true

  defp repository_root do
    Path.expand("../../../../..", __DIR__)
  end
end
