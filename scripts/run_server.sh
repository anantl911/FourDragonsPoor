#!/usr/bin/env bash
# Start the BasinKV server (llama-server with BasinKV's K/V-in-RAM extension): the long-context runtime.
# Settings come from config/config.env. Ctrl+C stops it. The server log goes to the terminal only.
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

MODEL_PATH="$(model_path)"
SERVER="$(server_path)"
[[ -s "$MODEL_PATH" ]] || fail "Model missing. Run ./scripts/setup.sh first."
[[ -x "$SERVER" ]] || fail "Runtime missing. Run ./scripts/setup.sh first."
warn "Experimental: on this machine the BasinKV server crashes intermittently while reading long prompts (see README.md)."

log "Starting $MODEL_ALIAS at ${HOST}:${PORT} with ${CTX_SIZE} context and ${THREADS} CPU threads."
info "VRAM expert cache: ${MOE_CACHE_MIB} MiB; BasinKV host KV: ${OASIS_KV_QUANT}; profiler: ${PROFILE_ENABLED}"
info "OpenAI-compatible API (tools per request, no API key): http://${HOST}:${PORT}/v1/chat/completions"
info "Raw runtime logs are sent to the terminal only. No verbose server log file is created."

# No API key: the --api-key flag is omitted entirely, so clients send no Authorization header.
unset LLAMA_API_KEY

SERVER_ARGS=(
  --model "$MODEL_PATH"
  --alias "$MODEL_ALIAS"
  --host "$HOST" --port "$PORT"
  # --jinja: use the GGUF chat template (OpenAI tools parsed by its Inkling tool-call grammar).
  # Client tools are per-request "tools"; this is not llama-server's server-side --tools (built-ins).
  --jinja --metrics
  --reasoning-effort "$REASONING_EFFORT"
  --reasoning-budget "$REASONING_BUDGET"
  --temp "$TEMPERATURE" --top-p "$TOP_P" --top-k "$TOP_K"
  # 4 threads beat 8 on this CPU for the expert work: with hyperthreads the two siblings contend and decode drops by a third.
  -t "$THREADS" -tb "$THREADS_BATCH"
  -c "$CTX_SIZE"
  # Prefill uploads every expert the batch routes to, once per batch: a larger micro-batch means fewer uploads per token.
  -b "$BATCH_SIZE" -ub "$UBATCH_SIZE"
  -fa on
  -ctk f16 -ctv f16                      # BasinKV requires an F16 K/V cache
  -ngl "$N_GPU_LAYERS"
  # Experts stay in host RAM; the ones used most are kept in the VRAM cache, and a share of the misses is computed
  # by the CPU instead of uploaded over the x4 PCIe link (see the comments in config.env).
  -cmoe --moe-cache-mib "$MOE_CACHE_MIB" --moe-cache-cpu-share "$MOE_CACHE_CPU_SHARE"
  --load-mode none                       # read the model into RAM: host experts are then pinned, and upload at full link speed
  -np 1
  --oasiskv
  --oasiskv-index "$OASIS_INDEX"
  --oasiskv-alpha "$OASIS_ALPHA"
  --oasiskv-kv-quant "$OASIS_KV_QUANT"
  --oasiskv-resident "$OASIS_RESIDENT"
  --oasiskv-cap "$OASIS_CAP"
)

"$SERVER" "${SERVER_ARGS[@]}" &
SERVER_PID=$!
PROFILER_PID=""

cleanup() {
  if kill -0 "$SERVER_PID" 2>/dev/null; then
    kill -TERM "$SERVER_PID" 2>/dev/null || true
  fi
  if [[ -n "$PROFILER_PID" ]]; then
    kill -TERM "$PROFILER_PID" 2>/dev/null || true
    wait "$PROFILER_PID" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

if [[ "$PROFILE_ENABLED" == "1" ]]; then
  python3 "$SCRIPT_DIR/runtime_profiler.py" \
    --root "$PROJECT_ROOT" --pid "$SERVER_PID" \
    --host "$HOST" --port "$PORT" \
    --interval "$PROFILE_INTERVAL_SEC" --flush "$PROFILE_FLUSH_SEC" \
    --model "$MODEL_ALIAS" --context "$CTX_SIZE" --threads "$THREADS" \
    --gpu-headroom-mib "$GPU_HEADROOM_MIB" \
    --moe-cache-mib "$MOE_CACHE_MIB" --moe-cpu-share "$MOE_CACHE_CPU_SHARE" \
    --basinkv-resident "$OASIS_RESIDENT" --basinkv-index "$OASIS_INDEX" &
  PROFILER_PID=$!
fi

set +e
wait "$SERVER_PID"
SERVER_STATUS=$?
set -e
if [[ -n "$PROFILER_PID" ]]; then
  kill -TERM "$PROFILER_PID" 2>/dev/null || true
  wait "$PROFILER_PID" 2>/dev/null || true
  PROFILER_PID=""
fi
trap - EXIT INT TERM
exit "$SERVER_STATUS"
