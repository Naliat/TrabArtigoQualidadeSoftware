#!/usr/bin/env python3
import argparse
import concurrent.futures
import csv
import json
import os
import signal
import subprocess
import time
import urllib.request
import urllib.error

BASE_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
DATASET_DIR = os.path.join(BASE_DIR, "dataset")
ELIXIR_DIR = os.path.join(BASE_DIR, "api_elixir")
HASKELL_DIR = os.path.join(BASE_DIR, "api-haskell")
MONITOR_DIR = os.path.dirname(os.path.abspath(__file__))

RAPL_PATH = "/sys/class/powercap/intel-rapl:0/energy_uj"
CPU_TDP_WATTS = 45.0  # Intel Core i5-12450HX base TDP
IDLE_WATTS = 8.0
NUM_CORES = os.cpu_count() or 12

ENDPOINTS = [
    "/transactions?limit=50&offset=0",
    "/transactions/filter?start_step=1&end_step=168",
    "/transactions/by-category",
    "/transactions/stats",
    "/transactions/top?n=10",
    "/reports/financial",
]


def read_rapl_uj():
    try:
        with open(RAPL_PATH, "r") as f:
            return int(f.read().strip())
    except (PermissionError, FileNotFoundError, OSError):
        return None


def read_proc_cpu_ticks(pid: int) -> int:
    try:
        with open(f"/proc/{pid}/stat", "r") as f:
            parts = f.read().split()
            return int(parts[13]) + int(parts[14])
    except (FileNotFoundError, ProcessLookupError, IndexError):
        return 0


def read_proc_rss_mb(pid: int) -> float:
    try:
        with open(f"/proc/{pid}/status", "r") as f:
            for line in f:
                if line.startswith("VmRSS:"):
                    kb = int(line.split()[1])
                    return kb / 1024.0
    except (FileNotFoundError, ProcessLookupError):
        pass
    return 0.0


def wait_for_health(port: int, proc, expected_records: int, timeout: float = 45.0) -> bool:
    url = f"http://127.0.0.1:{port}/health"
    deadline = time.time() + timeout
    while time.time() < deadline:
        if proc.poll() is not None:
            return False
        try:
            with urllib.request.urlopen(url, timeout=2.0) as resp:
                if resp.status == 200:
                    data = json.loads(resp.read().decode("utf-8"))
                    if data.get("records") == expected_records:
                        return True
        except Exception:
            time.sleep(0.25)
    return False


def fetch_endpoint(port: int, path: str) -> bool:
    url = f"http://127.0.0.1:{port}{path}"
    try:
        with urllib.request.urlopen(url, timeout=30.0) as resp:
            _ = resp.read()
            return resp.status == 200
    except Exception:
        return False


def start_server(lang: str, dataset_path: str, expected_records: int):
    env = os.environ.copy()
    env["DATASET_PATH"] = dataset_path
    if lang == "elixir":
        env["MIX_ENV"] = "prod"
        env["PORT"] = "4101"
        cmd = ["mix", "run", "--no-halt"]
        cwd = ELIXIR_DIR
        port = 4101
    elif lang == "haskell":
        env["PORT"] = "4100"
        cmd = [os.path.join(HASKELL_DIR, "servidor"), "+RTS", "-N"]
        cwd = HASKELL_DIR
        port = 4100
    else:
        raise ValueError(f"Unknown language: {lang}")

    proc = subprocess.Popen(
        cmd,
        cwd=cwd,
        env=env,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        preexec_fn=os.setsid,
    )
    if not wait_for_health(port, proc, expected_records, timeout=45.0):
        stop_server(proc)
        raise RuntimeError(f"Server {lang} failed to start on port {port}")
    return proc, port


def stop_server(proc):
    try:
        os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
        proc.wait(timeout=5)
    except Exception:
        try:
            os.killpg(os.getpgid(proc.pid), signal.SIGKILL)
        except Exception:
            pass


