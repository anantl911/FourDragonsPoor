#!/usr/bin/env bash
# Start Ornith-1.5-35B-A3B (Q4_K_M) on the llama.cpp + Zellige BasinKV build: the long-context
# configuration proven on this machine (180,812-token prompt completed, needle found, no Xid).
# Loopback only, no API key, OpenAI-compatible endpoint with tool calling (--jinja templates).
#
# Usage: scripts/run_orinth.sh [off|low|medium|high|max]
#   Sets the server-wide thinking/sampling defaults; per-request OpenAI sampling fields and
#   reasoning_effort override them (see the ornith-1.5-35b variants in opencode.json).
#   off     direct answers: temp 0.7, top_p 0.8, presence_penalty 1.5 (Unsloth non-thinking profile)
#   low     temp 0.7, top_p 0.95, presence_penalty 1.5, reasoning budget 2048
#   medium  temp 0.6, top_p 0.95, presence_penalty 1.5, reasoning budget 4096 (precise coding)
#   high    temp 0.6, top_p 0.95, presence_penalty 1.5, reasoning budget 8192
#   max     temp 1.0, top_p 0.95, presence_penalty 1.5, reasoning budget 16384 (general thinking)
#   All modes: top_k 20, min_p 0.0, repeat_penalty 1.0 (presence penalty is the anti-loop lever;
#   Unsloth Qwen3.6 guide + AntiLoop study: presence_penalty=1.5 cut loop rates ~7x on the base model).
#
# Proven-stable settings (do not casually change): ctx 262144, --moe-cache-mib 512 (1536 makes the
# BasinKV prefill scratch OOM at ~57K), fresh server per huge session (a second long prompt on a
# warm server crashed at ~14K once). Stop with Ctrl+C.
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

MODE="${1:-off}"
case "$MODE" in
  off)    REASONING="none";   TEMP="0.7"; TOP_P="0.8";  BUDGET="0" ;;
  low)    REASONING="low";    TEMP="0.7"; TOP_P="0.95"; BUDGET="2048" ;;
  medium) REASONING="medium"; TEMP="0.6"; TOP_P="0.95"; BUDGET="4096" ;;
  high)   REASONING="high";   TEMP="0.6"; TOP_P="0.95"; BUDGET="8192" ;;
  max)    REASONING="max";    TEMP="1.0"; TOP_P="0.95"; BUDGET="16384" ;;
  *) fail "Unknown mode: $MODE (use off|low|medium|high|max)" ;;
esac

MODEL="$PROJECT_ROOT/$MODEL_DIR/Ornith-1.5-35B-Q4_K_M.gguf"
SERVER="$(server_path)"
ALIAS="ornith-1.5-35b"

[[ -s "$MODEL" ]] || fail "Model missing: $MODEL (download ornith-ai/Ornith-1.5-35B-A3B-GGUF Q4_K_M into models/)"
[[ -x "$SERVER" ]] || fail "llama-server missing. Run ./scripts/setup.sh first."
if curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/health"; then
  fail "Port $PORT already answers -- stop the other runtime first (Ctrl+C its terminal, or run_poly.sh --stop etc.)."
fi

# No API key anywhere: no --api-key flag, clients send no Authorization header.
unset LLAMA_API_KEY

log "Starting $ALIAS (Ornith-1.5-35B-A3B Q4_K_M) at ${HOST}:${PORT}, mode=$MODE, ctx 262144, BasinKV host KV (wht_int4)."
info "OpenAI-compatible: http://${HOST}:${PORT}/v1/chat/completions (tools per request, no API key)"
info "Fresh server per huge session; proven ceiling here: 180,812-token prompt."

exec "$SERVER" \
  --model "$MODEL" \
  --alias "$ALIAS" \
  --host "$HOST" --port "$PORT" \
  --jinja \
  --reasoning-effort "$REASONING" --reasoning-budget "$BUDGET" \
  --temp "$TEMP" --top-p "$TOP_P" --top-k 20 --min-p 0.0 \
  --presence-penalty 1.5 --repeat-penalty 1.0 \
  -t 4 -tb 8 \
  -c 262144 \
  -b 2048 -ub 1024 \
  -fa on \
  -ctk f16 -ctv f16 \
  -ngl 99 \
  -cmoe --moe-cache-mib 512 --moe-cache-cpu-share 0.85 \
  --load-mode none \
  -np 1 \
  --oasiskv \
  --oasiskv-index quest \
  --oasiskv-alpha -1 \
  --oasiskv-kv-quant wht_int4 \
  --oasiskv-resident 2048 \
  --oasiskv-cap 8
