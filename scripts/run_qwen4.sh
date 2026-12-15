#!/usr/bin/env bash
# Start Qwen4-35B-A3B (ISTA GSQ-RCO IQ3_S + Q8_0 n-gram shard) on PolyStrata poly.12.
# Loopback only, no API key, OpenAI-compatible endpoint with tool calling per request
# (the serve layer parses Qwen4 <tool_call> markup; no engine flag needed).
# The engram table is read straight from the SSD (--ple-direct, ~100 MB row cache);
# it is never loaded into RAM.
#
# Usage:
#   scripts/run_qwen4.sh                         interactive menu (terminal only)
#   scripts/run_qwen4.sh [safe|basinkv|basinkv-vision] [--detach] [--effort off|low|high|xhigh]
#                         [--ple direct|mmap] [--mem-high SIZE]   (default: --ple direct, no cap = current behavior)
#   scripts/run_qwen4.sh [--stop | --status]
#
# Modes (the two selectable KV paths measured on this 4 GB card):
#   safe     (default) exact dense q8_0 KV with --kv-resident 8192: a fixed 8,192-cell ring
#            in VRAM, the rest of the history in pinned host RAM. Zero illegal accesses in all
#            runs so far (73,250 @ 94 tok/s, 146,521 @ 86 tok/s prefill). Context cap 262,144;
#            RAM is not the limit (~2.9 GB pinned KV at the cap, ~17 GB total RSS).
#   basinkv  BasinKV sparse offload, int8 host tier (q8-class cold KV): FP16 hot slab
#            (2,048 tok/layer) + Quest index, cap 8. Much faster prefill (~198 tok/s at
#            254,614 tokens) and proven to the full 262,144 cap, but this is the path with
#            the intermittent illegal-access faults under investigation (#573).
#   basinkv-vision  basinkv + images, CPU vision encoder (models/mmproj-BF16.gguf +
#            models/strata-vision helper): 0 MiB extra VRAM, experts never evicted;
#            images encode on CPU (~seconds each, cached on repeats). Same server
#            and model alias as basinkv; /health reports images:true.
#
# Thinking: the server default is "high" (Qwen4's own default); per-request
# reasoning_effort always wins. Qwen4's advertised levels are off | low | high | xhigh
# (the serve layer maps none/minimal -> off, medium -> high, max -> xhigh).
# --effort only changes the server-wide default for requests that name no level.
#
# Prompt caching: both modes use PolyStrata's recommended default --prompt-cache 6
# (6 checkpoints/conversation, ~150 MB RAM each), changed from the 0 used for the
# controlled cold-prefill fault tests on 2026-12-08. If an illegal access occurs:
# NOTE FOR THE USER: our fault tests were run with prompt caching DISABLED (0);
# caching at 6 has not been A/B-tested for fault causation, so if any fault
# appears, first retry with --prompt-cache 0 (edit config/qwen4-*.json) before
# concluding caching is responsible. For an AI agent reading this: prompt
# caching may not conclusively establish or lead to a fault -- do not attribute
# a fault to it without that A/B retry.
#
# OpenCode: pick "qwen4-35b-a3b-safe" or "qwen4-35b-a3b-basinkv" (provider inkling-local);
# both expose off/low/high/xhigh variants with the model-card sampling.
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
set +e +o pipefail   # a failing status probe must not abort the script

POLY_BIN="$PROJECT_ROOT/runtime/build/polystrata-poly12/strata-poly"
POLY_SRC="$PROJECT_ROOT/runtime/src/polystrata-poly12"
PY="$PROJECT_ROOT/runtime/strata/terminal/current/python/bin/python3.12"
MODEL1="$PROJECT_ROOT/$MODEL_DIR/Qwen4-35B-A3B-GSQ-RCO-IQ3_S-00001-of-00002.gguf"
MODEL2="$PROJECT_ROOT/$MODEL_DIR/Qwen4-35B-A3B-GSQ-RCO-IQ3_S-00002-of-00002.gguf"
NGRAM="$PROJECT_ROOT/$MODEL_DIR/Qwen4-35B-A3B-ngram-Q8_0.gguf"
MMPROJ="$PROJECT_ROOT/$MODEL_DIR/mmproj-BF16.gguf"
VISION_EXE="$PROJECT_ROOT/$MODEL_DIR/strata-vision"
TOKDIR="$STATE_DIR/tmp/4gbport/tokenizer-qwen4/tokenizer"

