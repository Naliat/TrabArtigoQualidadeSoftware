defmodule ApiElixir.Benchmark do
  alias ApiElixir.{HtmlView, TransactionStore}

  @rapl_path "/sys/class/powercap/intel-rapl:0/energy_uj"
  @tdp_watts 45.0
  @idle_watts 8.0

  def run(opts \\ []) do
    dataset_path = Keyword.get(opts, :dataset, TransactionStore.dataset_path())
    out_path = Keyword.get(opts, :output, Path.expand("../../monitor/results.txt", __DIR__))
    op_out_path = Keyword.get(opts, :op_output, Path.expand("../../monitor/results_ops.txt", __DIR__))
    concurrency = Keyword.get(opts, :concurrency, 6)
    total_requests = Keyword.get(opts, :requests, 12)
    reps = Keyword.get(opts, :reps, 3)
    num_cores = :erlang.system_info(:logical_processors_available)

    scales = [{"100k", 100_000}, {"1M", 1_000_000}, {"3M", 3_000_000}, {"6.36M", :all}]

    _ = execute_op(0, 100_000, dataset_path, 100_000)

    scale_lines =
      Enum.flat_map(scales, fn {label, max_rows} ->
        cnt_display = if max_rows == :all, do: 6_362_620, else: max_rows

        for rep <- 1..reps do
          IO.puts("[ELIXIR] escala=#{label} | rep=#{rep}/#{reps} | reqs=#{total_requests}")
          m = measure_batch(total_requests, concurrency, cnt_display, dataset_path, max_rows, num_cores)
          edp = m.energy_j * m.elapsed_s
          line = "elixir|#{label}|#{rep}|#{Float.round(m.elapsed_s, 4)}|#{Float.round(m.rps, 2)}|#{Float.round(m.cpu_pct, 2)}|#{Float.round(m.rss_mb, 2)}|#{Float.round(m.energy_j, 2)}|#{Float.round(edp, 2)}|#{m.source}"
          IO.puts("  -> #{line}")
          line
        end
      end)

    File.mkdir_p!(Path.dirname(out_path))
    File.write!(out_path, Enum.join(scale_lines, "\n") <> "\n")

    ops = [
      {"paginacao", 1},
      {"filtro_step", 2},
      {"por_tipo", 3},
      {"estatisticas", 0},
      {"top_10", 4},
      {"relatorio", 5}
    ]

    op_lines =
      Enum.map(ops, fn {op_name, op_idx} ->
        IO.puts("[ELIXIR] op=#{op_name} (6.36M)")
        m = measure_single_op(op_idx, 6_362_620, dataset_path, :all, num_cores)
        edp = m.energy_j * m.elapsed_s
        line = "elixir|#{op_name}|#{Float.round(m.elapsed_s, 4)}|#{Float.round(m.cpu_pct, 2)}|#{Float.round(m.rss_mb, 2)}|#{Float.round(m.energy_j, 2)}|#{Float.round(edp, 2)}"
        IO.puts("  -> #{line}")
        line
      end)

    File.write!(op_out_path, Enum.join(op_lines, "\n") <> "\n")
    IO.puts("[ELIXIR] Concluido: #{out_path} e #{op_out_path}")
  end

  defp measure_batch(total_requests, concurrency, cnt_display, path, max_rows, num_cores) do
    rapl_start = read_rapl_uj()
    cpu_start = read_proc_cpu_ticks()
    t_start = System.monotonic_time(:microsecond)
    chunk_size = div(total_requests, concurrency)
    rss_agent = start_rss_sampler()

    tasks =
      for w <- 0..(concurrency - 1) do
        Task.async(fn ->
          start_idx = w * chunk_size
          end_idx = if w == concurrency - 1, do: total_requests - 1, else: start_idx + chunk_size - 1

          for i <- start_idx..end_idx do
            html = execute_op(rem(i, 6), cnt_display, path, max_rows)
            byte_size(html)
          end
        end)
      end

    _ = Task.await_many(tasks, 600_000)
    finish_measure(t_start, cpu_start, rapl_start, rss_agent, total_requests, num_cores)
  end

  defp measure_single_op(op_idx, cnt_display, path, max_rows, num_cores) do
    rapl_start = read_rapl_uj()
    cpu_start = read_proc_cpu_ticks()
    t_start = System.monotonic_time(:microsecond)
    rss_agent = start_rss_sampler()
    html = execute_op(op_idx, cnt_display, path, max_rows)
    _ = byte_size(html)
    finish_measure(t_start, cpu_start, rapl_start, rss_agent, 1, num_cores)
  end

  defp finish_measure(t_start, cpu_start, rapl_start, rss_agent, total_requests, num_cores) do
    t_end = System.monotonic_time(:microsecond)
    cpu_end = read_proc_cpu_ticks()
    rapl_end = read_rapl_uj()
    peak_rss_mb = stop_rss_sampler(rss_agent)

    elapsed_s = max((t_end - t_start) / 1_000_000.0, 1.0e-6)
    cpu_time_s = max((cpu_end - cpu_start) / 100.0, 0.0)
    cpu_pct = (cpu_time_s / elapsed_s) * 100.0
    cpu_pct_norm = min(cpu_pct / num_cores, 100.0)

    {energy_j, source} =
      if rapl_start != nil and rapl_end != nil and rapl_end >= rapl_start do
        {(rapl_end - rapl_start) / 1_000_000.0, "rapl"}
      else
        power_w = @idle_watts + (@tdp_watts - @idle_watts) * (cpu_pct_norm / 100.0)
        {power_w * elapsed_s, "tdp_model"}
      end

    %{
      elapsed_s: elapsed_s,
      rps: total_requests / elapsed_s,
      cpu_pct: cpu_pct,
      rss_mb: peak_rss_mb,
      energy_j: energy_j,
      source: source
    }
  end

  defp execute_op(0, cnt, path, max_rows), do: HtmlView.layout("Estatísticas", cnt, HtmlView.render_stats(TransactionStore.stats(path, max_rows)))
  defp execute_op(1, cnt, path, max_rows), do: HtmlView.layout("Transações", cnt, HtmlView.render_transactions("Transações", TransactionStore.list_paginated(0, 20, path, max_rows)))
  defp execute_op(2, cnt, path, max_rows), do: HtmlView.layout("Filtro", cnt, HtmlView.render_transactions("Filtro", TransactionStore.filter_by_step(1, 168, path, max_rows).sample))
  defp execute_op(3, cnt, path, max_rows), do: HtmlView.layout("Por Tipo", cnt, HtmlView.render_categories(TransactionStore.group_by_type(path, max_rows)))
  defp execute_op(4, cnt, path, max_rows), do: HtmlView.layout("Top 10", cnt, HtmlView.render_transactions("Top 10", TransactionStore.top_transactions(10, path, max_rows)))
  defp execute_op(5, cnt, path, max_rows), do: HtmlView.layout("Relatório", cnt, HtmlView.render_report(TransactionStore.financial_report(path, max_rows)))

  defp read_rapl_uj do
    case File.read(@rapl_path) do
      {:ok, content} ->
        case Integer.parse(String.trim(content)) do
          {v, _} -> v
          :error -> nil
        end
      _ -> nil
    end
  end

  defp read_proc_cpu_ticks do
    case File.read("/proc/self/stat") do
      {:ok, content} ->
        parts = String.split(content)
        utime = Enum.at(parts, 13, "0") |> String.to_integer()
        stime = Enum.at(parts, 14, "0") |> String.to_integer()
        utime + stime
      _ -> 0
    end
  end

  defp read_proc_rss_mb do
    case File.read("/proc/self/status") do
      {:ok, content} ->
        content
        |> String.split("\n")
        |> Enum.find(fn l -> String.starts_with?(l, "VmRSS:") end)
        |> case do
          nil -> 0.0
          line -> line |> String.split() |> Enum.at(1, "0") |> String.to_integer() |> Kernel./(1024.0)
        end
      _ -> 0.0
    end
  end

  defp start_rss_sampler do
    {:ok, pid} = Agent.start_link(fn -> [read_proc_rss_mb()] end)
    spawn(fn -> sample_loop(pid) end)
    pid
  end

  defp sample_loop(pid) do
    if Process.alive?(pid) do
      Agent.update(pid, fn acc -> [read_proc_rss_mb() | acc] end)
      Process.sleep(30)
      sample_loop(pid)
    end
  end

  defp stop_rss_sampler(pid) do
    samples = Agent.get(pid, & &1)
    Agent.stop(pid)
    Enum.max(samples)
  end
end
