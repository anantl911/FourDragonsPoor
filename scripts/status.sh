#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

log "Project status"
MODEL_PATH="$(model_path)"
SERVER="$(server_path)"
STRATA_BIN="$PROJECT_ROOT/runtime/strata/terminal/current/bin/strata"
if [[ -s "$MODEL_PATH" ]] && (( $(stat -c '%s' "$MODEL_PATH") >= 9000000000 )); then
  info "Model: ready ($(du -h "$MODEL_PATH" | cut -f1))"
else
  info "Model: missing or incomplete"
fi
if [[ -x "$STRATA_BIN" ]]; then
  info "Strata (prebuilt engine): installed, $(du -sh "$PROJECT_ROOT/runtime/strata" | cut -f1)"
  "$STRATA_BIN" launch --status 2>&1 | sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g' | grep -v -E '^\s*$' | head -4 | sed 's/^/         /' || true
else
  info "Strata: not installed"
fi
if [[ -x "$SERVER" ]]; then
  info "BasinKV runtime (llama-server): ready, built $(date -r "$SERVER" '+%Y-%m-%d %H:%M')"
  pgrep -x llama-server >/dev/null 2>&1 && info "         a llama-server process is running (pid $(pgrep -x llama-server | tr '\n' ' '))"
else
  info "BasinKV runtime: not built"
fi
if [[ -f "$STATE_DIR/runtime-manifest.json" ]]; then
  info "Build manifest: $STATE_DIR/runtime-manifest.json"
fi
if [[ -f "$PROFILE_DIR/latest.json" ]]; then
  info "Profiler: latest run available"
  python3 "$SCRIPT_DIR/profile_report.py"
else
  info "Profiler: no completed profile yet"
fi
info "Disk inside the project: $(du -sh "$PROJECT_ROOT" 2>/dev/null | cut -f1) total ($(df -h "$PROJECT_ROOT" | awk 'NR==2 {print $4}') free)"
if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi --query-gpu=name,memory.total,memory.used,memory.free,pcie.link.gen.current,pcie.link.width.current --format=csv,noheader 2>/dev/null | sed 's/^/GPU: /' || true
fi
# The model servers need many gigabytes; when they push other programs' idle pages into swap it shows here.
awk '/^SwapTotal/{t=$2} /^SwapFree/{f=$2} END{printf "Swap: %.0f MiB of %.0f MiB in use\n", (t-f)/1024, t/1024}' /proc/meminfo
awk '/^pswpout /{printf "Swap written since boot: %.0f MiB\n", $2*4/1024}' /proc/vmstat
