#!/usr/bin/env python3
"""Low-write profiler for llama.cpp + BasinKV. Uses only the Python standard library."""
from __future__ import annotations
import argparse
import csv
import datetime as dt
import json
import os
import pathlib
import re
import signal
import subprocess
import sys
import time
import urllib.error
import urllib.request
from collections import defaultdict

STOP = False

def stop_handler(_signum, _frame):
    global STOP
    STOP = True

signal.signal(signal.SIGTERM, stop_handler)
signal.signal(signal.SIGINT, stop_handler)


def read_cpu():
    try:
        fields = pathlib.Path('/proc/stat').read_text().splitlines()[0].split()[1:]
        values = [int(v) for v in fields]
        idle = values[3] + (values[4] if len(values) > 4 else 0)
        return sum(values), idle
    except (OSError, ValueError, IndexError):
        return None


def read_mem():
    result = {}
    try:
        for line in pathlib.Path('/proc/meminfo').read_text().splitlines():
            key, value = line.split(':', 1)
            result[key] = int(value.strip().split()[0]) * 1024
        total = result.get('MemTotal', 0)
        available = result.get('MemAvailable', result.get('MemFree', 0))
        swap_total = result.get('SwapTotal', 0)
        swap_free = result.get('SwapFree', 0)
        return {
            'ram_total_mib': total / 1048576,
            'ram_used_mib': max(0, total - available) / 1048576,
            'swap_total_mib': swap_total / 1048576,
            'swap_used_mib': max(0, swap_total - swap_free) / 1048576,
        }
    except (OSError, ValueError):
        return {}


def read_process(pid):
    result = {}
    try:
        stat = pathlib.Path(f'/proc/{pid}/stat').read_text()
        tail = stat[stat.rfind(')') + 2:].split()
        # tail[11] and tail[12] are utime/stime after removing pid and comm fields.
        ticks = int(tail[11]) + int(tail[12])
        result['cpu_ticks'] = ticks
    except (OSError, ValueError, IndexError):
        pass
    try:
        for line in pathlib.Path(f'/proc/{pid}/status').read_text().splitlines():
            if line.startswith('VmRSS:'):
                result['process_rss_mib'] = int(line.split()[1]) / 1024
                break
    except (OSError, ValueError, IndexError):
        pass
    try:
        io = {}
        for line in pathlib.Path(f'/proc/{pid}/io').read_text().splitlines():
            key, value = line.split(':', 1)
            io[key] = int(value.strip())
        result['process_read_bytes'] = io.get('read_bytes', 0)
        result['process_write_bytes'] = io.get('write_bytes', 0)
    except (OSError, ValueError):
        pass
    return result


def root_device_write_bytes(root):
    """System-wide bytes written to the block device backing the project filesystem."""
    try:
        st = os.stat(root)
        dev = f'{os.major(st.st_dev)}:{os.minor(st.st_dev)}'
        values = pathlib.Path(f'/sys/dev/block/{dev}/stat').read_text().split()
        # Linux block stat field 7 is sectors written; sectors are 512 bytes.
        return int(values[6]) * 512
    except (OSError, ValueError, IndexError):
        return None


def read_gpu():
    query = 'name,memory.total,memory.used,memory.free,utilization.gpu,utilization.memory,temperature.gpu,power.draw,pcie.link.gen.current,pcie.link.width.current'
    try:
        raw = subprocess.check_output(
            ['nvidia-smi', f'--query-gpu={query}', '--format=csv,noheader,nounits'],
            text=True, stderr=subprocess.DEVNULL, timeout=4
        ).strip().splitlines()[0]
        cols = [x.strip() for x in raw.split(',')]
        keys = ['gpu_name','gpu_mem_total_mib','gpu_mem_used_mib','gpu_mem_free_mib',
                'gpu_util_pct','gpu_mem_util_pct','gpu_temp_c','gpu_power_w','pcie_gen','pcie_width']
        out = {}
        for key, value in zip(keys, cols):
            if key == 'gpu_name':
                out[key] = value
            elif value not in ('[N/A]', 'N/A', ''):
                try:
                    out[key] = float(value)
                except ValueError:
                    pass
        return out
    except (OSError, subprocess.SubprocessError, IndexError):
        return {}