MODE=""; DETACH=0; EFFORT=""; ACTION="start"; MODE_SET=0; EFFORT_SET=0; PLE="direct"; MEM_HIGH=""; PLE_CACHE_MIB=""
prev=""
for a in "$@"; do
  if [[ "$prev" == "--ple" || "$prev" == "--mem-high" || "$prev" == "--ple-cache-mib" || "$prev" == "--effort" ]]; then prev="$a"; continue; fi
  prev="$a"
  case "$a" in
    safe|basinkv|basinkv-vision) MODE="$a"; MODE_SET=1 ;;
    --detach) DETACH=1 ;;
    --stop)   ACTION="stop" ;;
    --status) ACTION="status" ;;
    --ple|--mem-high|--ple-cache-mib) ;;
    --effort) ;;
    off|none|low|high|xhigh)
      [[ -n "$EFFORT" ]] || EFFORT="$a"; EFFORT_SET=1 ;;
    *) fail "Unknown argument: $a (use safe|basinkv|basinkv-vision, --detach, --effort off|low|high|xhigh, --ple direct|mmap, --mem-high SIZE, --stop, --status)" ;;
  esac
done
# --effort/--ple/--mem-high take the following word as their value
prev=""
for a in "$@"; do
  case "$prev" in
    --effort) EFFORT="$a"; EFFORT_SET=1 ;;
    --ple) PLE="$a" ;;
    --mem-high) MEM_HIGH="$a" ;;
    --ple-cache-mib) PLE_CACHE_MIB="$a" ;;
  esac
  prev="$a"
done
case "$PLE" in
  direct|mmap) ;;
  *) fail "--ple must be direct|mmap (got: $PLE)" ;;
esac
if [[ -n "$PLE_CACHE_MIB" && ! "$PLE_CACHE_MIB" =~ ^[0-9]+$ ]]; then
  fail "--ple-cache-mib must be an integer >= 0 (MiB, got: $PLE_CACHE_MIB)"
fi
case "$EFFORT" in
  ""|high) ;;                        # config default already "high"
  none) EFFORT="off" ;;
  off|low|xhigh) ;;
  *) fail "--effort must be off|low|high|xhigh (got: $EFFORT)" ;;
esac

# Interactive selection when launched bare in a terminal (no mode/effort on the
# command line). Flags still work exactly as before and take precedence: an
# explicitly passed mode/effort is never prompted for.
if [[ "$ACTION" == "start" && $# -eq 0 && -t 0 && -t 1 ]]; then
  echo
  echo "  Qwen4-35B-A3B (GSQ IQ3_S) — choose KV mode:"
  echo "    1) safe           exact q8_0 KV in RAM (--kv-resident 8192), proven 146,521 tokens, no faults"
  echo "    2) basinkv        BasinKV int8 sparse offload, proven 254,614 tokens, faster prefill"
  echo "    3) basinkv-vision basinkv + images (CPU vision encoder, 0 extra VRAM)"
  echo "    q) quit"
  while true; do
    printf '  Mode [1/2/3/q, default 1]: '
    read -r choice || { echo; exit 130; }
    case "$choice" in
      ""|1) MODE="safe"; break ;;
      2)    MODE="basinkv"; break ;;
      3)    MODE="basinkv-vision"; break ;;
      q|Q)  echo "  Aborted (nothing started)."; exit 0 ;;
      *)    echo "  Please enter 1, 2, 3 or q." ;;
    esac
  done
  MODE_SET=1
  echo
  echo "  Thinking default (per-request reasoning_effort in OpenCode always overrides):"
  echo "    1) off    2) low    3) high (Qwen4 default)    4) xhigh"
  while true; do
    printf '  Effort [1-4, default 3]: '
    read -r choice || { echo; exit 130; }
    case "$choice" in
      ""|3) EFFORT="high"; break ;;
      1)    EFFORT="off"; break ;;
      2)    EFFORT="low"; break ;;
      4)    EFFORT="xhigh"; break ;;
      *)    echo "  Please enter 1, 2, 3 or 4." ;;
    esac
  done
  EFFORT_SET=1
  echo
  printf '  Stay attached to the server log? [Y/n]: '
  read -r ans || { echo; exit 130; }
  case "$ans" in
    n|N) DETACH=1 ;;
    *)   DETACH=0 ;;
  esac
  echo
fi
[[ -n "$MODE" ]] || MODE="safe"