def run_benchmark_case(lang: str, vol_label: str, dataset_path: str, expected_records: int, total_requests: int, concurrency: int):
    print(f"[RUN] {lang.upper()} | volume={vol_label} | requests={total_requests} | concurrency={concurrency}")
    proc, port = start_server(lang, dataset_path, expected_records)
    try:
        for ep in ENDPOINTS:
            ok = fetch_endpoint(port, ep)
            if not ok:
                raise RuntimeError(f"Warmup failed on {lang} {ep}")

        clk_tck = os.sysconf(os.sysconf_names["SC_CLK_TCK"])
        rss_samples = []

        rapl_start = read_rapl_uj()
        cpu_start = read_proc_cpu_ticks(proc.pid)
        t_start = time.perf_counter()

        tasks = [ENDPOINTS[i % len(ENDPOINTS)] for i in range(total_requests)]
        success_count = 0

        with concurrent.futures.ThreadPoolExecutor(max_workers=concurrency) as executor:
            futures = [executor.submit(fetch_endpoint, port, ep) for ep in tasks]
            for idx, fut in enumerate(concurrent.futures.as_completed(futures)):
                if fut.result():
                    success_count += 1
                if idx % max(1, total_requests // 10) == 0:
                    rss_samples.append(read_proc_rss_mb(proc.pid))

        t_end = time.perf_counter()
        cpu_end = read_proc_cpu_ticks(proc.pid)
        rapl_end = read_rapl_uj()
        rss_samples.append(read_proc_rss_mb(proc.pid))

        elapsed_s = max(t_end - t_start, 1e-6)
        cpu_time_s = max((cpu_end - cpu_start) / clk_tck, 0.0)
        cpu_pct_total = (cpu_time_s / elapsed_s) * 100.0
        cpu_pct_norm = min(cpu_pct_total / NUM_CORES, 100.0)
        peak_rss_mb = max(rss_samples) if rss_samples else 0.0
        avg_rss_mb = sum(rss_samples) / len(rss_samples) if rss_samples else 0.0
        throughput_rps = success_count / elapsed_s

        if rapl_start is not None and rapl_end is not None and rapl_end >= rapl_start:
            energy_j = (rapl_end - rapl_start) / 1_000_000.0
            energy_source = "rapl"
        else:
            power_w = IDLE_WATTS + (CPU_TDP_WATTS - IDLE_WATTS) * (cpu_pct_norm / 100.0)
            energy_j = power_w * elapsed_s
            energy_source = "tdp_model"

        result = {
            "language": lang,
            "volume": vol_label,
            "requests": success_count,
            "elapsed_s": round(elapsed_s, 4),
            "throughput_rps": round(throughput_rps, 2),
            "cpu_pct_multicore": round(cpu_pct_total, 2),
            "cpu_pct_norm": round(cpu_pct_norm, 2),
            "peak_rss_mb": round(peak_rss_mb, 2),
            "avg_rss_mb": round(avg_rss_mb, 2),
            "energy_j": round(energy_j, 2),
            "energy_per_req_j": round(energy_j / max(success_count, 1), 4),
            "energy_source": energy_source,
        }
        print(f"  -> {result}")
        return result
    finally:
        stop_server(proc)
        time.sleep(0.5)


def generate_charts(results):
    import matplotlib.pyplot as plt
    import numpy as np

    volumes = ["10k", "100k", "500k"]
    x = np.arange(len(volumes))
    width = 0.35

    def vals(lang, metric):
        return [next(r[metric] for r in results if r["language"] == lang and r["volume"] == v) for v in volumes]

    plt.rcParams.update({"font.size": 9, "figure.dpi": 300})

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(6.8, 2.6))
    ax1.bar(x - width / 2, vals("elixir", "energy_j"), width, label="Elixir", color="#4e2a84")
    ax1.bar(x + width / 2, vals("haskell", "energy_j"), width, label="Haskell", color="#5e5086", hatch="//", edgecolor="white")
    ax1.set_title("Consumo Energético (J)")
    ax1.set_xticks(x)
    ax1.set_xticklabels(volumes)
    ax1.set_ylabel("Joules (J)")
    ax1.legend(frameon=False, fontsize=8)
    ax1.grid(axis="y", linestyle="--", alpha=0.4)

    ax2.bar(x - width / 2, vals("elixir", "throughput_rps"), width, label="Elixir", color="#4e2a84")
    ax2.bar(x + width / 2, vals("haskell", "throughput_rps"), width, label="Haskell", color="#5e5086", hatch="//", edgecolor="white")
    ax2.set_title("Vazão (req/s)")
    ax2.set_xticks(x)
    ax2.set_xticklabels(volumes)
    ax2.set_ylabel("Req / s")
    ax2.legend(frameon=False, fontsize=8)
    ax2.grid(axis="y", linestyle="--", alpha=0.4)

    plt.tight_layout()
    chart1_path = os.path.join(MONITOR_DIR, "fig_energy_throughput.pdf")
    plt.savefig(chart1_path, bbox_inches="tight")
    plt.close()

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(6.8, 2.6))
    ax1.bar(x - width / 2, vals("elixir", "cpu_pct_multicore"), width, label="Elixir", color="#2b7bba")
    ax1.bar(x + width / 2, vals("haskell", "cpu_pct_multicore"), width, label="Haskell", color="#d95f02")
    ax1.set_title("Uso de CPU Multi-core (%)")
    ax1.set_xticks(x)
    ax1.set_xticklabels(volumes)
    ax1.set_ylabel("CPU (%)")
    ax1.legend(frameon=False, fontsize=8)
    ax1.grid(axis="y", linestyle="--", alpha=0.4)

    ax2.bar(x - width / 2, vals("elixir", "peak_rss_mb"), width, label="Elixir", color="#2b7bba")
    ax2.bar(x + width / 2, vals("haskell", "peak_rss_mb"), width, label="Haskell", color="#d95f02")
    ax2.set_title("Pico de Memória RSS (MB)")
    ax2.set_xticks(x)
    ax2.set_xticklabels(volumes)
    ax2.set_ylabel("Memória (MB)")
    ax2.legend(frameon=False, fontsize=8)
    ax2.grid(axis="y", linestyle="--", alpha=0.4)

    plt.tight_layout()
    chart2_path = os.path.join(MONITOR_DIR, "fig_cpu_memory.pdf")
    plt.savefig(chart2_path, bbox_inches="tight")
    plt.close()
    print(f"Charts saved to {chart1_path} and {chart2_path}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--requests", type=int, default=60, help="Requests per volume per language")
    parser.add_argument("--concurrency", type=int, default=6, help="Concurrent worker threads")
    args = parser.parse_args()

    datasets = [
        ("10k", os.path.join(DATASET_DIR, "paysim_10k.csv"), 10_000),
        ("100k", os.path.join(DATASET_DIR, "paysim_100k.csv"), 100_000),
        ("500k", os.path.join(DATASET_DIR, "paysim_500k.csv"), 500_000),
    ]

    results = []
    for vol_label, ds_path, exp_cnt in datasets:
        for lang in ["elixir", "haskell"]:
            res = run_benchmark_case(lang, vol_label, ds_path, exp_cnt, args.requests, args.concurrency)
            results.append(res)

    csv_path = os.path.join(MONITOR_DIR, "results.csv")
    with open(csv_path, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(results[0].keys()))
        writer.writeheader()
        writer.writerows(results)

    json_path = os.path.join(MONITOR_DIR, "results.json")
    with open(json_path, "w", encoding="utf-8") as f:
        json.dump(results, f, indent=2)

    print(f"Results saved to {csv_path} and {json_path}")
    generate_charts(results)


if __name__ == "__main__":
    main()
