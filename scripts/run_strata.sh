#!/usr/bin/env bash
# Start (or restart) the Strata server for the configured model with this project's tuned settings,
# then wait until it answers. Settings come from config/config.env (the STRATA_* keys).
# Usage: scripts/run_strata.sh                 (re)start, then follow the inference logs in this window
#        scripts/run_strata.sh --detach        (re)start and return at once (for scripts/SSH)
#        scripts/run_strata.sh --status | --stop
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
set +e +o pipefail   # common.sh turns on errexit; here a failing status line must not abort the script

STRATA="$PROJECT_ROOT/scripts/strata.sh"
: "${STRATA_CONTEXT:=128k}" "${STRATA_EXPERT_VRAM_GB:=50}" "${STRATA_EXPERT_RAM_GB:=16}" "${STRATA_PARALLEL:=1}"
: "${STRATA_CONVERSATION_CACHE_GB:=0}" "${STRATA_DRAFT:=off}" "${STRATA_KV:=k8v4}"
: "${STRATA_DEC_PCIE_SHARE:=0.15}" "${STRATA_GGUF_CHUNK256:=0}"
: "${STRATA_INKLING_EFFORT:=low}"
# Server-wide thinking default for requests that name none (see config/config.env). Strata's run config
# accepts only none|low|medium|high as that default, so minimal/xhigh/max are mapped (with a warning) to
# the closest allowed level here; per-request reasoning_effort still accepts every level unchanged.
case "$STRATA_INKLING_EFFORT" in
  none|low|medium|high) STRATA_SERVER_EFFORT="$STRATA_INKLING_EFFORT" ;;
  minimal) warn "STRATA_INKLING_EFFORT=minimal cannot be Strata's server-wide default (only none|low|medium|high); using low server-wide. Per-request reasoning_effort=minimal still works."
           STRATA_SERVER_EFFORT="low" ;;
  xhigh|max) warn "STRATA_INKLING_EFFORT=$STRATA_INKLING_EFFORT cannot be Strata's server-wide default (only none|low|medium|high); using high server-wide. Per-request reasoning_effort=$STRATA_INKLING_EFFORT still works."
           STRATA_SERVER_EFFORT="high" ;;
  *) warn "STRATA_INKLING_EFFORT=$STRATA_INKLING_EFFORT is not an Inkling level (none|minimal|low|medium|high|xhigh|max); using low server-wide."
     STRATA_SERVER_EFFORT="low" ;;
esac
unset STRATA_API_KEY

stop_and_exit() {
  trap - INT TERM
  printf '\n  Ctrl+C -- stopping Strata...\n'
  "$STRATA" launch --stop >/dev/null 2>&1 || true
  local lp="${LAUNCH_PID:-}"
  if [[ -n "$lp" ]]; then kill "$lp" 2>/dev/null || true; fi
  exit 130
}

DETACH=0
case "${1:-}" in
  --stop)   exec "$STRATA" launch --stop ;;
  --status) exec "$STRATA" launch --status ;;
  --detach) DETACH=1 ;;
esac

args=(launch --restart --model-path "$(model_path)" --vision off --drafting off --draft "$STRATA_DRAFT"
      --context "$STRATA_CONTEXT" --kv "$STRATA_KV" --parallel "$STRATA_PARALLEL" --tune skip
      # No API key: --no-api-key (loopback only) so clients omit Authorization entirely.
      # Tool calling needs no flag: send OpenAI "tools" per request and Strata returns tool_calls.
      --access local --port "$PORT" --no-api-key --yes --no-tui
      # The Terminal's planner passes --vram-experts-gb 0.0 on a 4 GB card (every expert on the CPU, 7 t/s).
      # A high cap lets the engine size its own adaptive expert tier (12 t/s); the RAM cap has to exceed the
      # model's 8.4 GB of experts or the host arena is pageable instead of pinned.
      --set "vram-experts-gb=$STRATA_EXPERT_VRAM_GB" --set "ram-experts-gb=$STRATA_EXPERT_RAM_GB"
      --set "conversation_cache_gb=$STRATA_CONVERSATION_CACHE_GB"
      --set "reasoning-effort=$STRATA_SERVER_EFFORT"
      --set "STRATA_INK_DEC_PCIE_SHARE=$STRATA_DEC_PCIE_SHARE"
      --set "STRATA_INK_GGUF_CHUNK256=$STRATA_GGUF_CHUNK256")
for kv in "${STRATA_EXTRA_SET[@]:-}"; do [[ -n "$kv" ]] && args+=(--set "$kv"); done

log "Starting Strata: context $STRATA_CONTEXT, K/V $STRATA_KV, draft $STRATA_DRAFT, conversation cache ${STRATA_CONVERSATION_CACHE_GB} GB, thinking default $STRATA_SERVER_EFFORT, decode PCIe share $STRATA_DEC_PCIE_SHARE"
# `strata launch --no-tui` prints its progress and returns once serving; the runtime daemon owns the
# server after that. Stream the launcher's output live while polling health beside it, then (below)
# follow the server/engine logs in this window like run_server.sh follows llama-server's.
"$STRATA" "${args[@]}" 2>&1 | sed -u -E 's/\x1b\[[0-9;]*[A-Za-z]//g' | grep --line-buffered -v -E '^\s*$' &
LAUNCH_PID=$!
trap stop_and_exit INT TERM

code=""
for ((i = 0; i < 300; i++)); do
  if ! kill -0 "$LAUNCH_PID" 2>/dev/null; then
    break
  fi
  code="$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health" || true)"
  [[ "$code" == 200 ]] && break
  if (( i > 0 && i % 30 == 0 )); then
    info "Still loading... ($i s)"
  fi
  sleep 1
done
if [[ "$code" != 200 ]]; then
  "$STRATA" launch --stop >/dev/null 2>&1 || true
  fail "Strata did not answer on port $PORT after ${i} s. Engine log: $(ls -t "$STATE_DIR"/state/strata/launch/*.engine.log 2>/dev/null | head -1)"
fi
info "Strata is serving $MODEL_FILE"
info "API:    http://127.0.0.1:$PORT/v1/chat/completions  (OpenAI-compatible, tools per request, no API key)"
info "Stop:   $PROJECT_ROOT/scripts/run_strata.sh --stop"
if [[ "$DETACH" == "1" ]]; then
  info "Detached (model keeps running in the background)."
  exit 0
fi
# Follow the inference logs here (tok/s, thinking/answering/done, engine timing) until Ctrl+C.
# Ctrl+C stops log-following AND the model (--detach above is the keep-running mode).
SERVER_LOG="$(ls -t "$STATE_DIR"/state/strata/runtime/launch-*.server.log 2>/dev/null | head -1)"
ENGINE_LOG="$(ls -t "$STATE_DIR"/state/strata/launch/*.engine.log 2>/dev/null | head -1)"
info "Following logs (Ctrl+C stops log-following AND the model):"
[[ -n "$SERVER_LOG" ]] && info "  $SERVER_LOG"
[[ -n "$ENGINE_LOG" ]] && info "  $ENGINE_LOG"
trap stop_and_exit INT TERM
LOG_FILES=()
[[ -n "$SERVER_LOG" ]] && LOG_FILES+=("$SERVER_LOG")
[[ -n "$ENGINE_LOG" ]] && LOG_FILES+=("$ENGINE_LOG")
if (( ${#LOG_FILES[@]} )); then
  tail -F -n 30 "${LOG_FILES[@]}" 2>/dev/null || true
else
  info "No log files found to follow; model is serving."
  sleep infinity
fi
trap - INT TERM
stop_and_exit