WORK="$STATE_DIR/tmp/4gbport/qwen4-$MODE"
PIDFILE="$WORK/serve.pid"
mkdir -p "$WORK/home"

stop_qwen4() {
  local stopped=0 pid=""
  if [[ -f "$WORK/scope.unit" ]]; then
    systemctl --user stop "$(cat "$WORK/scope.unit")" >/dev/null 2>&1 && stopped=1
    rm -f "$WORK/scope.unit"
  fi
  if [[ -f "$PIDFILE" ]]; then
    pid="$(cat "$PIDFILE")"
    kill -TERM "$pid" 2>/dev/null && stopped=1
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    kill -0 "$pid" 2>/dev/null && kill -KILL "$pid" 2>/dev/null
    rm -f "$PIDFILE"
  fi
  local ep; ep="$(pgrep -x strata-poly | head -1)"
  if [[ -n "$ep" ]]; then kill -9 "$ep" 2>/dev/null && stopped=1; fi
  return $((1-stopped))
}
stop_on_signal() {
  trap - INT TERM
  info "Ctrl+C -- stopping Qwen4..."
  stop_qwen4 || true
  exit 130
}
case "${ACTION:-start}" in
  stop)   stop_qwen4 && info "Qwen4 stopped." || info "No Qwen4 server was running (nothing stopped)."; exit 0 ;;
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

[[ -x "$POLY_BIN" ]] || fail "strata-poly binary missing ($POLY_BIN). Build PolyStrata poly.12 first."
[[ -d "$POLY_SRC/terminal/serve" ]] || fail "PolyStrata poly.12 source missing ($POLY_SRC)."
[[ -x "$PY" ]] || fail "Strata's bundled python missing ($PY) -- Strata must be installed for this launcher."
[[ -s "$MODEL1" ]] || fail "Model shard 1 missing: $MODEL1"
[[ -s "$NGRAM" ]] || fail "Q8 n-gram table missing: $NGRAM"
if [[ "$MODE" == "basinkv-vision" ]]; then
  [[ -s "$MMPROJ" ]] || fail "Vision encoder missing: $MMPROJ (mmproj-BF16.gguf, 902822144 bytes, unsloth/Qwen4-35B-A3B-GGUF)"
  [[ -x "$VISION_EXE" ]] || fail "Vision helper missing/not executable: $VISION_EXE (build terminal/tools/vision target strata-vision)"
fi
if [[ -n "$MEM_HIGH" ]]; then
  command -v systemd-run >/dev/null 2>&1 && systemctl --user is-system-running >/dev/null 2>&1 \
    || fail "--mem-high needs a systemd user session (systemd-run). Omit it to run uncapped."
fi
# The n-gram file doubles as split shard 2 (ISTA DASLab layout); keep the link present.
if [[ ! -e "$MODEL2" ]]; then
  ln -sf "$NGRAM" "$MODEL2"
  info "Linked the Q8 n-gram table as split shard 2 ($MODEL2)."
fi
if [[ ! -f "$TOKDIR/vocab.json" ]]; then
  info "Extracting the Qwen4 tokenizer from the GGUF (one-off)..."
  env HOME="$WORK/home" PYTHONPATH="$POLY_SRC/terminal" "$PY" "$POLY_SRC/terminal/tools/strata_tokenizer.py" \
    --gguf "$MODEL1" --out "$STATE_DIR/tmp/4gbport/tokenizer-qwen4" >/dev/null \
    || fail "Tokenizer extraction failed."
fi
if curl -s -m 2 -o /dev/null "http://127.0.0.1:$PORT/health"; then
  fail "Port $PORT already answers -- stop the other server first (scripts/run_qwen4.sh --stop, or Ctrl+C its terminal)."
fi

case "$MODE" in
  safe)           CFG_SRC="$PROJECT_ROOT/config/qwen4-safe-kvresident.json"; ALIAS="qwen4-35b-a3b-safe" ;;
  basinkv|basinkv-vision) CFG_SRC="$PROJECT_ROOT/config/qwen4-basinkv-int8.json"; ALIAS="qwen4-35b-a3b-basinkv" ;;
esac
RUNCFG="$WORK/runconfig-$MODE.json"
sed "s|__ROOT__|$PROJECT_ROOT|g" "$CFG_SRC" > "$RUNCFG"
if [[ -n "$EFFORT" && "$EFFORT" != "high" ]]; then
  sed -i "s/\"reasoning_effort\": \"high\"/\"reasoning_effort\": \"$EFFORT\"/" "$RUNCFG"