def read_metrics(host, port, api_key):
    url = f'http://{host}:{port}/metrics'
    req = urllib.request.Request(url)
    if api_key:
        req.add_header('Authorization', f'Bearer {api_key}')
    try:
        with urllib.request.urlopen(req, timeout=3) as response:
            text = response.read(256 * 1024).decode('utf-8', 'replace')
    except (OSError, urllib.error.URLError, TimeoutError):
        return {}
    wanted = {
        'llamacpp:prompt_tokens_seconds': 'prompt_tps',
        'llamacpp:predicted_tokens_seconds': 'decode_tps',
        'llamacpp:prompt_tokens_total': 'prompt_tokens_total',
        'llamacpp:tokens_predicted_total': 'generated_tokens_total',
        'llamacpp:n_tokens_max': 'max_context_tokens_seen',
        'llamacpp:kv_cache_tokens': 'kv_cache_tokens',
        'llamacpp:kv_cache_usage_ratio': 'kv_cache_usage_ratio',
        'llamacpp:requests_processing': 'requests_processing',
        'llamacpp:requests_deferred': 'requests_deferred',
    }
    found = {}
    for line in text.splitlines():
        if not line or line.startswith('#'):
            continue
        parts = line.split()
        if len(parts) < 2:
            continue
        name = re.sub(r'\{.*\}$', '', parts[0])
        alias = wanted.get(name)
        if alias:
            try:
                found[alias] = float(parts[-1])
            except ValueError:
                continue
    return found


class Stats:
    def __init__(self):
        self.values = defaultdict(list)
    def add(self, record):
        for key, value in record.items():
            if isinstance(value, (int, float)) and not isinstance(value, bool):
                self.values[key].append(float(value))
    def summary(self):
        return {
            key: {'min': round(min(vals), 3), 'avg': round(sum(vals)/len(vals), 3), 'max': round(max(vals), 3)}
            for key, vals in self.values.items() if vals
        }


