defmodule ApiElixir.TransactionStore do
  @default_path Path.expand(
                  "../../../dataset/archive/PS_20174392719_1491204439457_log.csv",
                  __DIR__
                )

  def dataset_path do
    System.get_env("DATASET_PATH") || @default_path
  end

  def load_from_env do
    count()
  end

  defp stream_transactions(path \\ dataset_path(), limit \\ :all) do
    s =
      path
      |> File.stream!([:read_ahead])
      |> Stream.drop(1)

    s = if limit == :all, do: s, else: Stream.take(s, limit)

    s
    |> Stream.map(&parse_line/1)
    |> Stream.reject(&is_nil/1)
  end

  def count(path \\ dataset_path()) do
    path
    |> File.stream!([:read_ahead])
    |> Stream.drop(1)
    |> Enum.count()
  end

  def list_paginated(offset, limit, path \\ dataset_path(), max_rows \\ :all) do
    stream_transactions(path, max_rows)
    |> Stream.drop(offset)
    |> Enum.take(limit)
  end

  def filter_by_step(start_step, end_step, path \\ dataset_path(), max_rows \\ :all) do
    stream_transactions(path, max_rows)
    |> Stream.filter(fn tx -> tx.step >= start_step and tx.step <= end_step end)
    |> Enum.reduce({0, 0.0, []}, fn tx, {cnt, tot, sample} ->
      sample2 = if cnt < 50, do: [tx | sample], else: sample
      {cnt + 1, tot + tx.amount, sample2}
    end)
    |> then(fn {cnt, tot, sample} ->
      %{count: cnt, total_amount: Float.round(tot, 2), sample: Enum.reverse(sample)}
    end)
  end

  def group_by_type(path \\ dataset_path(), max_rows \\ :all) do
    stream_transactions(path, max_rows)
    |> Enum.reduce(%{}, fn tx, acc ->
      Map.update(
        acc,
        tx.type,
        %{count: 1, total: tx.amount, fraud_count: tx.is_fraud},
        fn e ->
          %{
            count: e.count + 1,
            total: e.total + tx.amount,
            fraud_count: e.fraud_count + tx.is_fraud
          }
        end
      )
    end)
    |> Enum.map(fn {tp, %{count: c, total: t, fraud_count: fc}} ->
      %{
        type: tp,
        count: c,
        total: Float.round(t, 2),
        average: Float.round(t / c, 2),
        fraud_count: fc
      }
    end)
    |> Enum.sort_by(& &1.total, :desc)
  end

  def stats(path \\ dataset_path(), max_rows \\ :all) do
    {cnt, sum_amt, sum_delta, fraud_cnt, min_v, max_v} =
      stream_transactions(path, max_rows)
      |> Enum.reduce({0, 0.0, 0.0, 0, nil, nil}, fn tx, {c, s, d, fc, mn, mx} ->
        delta = tx.old_balance_org - tx.new_balance_orig
        mn2 = if mn == nil or tx.amount < mn, do: tx.amount, else: mn
        mx2 = if mx == nil or tx.amount > mx, do: tx.amount, else: mx
        {c + 1, s + tx.amount, d + delta, fc + tx.is_fraud, mn2, mx2}
      end)

    avg = if cnt > 0, do: sum_amt / cnt, else: 0.0
    avg_delta = if cnt > 0, do: sum_delta / cnt, else: 0.0

    %{
      total_count: cnt,
      total_amount: Float.round(sum_amt, 2),
      average_amount: Float.round(avg, 2),
      average_origin_balance_delta: Float.round(avg_delta, 2),
      fraud_count: fraud_cnt,
      min_amount: Float.round(min_v || 0.0, 2),
      max_amount: Float.round(max_v || 0.0, 2)
    }
  end

  def top_transactions(n, path \\ dataset_path(), max_rows \\ :all) do
    stream_transactions(path, max_rows)
    |> Enum.reduce([], fn tx, top ->
      if length(top) < n do
        Enum.sort_by([tx | top], & &1.amount, :desc)
      else
        min_top = List.last(top)

        if tx.amount > min_top.amount do
          [tx | top] |> Enum.sort_by(& &1.amount, :desc) |> Enum.take(n)
        else
          top
        end
      end
    end)
  end

  def financial_report(path \\ dataset_path(), max_rows \\ :all) do
    {cnt, sum_amt, fraud_cnt, by_type, by_day, top5} =
      stream_transactions(path, max_rows)
      |> Enum.reduce({0, 0.0, 0, %{}, %{}, []}, fn tx, {c, s, fc, types, days, top} ->
        types2 =
          Map.update(types, tx.type, %{count: 1, total: tx.amount}, fn e ->
            %{count: e.count + 1, total: e.total + tx.amount}
          end)

        day = div(tx.step - 1, 24) + 1
        days2 = Map.update(days, day, tx.amount, fn v -> v + tx.amount end)

        top2 =
          if length(top) < 5 do
            Enum.sort_by([tx | top], & &1.amount, :desc)
          else
            if tx.amount > List.last(top).amount do
              [tx | top] |> Enum.sort_by(& &1.amount, :desc) |> Enum.take(5)
            else
              top
            end
          end

        {c + 1, s + tx.amount, fc + tx.is_fraud, types2, days2, top2}
      end)

    types_list =
      by_type
      |> Enum.map(fn {k, %{count: c, total: t}} ->
        %{type: k, count: c, total: Float.round(t, 2)}
      end)
      |> Enum.sort_by(& &1.total, :desc)

    daily_list =
      by_day
      |> Enum.map(fn {d, t} -> %{day: d, total: Float.round(t, 2)} end)
      |> Enum.sort_by(& &1.day)

    %{
      summary: %{
        total_count: cnt,
        total_amount: Float.round(sum_amt, 2),
        fraud_count: fraud_cnt
      },
      by_type: types_list,
      daily_totals: daily_list,
      top_5_transactions: top5
    }
  end

  defp parse_line(line) do
    case String.split(String.trim_trailing(line), ",") do
      [step_s, type, amt_s, orig, old_org_s, new_org_s, dest, _old_dst, _new_dst, fraud_s | _] ->
        with {step, _} <- Integer.parse(step_s),
             {amount, _} <- Float.parse(amt_s),
             {old_org, _} <- Float.parse(old_org_s),
             {new_org, _} <- Float.parse(new_org_s),
             {is_fraud, _} <- Integer.parse(fraud_s) do
          %{
            step: step,
            type: type,
            amount: amount,
            name_orig: orig,
            old_balance_org: old_org,
            new_balance_orig: new_org,
            name_dest: dest,
            is_fraud: is_fraud
          }
        else
          _ -> nil
        end

      _ ->
        nil
    end
  end
end
