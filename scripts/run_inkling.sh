#!/usr/bin/env bash
# Start Swift Inkling 2 Mini (GSQ-RCO IQ3_S) on PolyStrata poly.12 in its proven
# dense q8_0 configuration: exact q8 KV, no BasinKV, no draft/MTP.
# Loopback only, no API key, OpenAI-compatible endpoint with tool calling per request
# (the serve layer parses Inkling tool markup; no engine flag needed).
#
# Measured on this 4 GB card:
#   63,021-token prompt: passed twice (~139 tok/s prefill, needle found)
#   75,632-token prompt: passed (~138 tok/s prefill, needle found) at --max-context 131072
#   99,846-token prompt: graceful upfront KvFull (0 tokens read, no Xid)
# The server cap is 131,072, but VRAM growth currently accepts up to the 75,632-token
# prompt; larger prompts may stop gracefully instead of faulting.
#
# Usage:
#   scripts/run_inkling.sh                         interactive menu (terminal only)
#   scripts/run_inkling.sh [--kv dense|basinkv] [--detach] [--vision] [--effort none|minimal|low|medium|high|xhigh|max]
#   scripts/run_inkling.sh [--stop | --status]
# --kv dense  (default) exact q8_0 KV, ctx cap 131072; VRAM grows with context (fails ~86K here).
# --kv basinkv         BasinKV int8 sparse offload, ctx cap 262144, flat VRAM (2x 252,629-token needle passes).
# --vision: CPU vision encoder (models/mmproj-Inkling-2-Mini-BF16.gguf + models/strata-vision), 0 extra VRAM.
#
# Thinking: this is the server-wide default for requests that name no level; per-request
# reasoning_effort always wins. Inkling levels are none|minimal|low|medium|high|xhigh|max
# (numeric 0..0.99 also works per request; max maps to xhigh/0.99 in the template).
# OpenCode: select "swift-inkling-2-mini-dense-q8" (provider inkling-local).
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
set +e +o pipefail

POLY_BIN="$PROJECT_ROOT/runtime/build/polystrata-poly12/strata-poly"
POLY_SRC="$PROJECT_ROOT/runtime/src/polystrata-poly12"
PY="$PROJECT_ROOT/runtime/strata/terminal/current/python/bin/python3.12"
MODEL="$PROJECT_ROOT/$MODEL_DIR/Swift-Inkling-2-GSQ-RCO-IQ3_S.gguf"
MMPROJ="$PROJECT_ROOT/$MODEL_DIR/mmproj-Inkling-2-Mini-BF16.gguf"
VISION_EXE="$PROJECT_ROOT/$MODEL_DIR/strata-vision"
TOKDIR="$STATE_DIR/tmp/4gbport/tokenizer-inkling12/tokenizer"
ALIAS="swift-inkling-2-mini-dense-q8"

DETACH=0; ACTION="start"; EFFORT=""; VISION=0; KVMODE="dense"
for a in "$@"; do
  case "$a" in
    dense|basinkv) KVMODE="$a" ;;
    --detach) DETACH=1 ;;
    --vision|--vision=cpu) VISION=1 ;;
    --stop)   ACTION="stop" ;;
    --status) ACTION="status" ;;
    --effort) ;;
    none|minimal|low|medium|high|xhigh|max)
      [[ -n "$EFFORT" ]] || EFFORT="$a" ;;
    *) fail "Unknown argument: $a (use dense|basinkv, --detach, --vision, --effort none|minimal|low|medium|high|xhigh|max, --stop, --status)" ;;
  esac
done
prev=""
for a in "$@"; do
  if [[ "$prev" == "--effort" ]]; then EFFORT="$a"; fi
  prev="$a"
done
case "$EFFORT" in
  ""|none|minimal|low|medium|high|xhigh|max) ;;
  *) fail "--effort must be none|minimal|low|medium|high|xhigh|max (got: $EFFORT)" ;;
esac

WORK="$STATE_DIR/tmp/4gbport/inkling-$KVMODE-q8"
PIDFILE="$WORK/serve.pid"
mkdir -p "$WORK/home"

