defmodule GiocciPico.MixProject do
  use Mix.Project

  def project do
    port = fn ->
      case :os.type() do
        {:unix, :linux} -> "/dev/ttyACM0"
        {:unix, :darwin} -> "/dev/cu.usbmodem2101"
      end
    end

    [
      app: :giocci_pico,
      version: version(),
      build_path: "./_build",
      config_path: "./config/config.exs",
      deps_path: "./deps",
      lockfile: "./mix.lock",
      elixir: "~> 1.19",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      atomvm: [
        start: GiocciPico.Sample.Application
      ],
      aliases: [
        # Without --no-start, running mix test from the umbrella root starts all
        # umbrella apps.
        test: ["test --no-start"],
        flash: [
          # Force recompilation to pick up compile-time environment variable changes
          # (e.g. WIFI_SSID, WIFI_PASSWORD, ZENOHD_CONNECT_ENDPOINTS).
          "compile --force",
          "atomvm.packbeam",
          "atomvm.esp32.flash --port #{port.()} --baud 921600"
        ]
      ],
      description: description(),
      package: package(),
      docs: docs()
    ]
  end

  def cli do
    [default_target: :avm_esp32]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:atomvm, "~> 0.7.0-beta.0", optional: true, runtime: false},
      {:ex_doc, "~> 0.34", only: :dev, runtime: false, warn_if_outdated: true},
      {:exatomvm, github: "atomvm/exatomvm", only: :dev, runtime: false, override: true},
      {:pythonx, "~> 0.4.0"},
      {:zenohex_pico, "== 0.1.0-alpha.5"}
    ]
  end

  defp description do
    "Client library for GiocciPlatform (resource-permeating computing platform for wide-area distributed systems)"
  end

  defp package do
    [
      # These are the default files included in the package
      files: ~w(lib .formatter.exs mix.exs README* LICENSE* VERSIONS),
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => "https://github.com/biyooon-ex/giocci_platform"}
    ]
  end

  defp docs do
    [
      extras: ["README.md"],
      main: "readme"
    ]
  end

  defp version do
    local_versions = Path.join(__DIR__, "VERSIONS")
    parent_versions = Path.join([__DIR__, "../..", "VERSIONS"])

    read_version(local_versions) ||
      read_version(parent_versions) ||
      fallback_version(local_versions)
  end

  defp read_version(path) do
    if File.exists?(path) do
      path
      |> File.read!()
      |> String.split("\n")
      |> Enum.find_value(fn
        "PROJECT_VERSION=" <> version -> String.trim(version)
        _ -> nil
      end)
    end
  end

  defp fallback_version(versions_path) do
    if allow_missing_versions?() do
      fallback_version = "0.0.0"

      IO.warn(
        "VERSIONS file not found at #{versions_path}; using fallback version #{fallback_version}"
      )

      fallback_version
    else
      raise("VERSIONS file not found at #{versions_path}")
    end
  end

  defp allow_missing_versions? do
    System.get_env("MIX_ALLOW_MISSING_VERSIONS") == "true" ||
      System.get_env("DEPENDABOT") == "true" ||
      (System.get_env("GITHUB_ACTIONS") == "true" &&
         System.get_env("GITHUB_ACTOR") == "dependabot[bot]")
  end
end
