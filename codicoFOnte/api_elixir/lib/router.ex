defmodule Router do
  use Plug.Router

  alias ApiElixir.{HtmlView, Json, TransactionStore}

  plug :match
  plug :fetch_query_params
  plug :dispatch

  get "/" do
    body = HtmlView.render_stats(TransactionStore.stats())
    send_html(conn, HtmlView.layout("Estatísticas", TransactionStore.count(), body))
  end

  get "/ui/transactions" do
    offset = parse_int(conn.params["offset"], 0, 0, 1_000_000)
    limit = parse_int(conn.params["limit"], 20, 1, 200)
    items = TransactionStore.list_paginated(offset, limit)
    body = HtmlView.render_transactions("Transações (offset=#{offset}, limit=#{limit})", items)
    send_html(conn, HtmlView.layout("Transações", TransactionStore.count(), body))
  end

  get "/ui/filter" do
    start_step = parse_int(conn.params["start_step"], 1, 1, 100_000)
    end_step = parse_int(conn.params["end_step"], 168, 1, 100_000)
    res = TransactionStore.filter_by_step(start_step, end_step)
    summary = "<div class=\"card\"><h3>Filtro por Período (#{start_step}h a #{end_step}h)</h3><p>Encontradas: <strong>#{res.count}</strong> | Volume: <strong>R$ #{:erlang.float_to_binary(res.total_amount, decimals: 2)}</strong> (mostrando até 50)</p></div>"
    body = summary <> HtmlView.render_transactions("Amostra do Período", res.sample)
    send_html(conn, HtmlView.layout("Filtro", res.count, body))
  end

  get "/ui/by-category" do
    body = HtmlView.render_categories(TransactionStore.group_by_type())
    send_html(conn, HtmlView.layout("Por Tipo", TransactionStore.count(), body))
  end

  get "/ui/top" do
    n = parse_int(conn.params["n"], 10, 1, 100)
    body = HtmlView.render_transactions("Top #{n} Maiores Transações", TransactionStore.top_transactions(n))
    send_html(conn, HtmlView.layout("Top #{n}", TransactionStore.count(), body))
  end

  get "/ui/report" do
    body = HtmlView.render_report(TransactionStore.financial_report())
    send_html(conn, HtmlView.layout("Relatório", TransactionStore.count(), body))
  end

  get "/health" do
    send_json(conn, 200, %{status: "ok", records: TransactionStore.count()})
  end

  get "/transactions" do
    offset = parse_int(conn.params["offset"], 0, 0, 1_000_000)
    limit = parse_int(conn.params["limit"], 50, 1, 500)
    items = TransactionStore.list_paginated(offset, limit)
    send_json(conn, 200, %{offset: offset, limit: limit, count: length(items), data: items})
  end

  get "/transactions/filter" do
    start_step = parse_int(conn.params["start_step"], 1, 1, 100_000)
    end_step = parse_int(conn.params["end_step"], 168, 1, 100_000)
    res = TransactionStore.filter_by_step(start_step, end_step)

    send_json(conn, 200, %{
      start_step: start_step,
      end_step: end_step,
      count: res.count,
      total_amount: res.total_amount,
      sample: Enum.take(res.sample, 20)
    })
  end

  get "/transactions/by-category" do
    send_json(conn, 200, %{categories: TransactionStore.group_by_type()})
  end

  get "/transactions/stats" do
    send_json(conn, 200, TransactionStore.stats())
  end

  get "/transactions/top" do
    n = parse_int(conn.params["n"], 10, 1, 100)
    send_json(conn, 200, %{n: n, data: TransactionStore.top_transactions(n)})
  end

  get "/reports/financial" do
    send_json(conn, 200, TransactionStore.financial_report())
  end

  match _ do
    send_json(conn, 404, %{error: "Not Found"})
  end

  defp send_html(conn, html) do
    conn
    |> put_resp_content_type("text/html; charset=utf-8")
    |> send_resp(200, html)
  end

  defp send_json(conn, status, payload) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Json.encode(payload))
  end

  defp parse_int(nil, default, _min, _max), do: default

  defp parse_int(str, default, min_v, max_v) do
    case Integer.parse(str) do
      {v, _} -> v |> max(min_v) |> min(max_v)
      :error -> default
    end
  end
end