stop_inkling() {
  local stopped=0 pid="" pf=""
  for pf in "$STATE_DIR/tmp/4gbport/inkling-dense-q8/serve.pid" "$STATE_DIR/tmp/4gbport/inkling-basinkv-q8/serve.pid"; do
    [[ -f "$pf" ]] || continue
    pid="$(cat "$pf")"
    kill -TERM "$pid" 2>/dev/null && stopped=1
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null
    rm -f "$pf"
  done
  local ep; ep="$(pgrep -x strata-poly | head -1)"
  if [[ -n "$ep" ]]; then kill -9 "$ep" 2>/dev/null && stopped=1; fi
  return $((1-stopped))
}
stop_on_signal() {
  trap - INT TERM
  info "Ctrl+C -- stopping Inkling..."
  stop_inkling || true
  exit 130
}
case "$ACTION" in
  stop)   stop_inkling && info "Inkling stopped." || info "No Inkling server was running (nothing stopped)."; exit 0 ;;
  status)
    code="$(curl -s -m 3 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health" || true)"
    if [[ "$code" == "200" ]]; then
      curl -s -m 3 "http://127.0.0.1:$PORT/health"; echo
      curl -s -m 3 "http://127.0.0.1:$PORT/v1/models" | python3 -c 'import sys,json; d=json.load(sys.stdin); print("models:", [m["id"] for m in d.get("data",[])])' 2>/dev/null || true
    else
      info "Nothing answering on port $PORT (health=$code)."
    fi
    exit 0 ;;
esac

# Interactive thinking selection when launched bare in a terminal.
if [[ $# -eq 0 && -t 0 && -t 1 ]]; then
  echo
  echo "  Swift Inkling 2 Mini — KV mode:"
  echo "    1) dense     exact q8_0 KV, ctx 131072 (VRAM grows with context; fails ~86K)"
  echo "    2) basinkv   BasinKV int8 sparse offload, ctx 262144, flat VRAM (proven 2x 252,629)"
  while true; do
    printf '  KV mode [1-2, default 1]: '
    read -r choice || { echo; exit 130; }
    case "$choice" in
      ""|1) KVMODE="dense"; break ;;
      2)    KVMODE="basinkv"; break ;;
      *)    echo "  Please enter 1 or 2." ;;
    esac
  done
  WORK="$STATE_DIR/tmp/4gbport/inkling-$KVMODE-q8"
  PIDFILE="$WORK/serve.pid"
  mkdir -p "$WORK/home"
  echo
  echo "  Swift Inkling 2 Mini ($KVMODE) — thinking default:"
  echo "    (per-request reasoning_effort in OpenCode always overrides this)"
  echo "    1) none     2) minimal  3) low (default)  4) medium"
  echo "    5) high     6) xhigh    7) max"
  while true; do
    printf '  Effort [1-7, default 3]: '
    read -r choice || { echo; exit 130; }
    case "$choice" in
      ""|3) EFFORT="low"; break ;;
      1)    EFFORT="none"; break ;;
      2)    EFFORT="minimal"; break ;;
      4)    EFFORT="medium"; break ;;
      5)    EFFORT="high"; break ;;
      6)    EFFORT="xhigh"; break ;;
      7)    EFFORT="max"; break ;;
      *)    echo "  Please enter 1-7." ;;
    esac
  done
  echo
  printf '  Enable vision (CPU encoder, 0 extra VRAM)? [y/N]: '
  read -r ans || { echo; exit 130; }
  case "$ans" in
    y|Y) VISION=1 ;;
    *)   VISION=0 ;;
  esac
  printf '  Stay attached to the server log? [Y/n]: '
  read -r ans || { echo; exit 130; }
  case "$ans" in
    n|N) DETACH=1 ;;
    *)   DETACH=0 ;;
  esac
  echo
fi
[[ -n "$EFFORT" ]] || EFFORT="low"

[[ -x "$POLY_BIN" ]] || fail "strata-poly binary missing ($POLY_BIN). Build PolyStrata poly.12 first."
[[ -d "$POLY_SRC/terminal/serve" ]] || fail "PolyStrata poly.12 source missing ($POLY_SRC)."
[[ -x "$PY" ]] || fail "Strata's bundled python missing ($PY) -- Strata must be installed for this launcher."
[[ -s "$MODEL" ]] || fail "Model missing: $MODEL"
if (( VISION )); then
  [[ -s "$MMPROJ" ]] || fail "Vision encoder missing: $MMPROJ (mmproj-Inkling-2-Mini-BF16.gguf, 641806176 bytes)"
  [[ -x "$VISION_EXE" ]] || fail "Vision helper missing/not executable: $VISION_EXE (build terminal/tools/vision target strata-vision)"
