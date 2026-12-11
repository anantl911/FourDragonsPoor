#!/usr/bin/env python3
"""Print a compact human-readable view of the most recent profiler result."""
import csv
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
PROFILE = ROOT / 'profiles' / 'latest.json'
HISTORY = ROOT / 'profiles' / 'history.csv'


def fmt(value, suffix=''):
    if value is None or value == '':
        return 'n/a'
    if isinstance(value, float):
        return f'{value:.1f}{suffix}'
    return f'{value}{suffix}'


def main():
    if not PROFILE.exists():
        print('No runtime profile yet. Start the server and stop it cleanly to create one.')
        return 0
    data = json.loads(PROFILE.read_text())
    cfg = data.get('configuration', {})
    metrics = data.get('llama_cpp_metrics_latest', {})
    summary = data.get('resource_summary', {})

    print('\nLatest runtime profile')
    print(f"  Status / duration : {data.get('status', 'unknown')} / {fmt(data.get('duration_seconds'), 's')}")
    print(f"  Model / context   : {cfg.get('model', 'n/a')} / {cfg.get('context_tokens', 'n/a')} tokens")
    print(f"  Threads / MoE LRU : {cfg.get('threads', 'n/a')} / {cfg.get('moe_cache_mib', 'n/a')} MiB")
    print(f"  Samples           : {data.get('samples', 0)}")

    prompt = metrics.get('prompt_tps')
    decode = metrics.get('decode_tps')
    print('\nThroughput (llama.cpp server metrics)')
    print(f"  Prompt            : {fmt(prompt, ' tok/s')}")
    print(f"  Decode            : {fmt(decode, ' tok/s')}")
    print(f"  Max context seen  : {fmt(metrics.get('max_context_tokens_seen'), ' tokens')}")
    if metrics.get('kv_cache_usage_ratio') is not None:
        print(f"  KV cache usage    : {fmt(metrics.get('kv_cache_usage_ratio') * 100, '%')}")

    def stat(key, label, suffix=''):
        item = summary.get(key, {})
        if not item:
            print(f'  {label:<18}: n/a')
        else:
            print(f"  {label:<18}: avg {fmt(item.get('avg'), suffix)}, peak {fmt(item.get('max'), suffix)}")

    print('\nResource use')
    stat('gpu_mem_used_mib', 'GPU memory used', ' MiB')
    free_item = summary.get('gpu_mem_free_mib', {})
    if free_item:
        min_free = free_item.get('min')
        target = cfg.get('gpu_headroom_target_mib', 200)
        verdict = 'meets target' if isinstance(min_free, (int, float)) and min_free >= target else 'below target'
        print(f"  {'VRAM free minimum':<18}: {fmt(min_free, ' MiB')} / {target} MiB target ({verdict})")
    else:
        print(f"  {'VRAM free minimum':<18}: n/a")
    stat('gpu_util_pct', 'GPU utilization', '%')
    stat('gpu_temp_c', 'GPU temperature', ' C')
    stat('ram_used_mib', 'Host RAM', ' MiB')
    stat('swap_used_mib', 'Swap', ' MiB')
    stat('process_rss_mib', 'Server RSS', ' MiB')
    stat('server_cpu_pct_of_machine', 'Server CPU share', '%')

    disk = data.get('disk_io', {})
    reads = disk.get('server_process_read_bytes_during_profile')
    writes = disk.get('server_process_write_bytes_during_profile')
    device = disk.get('project_filesystem_device_write_bytes_delta')
    print('\nStorage writes during profiled session')
    print(f"  llama-server read  : {fmt(round(reads / 1048576, 2) if isinstance(reads, (int, float)) else None, ' MiB')}")
    print(f"  llama-server write : {fmt(round(writes / 1048576, 2) if isinstance(writes, (int, float)) else None, ' MiB')}")
    print(f"  backing device     : {fmt(round(device / 1048576, 2) if isinstance(device, (int, float)) else None, ' MiB')} (system-wide)")
    print(f"  metrics endpoint   : {'available' if data.get('llama_cpp_metrics_available') else 'not available'}")

    if HISTORY.exists():
        with HISTORY.open(newline='') as fh:
            rows = list(csv.DictReader(fh))[-5:]
        if rows:
            print('\nRecent runs')
            for row in rows:
                print(f"  {row.get('started_at_utc', '')[:19]}  ctx={row.get('context_tokens', '')}  decode={row.get('decode_tps_avg') or 'n/a'} tok/s  GPU peak={row.get('gpu_mem_used_peak_mib') or 'n/a'} MiB")
    print()
    return 0


if __name__ == '__main__':
    sys.exit(main())
