defmodule ApiElixir.Application do
  use Application

  @impl true
  def start(_type, _args) do
    count = ApiElixir.TransactionStore.load_from_env()
    port = String.to_integer(System.get_env("PORT") || "4001")
    IO.puts("Elixir API loaded #{count} transactions. Listening on port #{port}...")

    children = [
      {Bandit, plug: Router, scheme: :http, port: port}
    ]

    opts = [strategy: :one_for_one, name: ApiElixir.Supervisor]
    Supervisor.start_link(children, opts)
  end
end
