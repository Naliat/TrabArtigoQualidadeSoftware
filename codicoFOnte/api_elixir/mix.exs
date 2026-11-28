defmodule ApiElixir.MixProject do
  use Mix.Project

  def project do
    [
      app: :api_elixir,
      version: "0.1.0",
      elixir: "~> 1.14",
      start_permanent: Mix.env() == :prod,
      deps: deps()
    ]
  end

  def application do
    [
      extra_applications: [:logger],
      mod: {ApiElixir.Application, []}
    ]
  end

  defp deps do
    [
      {:bandit, "~> 1.4.2"},
      {:plug, "~> 1.14.0", override: true}
    ]
  end
end
