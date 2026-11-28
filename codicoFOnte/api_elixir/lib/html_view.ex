defmodule ApiElixir.HtmlView do
  def layout(title, records_count, body_html) do
    """
    <!DOCTYPE html>
    <html lang="pt-BR">
    <head>
      <meta charset="UTF-8">
      <title>#{title} — Elixir SSR</title>
      <style>
        body { font-family: sans-serif; background: #0f172a; color: #f8fafc; margin: 24px; }
        .wrap { max-width: 1050px; margin: 0 auto; }
        header { display: flex; justify-content: space-between; align-items: center; border-bottom: 1px solid #334155; padding-bottom: 12px; margin-bottom: 16px; }
        .badge { background: #6b21a8; padding: 6px 12px; border-radius: 999px; font-size: 13px; font-weight: bold; }
        nav { display: flex; gap: 8px; flex-wrap: wrap; margin-bottom: 16px; }
        nav a, button { background: #38bdf8; color: #0f172a; text-decoration: none; padding: 7px 12px; border-radius: 6px; font-weight: bold; font-size: 13px; border: none; cursor: pointer; }
        .card { background: #1e293b; border: 1px solid #334155; border-radius: 8px; padding: 16px; margin-bottom: 16px; }
        form { display: inline-flex; gap: 6px; align-items: center; margin-right: 12px; }
        input { background: #0f172a; color: #f8fafc; border: 1px solid #334155; padding: 5px 8px; border-radius: 4px; width: 75px; }
        table { width: 100%; border-collapse: collapse; font-size: 13px; margin-top: 8px; }
        th, td { text-align: left; padding: 7px 8px; border-bottom: 1px solid #334155; }
        th { color: #94a3b8; }
        .fraud { color: #ef4444; font-weight: bold; }
        .kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 10px; }
        .kpi { background: #0f172a; border: 1px solid #334155; border-radius: 6px; padding: 10px; }
        .kpi small { color: #94a3b8; display: block; }
        .kpi strong { font-size: 18px; }
      </style>
    </head>
    <body>
      <div class="wrap">
        <header>
          <div>
            <h2 style="margin:0">Sistema Financeiro PaySim (SSR Puro)</h2>
            <small style="color:#94a3b8">Renderizado 100% no servidor sem JavaScript</small>
          </div>
          <span class="badge">Elixir / BEAM &bull; #{records_count} registros</span>
        </header>
        <nav>
          <a href="/">Estatísticas</a>
          <a href="/ui/transactions?offset=0&limit=20">Transações</a>
          <a href="/ui/by-category">Por Tipo</a>
          <a href="/ui/top?n=10">Top 10</a>
          <a href="/ui/report">Relatório Completo</a>
        </nav>
        <div class="card">
          <form action="/ui/transactions" method="get">
            Offset: <input type="number" name="offset" value="0" min="0">
            Limit: <input type="number" name="limit" value="20" min="1" max="200">
            <button type="submit">Consultar</button>
          </form>
          <form action="/ui/filter" method="get">
            Step início: <input type="number" name="start_step" value="1" min="1">
            Step fim: <input type="number" name="end_step" value="168" min="1">
            <button type="submit">Filtrar Horas</button>
          </form>
          <form action="/ui/top" method="get">
            Top N: <input type="number" name="n" value="10" min="1" max="100">
            <button type="submit">Maiores</button>
          </form>
        </div>
        #{body_html}
      </div>
    </body>
    </html>
    """
  end

  def render_stats(s) do
    """
    <div class="card">
      <h3>Estatísticas Gerais</h3>
      <div class="kpis">
        <div class="kpi"><small>Total de Registros</small><strong>#{s.total_count}</strong></div>
        <div class="kpi"><small>Volume Total</small><strong>R$ #{fmt(s.total_amount)}</strong></div>
        <div class="kpi"><small>Média por Transação</small><strong>R$ #{fmt(s.average_amount)}</strong></div>
        <div class="kpi"><small>Delta Médio Saldo Orig.</small><strong>R$ #{fmt(s.average_origin_balance_delta)}</strong></div>
        <div class="kpi"><small>Maior Transação</small><strong>R$ #{fmt(s.max_amount)}</strong></div>
        <div class="kpi"><small>Fraudes Detectadas</small><strong class="fraud">#{s.fraud_count}</strong></div>
      </div>
    </div>
    """
  end

  def render_transactions(title, txs) do
    rows =
      txs
      |> Enum.map(fn t ->
        fraud_cls = if t.is_fraud == 1, do: "fraud", else: ""
        fraud_txt = if t.is_fraud == 1, do: "SIM", else: "Não"

        "<tr><td>#{t.step}</td><td>#{t.type}</td><td>R$ #{fmt(t.amount)}</td><td>#{t.name_orig}</td><td>#{fmt(t.old_balance_org)}</td><td>#{fmt(t.new_balance_orig)}</td><td>#{t.name_dest}</td><td class=\"#{fraud_cls}\">#{fraud_txt}</td></tr>"
      end)
      |> Enum.join("")

    """
    <div class="card">
      <h3>#{title}</h3>
      <table>
        <thead><tr><th>Step (h)</th><th>Tipo</th><th>Valor</th><th>Origem</th><th>Saldo Ant.</th><th>Saldo Novo</th><th>Destino</th><th>Fraude</th></tr></thead>
        <tbody>#{rows}</tbody>
      </table>
    </div>
    """
  end

  def render_categories(cats) do
    rows =
      cats
      |> Enum.map(fn c ->
        "<tr><td>#{c.type}</td><td>#{c.count}</td><td>R$ #{fmt(c.total)}</td><td>R$ #{fmt(c.average)}</td><td class=\"#{if c.fraud_count > 0, do: "fraud", else: ""}\">#{c.fraud_count}</td></tr>"
      end)
      |> Enum.join("")

    """
    <div class="card">
      <h3>Agrupamento por Tipo de Operação</h3>
      <table>
        <thead><tr><th>Tipo</th><th>Quantidade</th><th>Total</th><th>Média</th><th>Fraudes</th></tr></thead>
        <tbody>#{rows}</tbody>
      </table>
    </div>
    """
  end

  def render_report(rep) do
    type_rows =
      rep.by_type
      |> Enum.map(fn t ->
        "<tr><td>#{t.type}</td><td>#{t.count}</td><td>R$ #{fmt(t.total)}</td></tr>"
      end)
      |> Enum.join("")

    """
    <div class="card">
      <h3>Relatório Financeiro Consolidado</h3>
      <div class="kpis">
        <div class="kpi"><small>Total</small><strong>#{rep.summary.total_count}</strong></div>
        <div class="kpi"><small>Volume</small><strong>R$ #{fmt(rep.summary.total_amount)}</strong></div>
        <div class="kpi"><small>Fraudes</small><strong class="fraud">#{rep.summary.fraud_count}</strong></div>
        <div class="kpi"><small>Dias Simulados</small><strong>#{length(rep.daily_totals)}</strong></div>
      </div>
      <h4>Por Tipo</h4>
      <table><thead><tr><th>Tipo</th><th>Qtde</th><th>Total</th></tr></thead><tbody>#{type_rows}</tbody></table>
    </div>
    #{render_transactions("Top 5 Maiores Transações", rep.top_5_transactions)}
    """
  end

  defp fmt(val) when is_float(val), do: :erlang.float_to_binary(val, decimals: 2)
  defp fmt(val), do: "#{val}"
end