fi
if [[ ! -f "$TOKDIR/vocab.json" ]]; then
  info "Extracting the Inkling tokenizer from the GGUF (one-off)..."
  env HOME="$WORK/home" PYTHONPATH="$POLY_SRC/terminal" "$PY" "$POLY_SRC/terminal/tools/strata_tokenizer.py" \
    --gguf "$MODEL" --out "$STATE_DIR/tmp/4gbport/tokenizer-inkling12" >/dev/null \
    || fail "Tokenizer extraction failed."
fi
if curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/health"; then
  fail "Port $PORT already answers -- stop the other server first (scripts/run_inkling.sh --stop, or Ctrl+C its terminal)."
fi

if [[ "$KVMODE" == "basinkv" ]]; then
  CFG_SRC="$PROJECT_ROOT/config/inkling-basinkv-int8.json"; CTX_CAP=262144; KV_DESC="BasinKV int8 sparse offload"
else
  CFG_SRC="$PROJECT_ROOT/config/inkling-dense-q8.json"; CTX_CAP=131072; KV_DESC="dense q8_0 KV"
fi
RUNCFG="$WORK/runconfig-$KVMODE-q8.json"
mkdir -p "$STATE_DIR/tmp/4gbport/inkling-basinkv"
sed "s|__ROOT__|$PROJECT_ROOT|g" "$CFG_SRC" > "$RUNCFG"
sed -i "s/\"reasoning_effort\": \"low\"/\"reasoning_effort\": \"$EFFORT\"/" "$RUNCFG"
if (( VISION )); then
  python3 - "$RUNCFG" "$VISION_EXE" "$MMPROJ" "$MODEL" <<'PYEOF'
import json, sys
p, exe, mm, model = sys.argv[1:5]
cfg = json.load(open(p))
cfg["vision"] = {"exe": exe, "mmproj": mm, "model": model, "gpu": False,
                 "max_tokens": 1024, "threads": 4}
json.dump(cfg, open(p, "w"), indent=2)
PYEOF
fi

log "Starting Inkling ($ALIAS) at ${HOST}:${PORT}, $KV_DESC, ctx cap $CTX_CAP, thinking default $EFFORT, no draft, vision=$([[ $VISION -eq 1 ]] && echo cpu || echo no)."
info "OpenAI-compatible: http://${HOST}:${PORT}/v1/chat/completions (tools per request, no API key)"
info "Select model '$ALIAS' in OpenCode (provider inkling-local); thinking variants: none|minimal|low|medium|high|xhigh|max."
info "Logs: $WORK/engine-$KVMODE-q8.log (engine) and $WORK/serve-$KVMODE-q8.log (server)"
nohup env HOME="$WORK/home" PYTHONPATH="$POLY_SRC/terminal" "$PY" -m serve.server \
  --engine strata --config "$RUNCFG" \
  --host "$HOST" --port "$PORT" > "$WORK/serve-$KVMODE-q8.log" 2>&1 &
echo $! > "$PIDFILE"
trap stop_on_signal INT TERM

code=""
for ((i = 0; i < 180; i++)); do
  code="$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health" || true)"
  [[ "$code" == "200" ]] && break
  sleep 1
done
if [[ "$code" != "200" ]]; then
  stop_inkling || true
  fail "Inkling did not answer on port $PORT after ${i}s (partially-started server stopped). Server log: $WORK/serve-$KVMODE-q8.log"
fi
info "Inkling is serving as $ALIAS"
info "Stop:  $PROJECT_ROOT/scripts/run_inkling.sh --stop"
if [[ "$DETACH" == "1" ]]; then
  info "Detached (server keeps running in the background)."
  exit 0
fi
info "Following the server log (Ctrl+C stops log-following AND the server; or use --stop above)."
tail -F -n 20 "$WORK/serve-$KVMODE-q8.log" 2>/dev/null || true
