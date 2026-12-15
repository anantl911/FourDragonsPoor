#!/usr/bin/env bash
# Ornith-1.5-35B-A3B 256K BasinKV (Zellige llama.cpp) prefill test (needle, depth 228000).
# Usage: tests/ornith_256k_prefill.sh   (Ctrl+C stops server + frees VRAM/port)
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

MODEL="$PROJECT_ROOT/$MODEL_DIR/Ornith-1.5-35B-Q4_K_M.gguf"
SERVER="$(server_path)"
LOG="$STATE_DIR/tmp/4gbport/ornith-test-256k-server.log"
TOTAL=254614

if [[ ! -s "$MODEL" ]]; then
  echo "Ornith model not downloaded (missing $MODEL)."
  echo "Fetch it with: ./coordinator.sh --model ornith --setup-only"
  exit 0
fi
if [[ ! -x "$SERVER" ]]; then
  echo "Zellige llama-server not built ($SERVER)."
  echo "Build it with: ./coordinator.sh --model ornith --setup-only"
  exit 0
fi
if curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/health" 2>/dev/null; then
  echo "Port $PORT already answers -- stop the running server first."
  exit 0
fi

NEEDLE_PID=""; SERVER_PID=""; FWD_PID=""
cleanup() {
  trap - INT TERM
  printf '\nStopping test server...\n'
  kill_group "$NEEDLE_PID"
  kill_group "$SERVER_PID"
  cleanup_server
  sleep 1
  curl -s -m 2 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && echo "WARNING: port $PORT still bound" || echo "Port free, VRAM released."
  exit 130
}
trap cleanup INT TERM

echo "Ornith-1.5-35B-A3B Zellige BasinKV 256K prefill test (254,614 tokens, needle depth 228,000)"
echo "Ctrl+C stops the server and frees VRAM/port."
"$SERVER" \
  --model "$MODEL" --alias ornith-1.5-35b \
  --host "$HOST" --port "$PORT" --jinja \
  --reasoning-effort none --reasoning-budget 0 \
  --temp 0.7 --top-p 0.8 --top-k 20 --min-p 0.0 \
  --presence-penalty 1.5 --repeat-penalty 1.0 \
  -t 4 -tb 8 -c 262144 -b 2048 -ub 1024 -fa on -ctk f16 -ctv f16 -ngl 99 \
  -cmoe --moe-cache-mib 512 --moe-cache-cpu-share 0.85 \
  --load-mode none -np 1 \
  --oasiskv --oasiskv-index quest --oasiskv-alpha -1 \
  --oasiskv-kv-quant wht_int4 --oasiskv-resident 2048 --oasiskv-cap 8 \
  > "$LOG" 2>&1 &
SERVER_PID=$!
printf 'Starting server'
if ! wait_health "http://127.0.0.1:$PORT" 180; then
  printf '\nServer did not come up. Log: %s\n' "$LOG"
  kill -TERM "$SERVER_PID" 2>/dev/null || true
  exit 1
fi
printf ' ready.\n'

python3 "$PROJECT_ROOT/scripts/needle_test.py" --source "$PROJECT_ROOT/runtime/src/llama.cpp/docs/build.md" \
  --model ornith-1.5-35b --depths 228000 --gen 32 > /tmp/fourdragons-ornith-needle.out 2>&1 &
NEEDLE_PID=$!
start_forwarder "$NEEDLE_PID" ""
RC=""
while [[ -z "$RC" ]]; do
  render_progress "$LOG" "$TOTAL"
  sleep 2 &
  SLP=$!
  wait -n "$SLP" 2>/dev/null || true
  if kill -0 "$NEEDLE_PID" 2>/dev/null; then continue; fi
  if wait "$NEEDLE_PID" 2>/dev/null; then RC=0; else RC=$?; fi
done
printf '\n'
kill "$FWD_PID" 2>/dev/null || true
kill_group "$SERVER_PID"
cleanup_server
if (( RC == 0 )); then
  echo "PASS"
  grep -E 'needle|FOUND' /tmp/fourdragons-ornith-needle.out | head -2
else
  echo "FAIL (needle exit $RC)"
  tail -5 /tmp/fourdragons-ornith-needle.out
  tail -5 "$LOG"
fi
echo "Server stopped; port $PORT free."
