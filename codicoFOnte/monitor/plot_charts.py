#!/usr/bin/env python3
import os
import statistics
import matplotlib.pyplot as plt
import numpy as np

MONITOR_DIR = os.path.dirname(os.path.abspath(__file__))
RESULTS_TXT = os.path.join(MONITOR_DIR, "results.txt")
RESULTS_OPS_TXT = os.path.join(MONITOR_DIR, "results_ops.txt")


def load_scale_results(path: str):
    rows = []
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            parts = line.strip().split("|")
            if len(parts) < 10:
                continue
            rows.append({
                "language": parts[0],
                "scale": parts[1],
                "rep": int(parts[2]),
                "elapsed_s": float(parts[3]),
                "rps": float(parts[4]),
                "cpu_pct": float(parts[5]),
                "rss_mb": float(parts[6]),
                "energy_j": float(parts[7]),
                "edp": float(parts[8]),
            })
    return rows


def load_op_results(path: str):
    rows = []
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            parts = line.strip().split("|")
            if len(parts) < 7:
                continue
            rows.append({
                "language": parts[0],
                "op": parts[1],
                "elapsed_s": float(parts[2]),
                "cpu_pct": float(parts[3]),
                "rss_mb": float(parts[4]),
                "energy_j": float(parts[5]),
                "edp": float(parts[6]),
            })
    return rows


def agg(rows, lang, scale, metric):
    vals = [r[metric] for r in rows if r["language"] == lang and r["scale"] == scale]
    mean = statistics.mean(vals)
    std = statistics.stdev(vals) if len(vals) > 1 else 0.0
    return mean, std


def main():
    rows = load_scale_results(RESULTS_TXT)
    scales = ["100k", "1M", "3M", "6.36M"]
    x = np.arange(len(scales))
    width = 0.35

    plt.rcParams.update({"font.size": 8.5, "figure.dpi": 300})

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(6.8, 2.5))
    for ax, metric, title, ylabel in [
        (ax1, "energy_j", "Consumo Energético (J)", "Joules (J)"),
        (ax2, "rps", "Vazão (req/s)", "Req / s"),
    ]:
        e_m, e_s = zip(*[agg(rows, "elixir", s, metric) for s in scales])
        h_m, h_s = zip(*[agg(rows, "haskell", s, metric) for s in scales])
        ax.bar(x - width / 2, e_m, width, yerr=e_s, capsize=3, label="Elixir", color="#4e2a84")
        ax.bar(x + width / 2, h_m, width, yerr=h_s, capsize=3, label="Haskell", color="#5e5086", hatch="//", edgecolor="white")
        ax.set_title(title)
        ax.set_xticks(x)
        ax.set_xticklabels(scales)
        ax.set_ylabel(ylabel)
        ax.legend(frameon=False, fontsize=8)
        ax.grid(axis="y", linestyle="--", alpha=0.4)

    plt.tight_layout()
    plt.savefig(os.path.join(MONITOR_DIR, "fig_energy_throughput.pdf"), bbox_inches="tight")
    plt.close()

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(6.8, 2.5))
    for ax, metric, title, ylabel in [
        (ax1, "cpu_pct", "Uso de CPU Multi-core (%)", "CPU (%)"),
        (ax2, "rss_mb", "Pico de Memória RSS (MB)", "Memória (MB)"),
    ]:
        e_m, e_s = zip(*[agg(rows, "elixir", s, metric) for s in scales])
        h_m, h_s = zip(*[agg(rows, "haskell", s, metric) for s in scales])
        ax.bar(x - width / 2, e_m, width, yerr=e_s, capsize=3, label="Elixir", color="#2b7bba")
        ax.bar(x + width / 2, h_m, width, yerr=h_s, capsize=3, label="Haskell", color="#d95f02")
        ax.set_title(title)
        ax.set_xticks(x)
        ax.set_xticklabels(scales)
        ax.set_ylabel(ylabel)
        ax.legend(frameon=False, fontsize=8)
        ax.grid(axis="y", linestyle="--", alpha=0.4)

    plt.tight_layout()
    plt.savefig(os.path.join(MONITOR_DIR, "fig_cpu_memory.pdf"), bbox_inches="tight")
    plt.close()

    if os.path.exists(RESULTS_OPS_TXT):
        ops_rows = load_op_results(RESULTS_OPS_TXT)
        ops = ["paginacao", "filtro_step", "por_tipo", "estatisticas", "top_10", "relatorio"]
        op_labels = ["Pagin.", "Filtro", "Tipo", "Stats", "Top 10", "Relat."]
        xo = np.arange(len(ops))
        fig, ax = plt.subplots(figsize=(6.8, 2.4))
        e_vals = [next(r["energy_j"] for r in ops_rows if r["language"] == "elixir" and r["op"] == o) for o in ops]
        h_vals = [next(r["energy_j"] for r in ops_rows if r["language"] == "haskell" and r["op"] == o) for o in ops]
        ax.bar(xo - width / 2, e_vals, width, label="Elixir", color="#4e2a84")
        ax.bar(xo + width / 2, h_vals, width, label="Haskell", color="#d95f02")
        ax.set_title("Energia por Operação no Dataset Completo (6,36M registros)")
        ax.set_xticks(xo)
        ax.set_xticklabels(op_labels)
        ax.set_ylabel("Joules (J)")
        ax.legend(frameon=False, fontsize=8)
        ax.grid(axis="y", linestyle="--", alpha=0.4)
        plt.tight_layout()
        plt.savefig(os.path.join(MONITOR_DIR, "fig_ops.pdf"), bbox_inches="tight")
        plt.close()

    print("Gráficos gerados com sucesso!")


if __name__ == "__main__":
    main()
