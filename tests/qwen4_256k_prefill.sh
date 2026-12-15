#!/usr/bin/env bash
# Qwen4-35B-A3B 256K BasinKV prefill test (needle, depth 228000).
# Usage: tests/qwen4_256k_prefill.sh   (Ctrl+C stops server + frees VRAM/port)
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/../scripts/common.sh"
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

MODEL1="$PROJECT_ROOT/$MODEL_DIR/Qwen4-35B-A3B-GSQ-RCO-IQ3_S-00001-of-00002.gguf"
MODEL2="$PROJECT_ROOT/$MODEL_DIR/Qwen4-35B-A3B-ngram-Q8_0.gguf"
CFG="$PROJECT_ROOT/state/tmp/4gbport/qwen4-basinkv-pc0/runconfig.json"
LOG="$PROJECT_ROOT/state/tmp/4gbport/serve-qwen4-test-256k.log"
PIDFILE="/tmp/fourdragons-qwen4-test.pid"
TOTAL=254614

if [[ ! -s "$MODEL1" || ! -s "$MODEL2" ]]; then
  echo "Qwen4 model not downloaded (missing shard or n-gram table in models/)."
  echo "Fetch it with: ./coordinator.sh --model qwen4 --setup-only"
  exit 0
fi
if [[ ! -f "$CFG" ]]; then
  echo "Test config missing: $CFG (controlled pc0 config; recreate via coordinator basinkv run)."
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
  cleanup_server "$PIDFILE"
  sleep 1
  curl -s -m 2 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1 && echo "WARNING: port $PORT still bound" || echo "Port free, VRAM released."
  exit 130
}
trap cleanup INT TERM

echo "Qwen4-35B-A3B BasinKV 256K prefill test (254,614 tokens, needle depth 228,000)"
echo "Ctrl+C stops the server and frees VRAM/port."
nohup env HOME="$PROJECT_ROOT/state/tmp/4gbport/qwen4-basinkv-pc0/home" \
  PYTHONPATH="$PROJECT_ROOT/runtime/src/polystrata-poly12/terminal" \
  "$PROJECT_ROOT/runtime/strata/terminal/current/python/bin/python3.12" -m serve.server \
  --engine strata --config "$CFG" --host "$HOST" --port "$PORT" > "$LOG" 2>&1 &
echo $! > "$PIDFILE"
printf 'Starting server'
if ! wait_health "http://127.0.0.1:$PORT" 180; then
  printf '\nServer did not come up. Log: %s\n' "$LOG"
  cleanup_server "$PIDFILE"; exit 1
fi
printf ' ready.\n'

python3 "$PROJECT_ROOT/scripts/needle_test.py" --source "$PROJECT_ROOT/runtime/src/llama.cpp/docs/build.md" \
  --model qwen4-35b-a3b-basinkv --depths 228000 --gen 32 > /tmp/fourdragons-qwen4-needle.out 2>&1 &
NEEDLE_PID=$!
start_forwarder "$NEEDLE_PID" "$PIDFILE"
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
cleanup_server "$PIDFILE"
sleep 1
if (( RC == 0 )); then
  echo "PASS"
  grep -E 'needle|FOUND' /tmp/fourdragons-qwen4-needle.out | head -2
else
  echo "FAIL (needle exit $RC)"
  tail -5 /tmp/fourdragons-qwen4-needle.out
  grep -E 'reading the prompt|illegal|cuBLAS|done:' "$LOG" | tail -4
fi
echo "Server stopped; port $PORT free."
