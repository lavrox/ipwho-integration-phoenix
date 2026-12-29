defmodule IPWhoPlug.MixProject do
  use Mix.Project

  @version "0.1.0"
  @source_url "https://github.com/lavrox/ipwho-integration-phoenix"

  def project do
    [
      app: :ipwho_plug,
      version: @version,
      elixir: "~> 1.17",
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      name: "IPWhoPlug",
      description:
        "IP geolocation plug for Plug and Phoenix, using the IPWho.org IP geolocation API " <>
          "(https://www.ipwho.org): country, currency, time zone, VPN and Tor flags, and country rules.",
      source_url: @source_url,
      package: package(),
      docs: [main: "readme", extras: ["README.md"]]
    ]
  end

  def application do
    [extra_applications: [:logger, :public_key, :ssl]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:plug, "~> 1.16"},
      {:mint, "~> 1.6"},
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:bandit, "~> 1.5", only: :test},
      {:phoenix, "~> 1.8", only: :test},
      {:jason, "~> 1.4", only: :test}
    ]
  end

  defp package do
    [
      maintainers: ["Lavrox"],
      licenses: ["MIT"],
      links: %{"IPWho.org" => "https://www.ipwho.org", "GitHub" => @source_url},
      files: ["lib", "mix.exs", "README.md", "LICENSE", ".formatter.exs"]
    ]
  end
end