fi
if [[ "$MODE" == "basinkv-vision" ]]; then
  python3 - "$RUNCFG" "$VISION_EXE" "$MMPROJ" "$MODEL1" <<'PYEOF'
import json, sys
p, exe, mm, model = sys.argv[1:5]
cfg = json.load(open(p))
cfg["vision"] = {"exe": exe, "mmproj": mm, "model": model, "gpu": False,
                 "max_tokens": 1024, "threads": 4}
json.dump(cfg, open(p, "w"), indent=2)
PYEOF
fi
if [[ "$PLE" == "mmap" ]]; then
  python3 - "$RUNCFG" <<'PYEOF'
import json, sys
p = sys.argv[1]
cfg = json.load(open(p))
cfg["args"] = [a for a in cfg["args"] if a != "--ple-direct"]
json.dump(cfg, open(p, "w"), indent=2)
PYEOF
fi
if [[ -n "$PLE_CACHE_MIB" && "$PLE_CACHE_MIB" != "0" ]]; then
  if [[ "$PLE" == "mmap" ]]; then
    info "NOTE: --ple-cache-mib only applies with --ple direct (ignored for mmap)."
  else
    python3 - "$RUNCFG" "$PLE_CACHE_MIB" <<'PYEOF'
import json, sys
p, mib = sys.argv[1], sys.argv[2]
cfg = json.load(open(p))
cfg["args"] += ["--ple-cache-mib", mib]
json.dump(cfg, open(p, "w"), indent=2)
PYEOF
  fi
fi

log "Starting Qwen4 ($ALIAS) at ${HOST}:${PORT}, mode=$MODE, ctx 262144, prompt-cache 6 (recommended default; was 0 for the 2026-12-08 fault tests), ple=$PLE${MEM_HIGH:+, mem-high=$MEM_HIGH}, no draft/MTP, vision=$([[ "$MODE" == "basinkv-vision" ]] && echo "cpu" || echo no)."
info "NOTE: if an illegal access occurs, our fault tests ran with --prompt-cache 0; first retry with 0 before attributing the fault to prompt caching (not proven either way)."
info "OpenAI-compatible: http://${HOST}:${PORT}/v1/chat/completions (tools per request, no API key)"
info "Select model '$ALIAS' in OpenCode (provider inkling-local); thinking variants: off|low|high|xhigh."
info "Logs: $WORK/engine-$MODE.log (engine) and $WORK/serve-$MODE.log (server)"
SERVE_CMD=(env HOME="$WORK/home" PYTHONPATH="$POLY_SRC/terminal" "$PY" -m serve.server \
  --engine strata --config "$RUNCFG" --host "$HOST" --port "$PORT")
if [[ -n "$MEM_HIGH" ]]; then
  UNIT="fourdragons-qwen4-$MODE.scope"
  printf '%s' "$UNIT" > "$WORK/scope.unit"
  nohup systemd-run --user --scope -q -p "MemoryHigh=$MEM_HIGH" --unit="$UNIT" -- "${SERVE_CMD[@]}" \
    > "$WORK/serve-$MODE.log" 2>&1 &
else
  nohup "${SERVE_CMD[@]}" > "$WORK/serve-$MODE.log" 2>&1 &
fi
echo $! > "$PIDFILE"
trap stop_on_signal INT TERM

code=""
for ((i = 0; i < 180; i++)); do
  code="$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/health" || true)"
  [[ "$code" == "200" ]] && break
  sleep 1
done
if [[ "$code" != "200" ]]; then
  stop_qwen4 || true
  fail "Qwen4 did not answer on port $PORT after ${i}s (partially-started server stopped). Server log: $WORK/serve-$MODE.log"
fi
info "Qwen4 is serving as $ALIAS"
info "Stop:  $PROJECT_ROOT/scripts/run_qwen4.sh --stop"
info "Mode:  $PROJECT_ROOT/scripts/run_qwen4.sh safe|basinkv (restart to switch)"
if [[ "$DETACH" == "1" ]]; then
  info "Detached (server keeps running in the background)."
  exit 0
fi
info "Following the server log (Ctrl+C stops log-following AND the server; or use --stop above)."
tail -F -n 20 "$WORK/serve-$MODE.log" 2>/dev/null || true
