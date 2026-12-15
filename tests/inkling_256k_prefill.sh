#!/usr/bin/env bash
# Swift Inkling 2 Mini 256K BasinKV prefill test (needle, depth 200000).
# Usage: tests/inkling_256k_prefill.sh   (Ctrl+C stops server + frees VRAM/port)
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

MODEL="$PROJECT_ROOT/$MODEL_DIR/Swift-Inkling-2-GSQ-RCO-IQ3_S.gguf"
WORK="$STATE_DIR/tmp/4gbport/inkling-basinkv-q8"
CFG="$WORK/runconfig-basinkv-q8.json"
LOG="$WORK/serve-basinkv-q8.log"
TOTAL=252629

if [[ ! -s "$MODEL" ]]; then
  echo "Inkling model not downloaded (missing $MODEL)."
  echo "Fetch it with: ./coordinator.sh --model inkling --setup-only"
  exit 0
fi
if [[ ! -f "$PROJECT_ROOT/config/inkling-basinkv-int8.json" ]]; then
  echo "BasinKV config missing: config/inkling-basinkv-int8.json"
  exit 0
fi
if curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/health" 2>/dev/null; then
  echo "Port $PORT already answers -- stop the running server first."
  exit 0
fi

mkdir -p "$WORK/home" "$STATE_DIR/tmp/4gbport/inkling-basinkv"
sed "s|__ROOT__|$PROJECT_ROOT|g" "$PROJECT_ROOT/config/inkling-basinkv-int8.json" > "$CFG"
# Controlled test: no checkpoint reuse, so every pass re-prefills fully.
sed -i 's/"--prompt-cache", "6"/"--prompt-cache", "0"/' "$CFG"

NEEDLE_PID=""; SERVER_PID=""; FWD_PID=""
cleanup() {
  trap - INT TERM
  printf '\nStopping test server...\n'
  kill_group "$NEEDLE_PID"
  cleanup_server "$WORK/serve.pid"
  sleep 1
  curl -s -m 2 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && echo "WARNING: port $PORT still bound" || echo "Port free, VRAM released."
  exit 130
}
trap cleanup INT TERM

echo "Inkling 2 Mini BasinKV 256K prefill test (252,629 tokens, needle depth 200,000)"
echo "Ctrl+C stops the server and frees VRAM/port."
nohup env HOME="$WORK/home" \
  PYTHONPATH="$PROJECT_ROOT/runtime/src/polystrata-poly12/terminal" \
  "$PROJECT_ROOT/runtime/strata/terminal/current/python/bin/python3.12" -m serve.server \
  --engine strata --config "$CFG" --host "$HOST" --port "$PORT" > "$LOG" 2>&1 &
echo $! > "$WORK/serve.pid"
printf 'Starting server'
if ! wait_health "http://127.0.0.1:$PORT" 180; then
  printf '\nServer did not come up. Log: %s\n' "$LOG"
  cleanup_server "$WORK/serve.pid"; exit 1
fi
printf ' ready.\n'

python3 "$PROJECT_ROOT/scripts/needle_test.py" --source "$PROJECT_ROOT/runtime/src/llama.cpp/docs/build.md" \
  --model swift-inkling-2-mini-dense-q8 --depths 200000 --gen 16 > /tmp/fourdragons-inkling-needle.out 2>&1 &
NEEDLE_PID=$!
start_forwarder "$NEEDLE_PID" "$WORK/serve.pid"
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
cleanup_server "$WORK/serve.pid"
sleep 1
if (( RC == 0 )); then
  echo "PASS"
  grep -E 'needle|FOUND' /tmp/fourdragons-inkling-needle.out | head -2
else
  echo "FAIL (needle exit $RC)"
  tail -5 /tmp/fourdragons-inkling-needle.out
  grep -E 'reading the prompt|illegal|cuBLAS|no VRAM|done:' "$LOG" | tail -4
fi
echo "Server stopped; port $PORT free."
