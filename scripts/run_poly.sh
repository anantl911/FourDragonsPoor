#!/usr/bin/env bash
# Start the PolyStrata PR #435 strata-poly engine (built in runtime/build/polystrata-pr435/) with the
# configuration measured to work on this 4 GB card: dense --kv fp8 at 64K context, prompt checkpoints
# off. NOT --basinkv: that path faults/OOMs in long prefill here (see README "PolyStrata PR #435").
# Usage: scripts/run_poly.sh           start in the background (port must be free)
#        scripts/run_poly.sh --stop    stop it
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
set +e +o pipefail

POLY_BIN="$PROJECT_ROOT/runtime/build/polystrata-pr435/strata-poly"
POLY_SRC="$PROJECT_ROOT/runtime/src/polystrata-pr435"
PY="$PROJECT_ROOT/runtime/strata/terminal/current/python/bin/python3.12"
WORK="$STATE_DIR/tmp/polystrata-pr435"
PIDFILE="$WORK/serve.pid"
mkdir -p "$WORK/home"

stop_poly() {
  local pid=""
  if [[ -f "$PIDFILE" ]]; then
    pid="$(cat "$PIDFILE")"
    kill -TERM "$pid" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null
    rm -f "$PIDFILE"
  fi
  local ep
  ep="$(pgrep -x strata-poly | head -1)"
  [[ -n "$ep" ]] && kill -9 "$ep" 2>/dev/null
  true
}
stop_on_signal() {
  trap - INT TERM
  info "Ctrl+C -- stopping PolyStrata..."
  stop_poly
  exit 130
}

case "${1:-}" in
  --stop) stop_poly; info "PolyStrata stopped."; exit 0 ;;
esac

[[ -x "$POLY_BIN" ]] || fail "strata-poly binary missing ($POLY_BIN). Build it first (README: PolyStrata PR #435)."
[[ -d "$POLY_SRC/terminal/serve" ]] || fail "PolyStrata PR branch missing ($POLY_SRC)."
[[ -x "$PY" ]] || fail "Strata's bundled python missing ($PY) -- Strata must be installed for this launcher."
if curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/health"; then
  fail "Port $PORT already answers -- stop the other runtime first ($PROJECT_ROOT/scripts/run_strata.sh --stop or run_server.sh)."
fi
[[ -f "$WORK/tokenizer/tokenizer/vocab.json" ]] || fail "Tokenizer missing in $WORK/tokenizer -- extract it from the GGUF (README: PolyStrata PR #435)."

sed "s|__ROOT__|$PROJECT_ROOT|g" "$PROJECT_ROOT/config/polystrata-fp8.json" > "$WORK/runconfig-fp8-nocache.json"

log "Starting PolyStrata (PR #435 build): 64K context, fp8 KV, no draft, no prompt checkpoints, no --basinkv."
nohup env HOME="$WORK/home" PYTHONPATH="$POLY_SRC/terminal" "$PY" -m serve.server \
  --engine strata --config "$WORK/runconfig-fp8-nocache.json" \
  --host "$HOST" --port "$PORT" > "$WORK/serve.log" 2>&1 &
echo $! > "$PIDFILE"
trap stop_on_signal INT TERM

code=""
for ((i = 0; i < 120; i++)); do
  code="$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health" || true)"
  [[ "$code" == 200 ]] && break
  sleep 1
done
if [[ "$code" != 200 ]]; then
  stop_poly
  fail "PolyStrata did not answer on port $PORT (partially-started server stopped). Log: $WORK/serve.log"
fi
info "PolyStrata is serving $MODEL_FILE"
info "API:    http://127.0.0.1:$PORT/v1/chat/completions  (OpenAI-compatible, tools per request, no API key, model: $MODEL_ALIAS)"
info "Logs:   $WORK/engine-fp8-nocache.log"
info "Detached (server keeps running in the background). Stop: $PROJECT_ROOT/scripts/run_poly.sh --stop"