def atomic_json(path, data):
    path = pathlib.Path(path)
    temp = path.with_suffix(path.suffix + '.tmp')
    temp.write_text(json.dumps(data, indent=2, sort_keys=True) + '\n')
    os.replace(temp, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--root', required=True)
    ap.add_argument('--pid', type=int, required=True)
    ap.add_argument('--host', default='127.0.0.1')
    ap.add_argument('--port', type=int, default=8080)
    ap.add_argument('--api-key', default='')
    ap.add_argument('--interval', type=int, default=15)
    ap.add_argument('--flush', type=int, default=300)
    ap.add_argument('--model', default='')
    ap.add_argument('--context', type=int, default=0)
    ap.add_argument('--threads', type=int, default=8)
    ap.add_argument('--gpu-headroom-mib', type=int, default=200)
    ap.add_argument('--moe-cache-mib', type=int, default=0)
    ap.add_argument('--moe-cpu-share', type=float, default=0.0)
    ap.add_argument('--basinkv-resident', type=int, default=0)
    ap.add_argument('--basinkv-index', default='')
    args = ap.parse_args()

    root = pathlib.Path(args.root).resolve()
    profiles = root / 'profiles'
    profiles.mkdir(parents=True, exist_ok=True)
    started = dt.datetime.now(dt.timezone.utc)
    start_mono = time.monotonic()
    cpu_prev, proc_prev = read_cpu(), read_process(args.pid)
    root_io_prev = root_device_write_bytes(root)
    process_write_start = proc_prev.get('process_write_bytes', 0)
    process_read_start = proc_prev.get('process_read_bytes', 0)
    stats = Stats()
    latest_metrics = {}
    latest_gpu = {}
    sample_count = 0
    last_flush = time.monotonic()
    last_metrics_poll = 0.0
    last_gpu_poll = 0.0
    metrics_available = False

    print(f'[profiler] Sampling every {args.interval}s; compact profile writes every {args.flush}s.', flush=True)

    def persist(final=False):
        current_proc = read_process(args.pid) or proc_prev
        device_write_delta = None
        if root_io_prev is not None:
            root_now = root_device_write_bytes(root)
            if root_now is not None:
                device_write_delta = root_now - root_io_prev
        process_write_delta = None
        if current_proc.get('process_write_bytes') is not None:
            process_write_delta = max(0, current_proc['process_write_bytes'] - process_write_start)
        process_read_delta = None
        if current_proc.get('process_read_bytes') is not None:
            process_read_delta = max(0, current_proc['process_read_bytes'] - process_read_start)
        run = {
            'schema_version': 1,
            'status': 'final' if final else 'running',
            'started_at_utc': started.isoformat(),
            'updated_at_utc': dt.datetime.now(dt.timezone.utc).isoformat(),
            'duration_seconds': round(time.monotonic() - start_mono, 1),
            'samples': sample_count,
            'configuration': {
                'model': args.model,
                'context_tokens': args.context,
                'threads': args.threads,
                'gpu_headroom_target_mib': args.gpu_headroom_mib,
                'moe_cache_mib': args.moe_cache_mib,
                'moe_cpu_share': args.moe_cpu_share,
                'basinkv_resident_tokens': args.basinkv_resident,
                'basinkv_index': args.basinkv_index,
            },
            'llama_cpp_metrics_available': metrics_available,
            'llama_cpp_metrics_latest': latest_metrics,
            'resource_summary': stats.summary(),
            'disk_io': {
                'server_process_read_bytes_during_profile': process_read_delta,
                'server_process_write_bytes_during_profile': process_write_delta,
                'project_filesystem_device_write_bytes_delta': device_write_delta,
                'note': 'Device write delta includes all processes using the same block device; server process write bytes are process-attributed.'
            },
            'interpretation_notes': [
                'Samples are summarized in memory; no per-sample log is written.',
                'Disk counters are read from procfs/sysfs and do not themselves write to disk.',
                'llama.cpp throughput values are cumulative server metrics, not per-request latency.'
            ]
        }
        atomic_json(profiles / 'latest.json', run)
        if final:
            history = profiles / 'history.csv'
            row = {
                'started_at_utc': started.isoformat(), 'model': args.model,
                'context_tokens': args.context, 'threads': args.threads,
                'moe_cache_mib': args.moe_cache_mib,
                'duration_seconds': round(time.monotonic() - start_mono, 1),
                'prompt_tps_avg': round(sum(stats.values.get('prompt_tps', [])) / len(stats.values.get('prompt_tps', [])), 3) if stats.values.get('prompt_tps') else '',
                'decode_tps_avg': round(sum(stats.values.get('decode_tps', [])) / len(stats.values.get('decode_tps', [])), 3) if stats.values.get('decode_tps') else '',
                'gpu_mem_used_peak_mib': round(max(stats.values.get('gpu_mem_used_mib', [0]) or [0]), 1),
                'ram_used_peak_mib': round(max(stats.values.get('ram_used_mib', [0]) or [0]), 1),
                'server_read_bytes_during_profile': process_read_delta if process_read_delta is not None else '',
                'server_write_bytes_during_profile': process_write_delta if process_write_delta is not None else '',
            }
            exists = history.exists()
            with history.open('a', newline='') as fh:
                writer = csv.DictWriter(fh, fieldnames=list(row))
                if not exists:
                    writer.writeheader()
                writer.writerow(row)

    while not STOP:
        now = time.monotonic()
        record = {}
        cpu_now = read_cpu()
        proc_now = read_process(args.pid)
        if cpu_prev and cpu_now:
            total_delta = cpu_now[0] - cpu_prev[0]
            idle_delta = cpu_now[1] - cpu_prev[1]
            if total_delta > 0:
                record['host_cpu_util_pct'] = max(0.0, 100.0 * (total_delta - idle_delta) / total_delta)
        if proc_prev.get('cpu_ticks') is not None and proc_now.get('cpu_ticks') is not None and cpu_prev and cpu_now:
            total_delta = cpu_now[0] - cpu_prev[0]
            proc_delta = proc_now['cpu_ticks'] - proc_prev['cpu_ticks']
            if total_delta > 0:
                record['server_cpu_pct_of_machine'] = max(0.0, 100.0 * proc_delta / total_delta)
        record.update(read_mem())
        for key in ('process_rss_mib',):
            if key in proc_now:
                record[key] = proc_now[key]
        if now - last_gpu_poll >= min(args.interval, 15):
            latest_gpu = read_gpu()
            last_gpu_poll = now
        record.update({k: v for k, v in latest_gpu.items() if isinstance(v, (int, float))})
        if now - last_metrics_poll >= max(args.interval, 10):
            latest_metrics = read_metrics(args.host, args.port, args.api_key)
            metrics_available = metrics_available or bool(latest_metrics)
            last_metrics_poll = now
        record.update(latest_metrics)
        stats.add(record)
        sample_count += 1
        cpu_prev, proc_prev = cpu_now, proc_now

        if now - last_flush >= max(args.flush, 60):
            persist(final=False)
            last_flush = now
        if not pathlib.Path(f'/proc/{args.pid}').exists():
            break
        # Sleep in short increments so TERM/INT can trigger a clean final profile.
        until = time.monotonic() + max(1, args.interval)
        while not STOP and time.monotonic() < until:
            time.sleep(min(0.5, until - time.monotonic()))

    persist(final=True)
    duration = time.monotonic() - start_mono
    print(f'[profiler] Saved {sample_count} samples ({duration/60:.1f} min) to profiles/latest.json.', flush=True)


if __name__ == '__main__':
    main()
