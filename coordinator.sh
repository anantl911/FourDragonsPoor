#!/usr/bin/env bash
# FourDragonsPoor coordinator: pick a model + engine, fetch everything pinned
# into this project (runtime, model files, optional vision module), then run it.
#
#   ./coordinator.sh                                    interactive menu
#   ./coordinator.sh --model qwen4 --mode basinkv-vision --run
#   ./coordinator.sh --model ornith --engine zellige --run --effort medium --detach
#   ./coordinator.sh --model inkling --engine poly --setup-only
#   ./coordinator.sh --test qwen4                       256K BasinKV prefill test (tests/)
# Ctrl+C at any point terminates the current child run and frees VRAM/port.
#
# Models:      qwen4 (GSQ-RCO IQ3_S) | inkling (Swift GSQ IQ3_S) | ornith (Q4_K_M)
# Engines:     poly = PolyStrata poly.12 (pinned) | zellige = llama.cpp + BasinKV (pinned)
# Qwen4 modes: safe | basinkv | basinkv-vision (CPU vision encoder, 0 extra VRAM)
# Inkling:     poly = dense q8_0 (run_inkling.sh) | zellige = BasinKV (run_server.sh)
# Ornith:      zellige = BasinKV long-context (run_orinth.sh)
# Nothing is installed system-wide: sources, toolchain, models, caches and logs
# all live inside this project folder (see scripts/common.sh).
set -Eeuo pipefail
cd "$(dirname -- "$0")"
source "./scripts/common.sh"
set +e +o pipefail

MODEL=""; ENGINE=""; QMODE=""; RUN=0; SETUP_ONLY=0; DETACH=0; EFFORT=""; PLE=""; MEM_HIGH=""; PLE_CACHE_MIB=""; TEST=""; CHILD_PID=""
while (( $# )); do
  case "$1" in
    --model) MODEL="$2"; shift 2 ;;
    --engine) ENGINE="$2"; shift 2 ;;
    --mode) QMODE="$2"; shift 2 ;;
    --effort) EFFORT="$2"; shift 2 ;;
    --ple) PLE="$2"; shift 2 ;;
    --mem-high) MEM_HIGH="$2"; shift 2 ;;
    --ple-cache-mib) PLE_CACHE_MIB="$2"; shift 2 ;;
    --run) RUN=1; shift ;;
    --test) TEST="$2"; shift 2 ;;
    --setup-only) SETUP_ONLY=1; shift ;;
    --detach) DETACH=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) fail "Unknown argument: $1 (see --help)" ;;
  esac
done

supervise_on_signal() {
  trap - INT TERM
  printf '\nStopping via coordinator (Ctrl+C)...\n'
  if [[ -n "$CHILD_PID" ]]; then
    kill -INT "$CHILD_PID" 2>/dev/null || true
    local i
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do kill -0 "$CHILD_PID" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$CHILD_PID" 2>/dev/null; then
      kill -TERM "$CHILD_PID" 2>/dev/null || true
      for i in 1 2 3 4 5 6; do kill -0 "$CHILD_PID" 2>/dev/null || break; sleep 0.5; done
    fi
    kill -KILL "$CHILD_PID" 2>/dev/null || true
  fi
  exit 130
}

# Background signal forwarder: bash defers traps while running external
# commands, so a subshell whose only job is `wait` receives INT/TERM promptly
# and forwards it (INT -> TERM -> KILL escalation by the trap above is the
# same-process path; this covers the common case where the trap itself is
# deferred). The main shell polls the child and reaps it.
run_supervised() {
  local child="$1"
  (
    trap 'kill -INT '"$child"' 2>/dev/null; sleep 3; kill -TERM '"$child"' 2>/dev/null; sleep 3; kill -KILL '"$child"' 2>/dev/null; exit 130' INT TERM
    while kill -0 "$child" 2>/dev/null; do sleep 0.5; done
  ) &
  FWD_PID=$!
  local rc=""
  while [[ -z "$rc" ]]; do
    if kill -0 "$child" 2>/dev/null; then
      sleep 1 &
      local slp=$!
      wait -n "$slp" 2>/dev/null || true
      continue
    fi
    if wait "$child" 2>/dev/null; then rc=0; else rc=$?; fi
  done
  kill "$FWD_PID" 2>/dev/null || true
  return $rc
}

need() { command -v "$1" >/dev/null 2>&1 || fail "Missing prerequisite: $1. Install it first (Ubuntu: sudo apt-get install -y git python3 curl) and check the NVIDIA driver (nvidia-smi)."; }
for c in git curl python3 nvidia-smi; do need "$c"; done
nvidia-smi -L >/dev/null 2>&1 || fail "The NVIDIA driver cannot see a GPU. Fix the driver before continuing."

trap supervise_on_signal INT TERM

if [[ -n "$TEST" ]]; then
  case "$TEST" in
    qwen4|inkling|ornith) ;;
    *) fail "Unknown test: $TEST (qwen4|inkling|ornith)" ;;
  esac
  TEST_SCRIPT="$PROJECT_ROOT/tests/${TEST}_256k_prefill.sh"
  [[ -x "$TEST_SCRIPT" ]] || fail "Test script missing: $TEST_SCRIPT"
  log "Running 256K prefill test: $TEST ($TEST_SCRIPT)"
  "$TEST_SCRIPT" &
  CHILD_PID=$!
  run_supervised "$CHILD_PID"; rc=$?
  exit $rc
fi

if [[ -z "$MODEL" && -z "$TEST" && -t 0 && -t 1 ]]; then
  echo
  echo "  FourDragonsPoor coordinator"
  echo "  ---------------------------"
  echo "  What do you want to do?"
  echo "    1) Run a model"
  echo "    2) Run a 256K prefill test"
  while true; do
    printf '  Choice [1-2, default 1]: '
    read -r choice || { echo; exit 130; }
    case "$choice" in
      ""|1) break ;;
      2)
        echo
        echo "  Test:"
        echo "    1) qwen4    Qwen4-35B-A3B BasinKV (254,614 tokens)"
        echo "    2) inkling  Swift Inkling 2 Mini BasinKV (252,629 tokens)"
        echo "    3) ornith   Ornith-1.5-35B-A3B Zellige BasinKV (254,614 tokens)"
        while true; do
          printf '  Test [1-3]: '
          read -r tchoice || { echo; exit 130; }
          case "$tchoice" in
            1) TEST="qwen4"; break ;;
            2) TEST="inkling"; break ;;
            3) TEST="ornith"; break ;;
            *) echo "  Please enter 1, 2 or 3." ;;
          esac
        done
        break ;;
      *) echo "  Please enter 1 or 2." ;;
    esac
  done
fi

if [[ -n "$TEST" ]]; then
  case "$TEST" in
    qwen4|inkling|ornith) ;;
    *) fail "Unknown test: $TEST (qwen4|inkling|ornith)" ;;
  esac
  TEST_SCRIPT="$PROJECT_ROOT/tests/${TEST}_256k_prefill.sh"
  [[ -x "$TEST_SCRIPT" ]] || fail "Test script missing: $TEST_SCRIPT"
  log "Running 256K prefill test: $TEST ($TEST_SCRIPT)"
  "$TEST_SCRIPT" &
  CHILD_PID=$!
  run_supervised "$CHILD_PID"; rc=$?
  exit $rc
fi

if [[ -z "$MODEL" && -t 0 && -t 1 ]]; then
  echo
  echo "  Model:"
  echo "    1) qwen4    Qwen4-35B-A3B GSQ-RCO IQ3_S (PolyStrata)"
  echo "    2) inkling  Swift Inkling 2 Mini GSQ IQ3_S (PolyStrata or Zellige)"
  echo "    3) ornith   Ornith-1.5-35B-A3B Q4_K_M (Zellige BasinKV)"
  while true; do
    printf '  Model [1-3]: '
    read -r choice || { echo; exit 130; }
    case "$choice" in
      1) MODEL="qwen4"; break ;;
      2) MODEL="inkling"; break ;;
      3) MODEL="ornith"; break ;;
      *) echo "  Please enter 1, 2 or 3." ;;
    esac
  done
fi
[[ -n "$MODEL" ]] || fail "No model selected. Use --model qwen4|inkling|ornith or run interactively in a terminal."

case "$MODEL" in
  qwen4)
    ENGINE="${ENGINE:-poly}"
    [[ "$ENGINE" == "poly" ]] || fail "qwen4 is supported on PolyStrata only in this setup."
    if [[ -z "$QMODE" && -t 0 && -t 1 ]]; then
      echo
      echo "  Mode:"
      echo "    1) safe           exact q8 KV-resident (no sparse misses, slower decode)"
      echo "    2) basinkv        BasinKV sparse offload, 262K context (fast long prefill)"
      echo "    3) basinkv-vision basinkv + images (CPU vision encoder, 0 extra VRAM)"
      while true; do
        printf '  Mode [1-3, default 2]: '
        read -r choice || { echo; exit 130; }
        case "$choice" in
          ""|2) QMODE="basinkv"; break ;;
          1) QMODE="safe"; break ;;
          3) QMODE="basinkv-vision"; break ;;
          *) echo "  Please enter 1, 2 or 3." ;;
        esac
      done
    fi
    QMODE="${QMODE:-basinkv}"
    case "$QMODE" in safe|basinkv|basinkv-vision) ;; *) fail "qwen4 --mode must be safe|basinkv|basinkv-vision" ;; esac
    ;;
  inkling)
    if [[ -z "$ENGINE" && -t 0 && -t 1 ]]; then
      echo
      echo "  Engine:"
      echo "    1) poly     PolyStrata dense q8_0 (exact KV, run_inkling.sh)"
      echo "    2) zellige  llama.cpp BasinKV in RAM (run_server.sh)"
      while true; do
        printf '  Engine [1-2, default 1]: '
        read -r choice || { echo; exit 130; }
        case "$choice" in
          ""|1) ENGINE="poly"; break ;;
          2) ENGINE="zellige"; break ;;
          *) echo "  Please enter 1 or 2." ;;
        esac
      done
    fi
    ENGINE="${ENGINE:-poly}"
    ;;
  ornith)
    ENGINE="${ENGINE:-zellige}"
    [[ "$ENGINE" == "zellige" ]] || fail "ornith is supported on the Zellige BasinKV runtime only in this setup."
    ;;
  *) fail "Unknown model: $MODEL (qwen4|inkling|ornith)" ;;
esac

if (( ! SETUP_ONLY && ! RUN )) && [[ -t 0 && -t 1 ]]; then
  printf '  Run it after setup? [Y/n]: '
  read -r ans || { echo; exit 130; }
  case "$ans" in n|N) SETUP_ONLY=1 ;; *) RUN=1 ;; esac
  echo
fi
if (( SETUP_ONLY )); then RUN=0; fi

log "Model=$MODEL engine=$ENGINE${QMODE:+ mode=$QMODE}${EFFORT:+ effort=$EFFORT}"
VISION_ARG=()
[[ "$QMODE" == "basinkv-vision" ]] && VISION_ARG=(--vision)

log "Fetching runtime ($ENGINE, pinned versions)"
"$PROJECT_ROOT/scripts/fetch_runtime.sh" "$ENGINE"

log "Fetching model files ($MODEL${VISION_ARG[*]:+ + vision})"
"$PROJECT_ROOT/scripts/fetch_model.sh" "$MODEL" "${VISION_ARG[@]}"

if (( ! RUN )); then
  log "Setup complete. Run it with:"
  case "$MODEL" in
    qwen4) info "  $PROJECT_ROOT/scripts/run_qwen4.sh ${QMODE:-basinkv}" ;;
    inkling)
      if [[ "$ENGINE" == "zellige" ]]; then info "  $PROJECT_ROOT/scripts/run_server.sh"; else info "  $PROJECT_ROOT/scripts/run_inkling.sh"; fi
      ;;
    ornith) info "  $PROJECT_ROOT/scripts/run_orinth.sh ${EFFORT:-off}" ;;
  esac
  exit 0
fi

DETACH_ARG=()
(( DETACH )) && DETACH_ARG=(--detach)
EFFORT_ARG=()
[[ -n "$EFFORT" ]] && EFFORT_ARG=(--effort "$EFFORT")

log "Starting $MODEL"
RUNCMD=()
case "$MODEL" in
  qwen4)
    [[ -n "$PLE" ]] && EFFORT_ARG+=(--ple "$PLE")
    [[ -n "$MEM_HIGH" ]] && EFFORT_ARG+=(--mem-high "$MEM_HIGH")
    [[ -n "$PLE_CACHE_MIB" ]] && EFFORT_ARG+=(--ple-cache-mib "$PLE_CACHE_MIB")
    RUNCMD=("$PROJECT_ROOT/scripts/run_qwen4.sh" "$QMODE" "${DETACH_ARG[@]}" "${EFFORT_ARG[@]}")
    ;;
  inkling)
    if [[ "$ENGINE" == "zellige" ]]; then
      RUNCMD=("$PROJECT_ROOT/scripts/run_server.sh")
    else
      RUNCMD=("$PROJECT_ROOT/scripts/run_inkling.sh" "${DETACH_ARG[@]}" "${EFFORT_ARG[@]}")
    fi
    ;;
  ornith) RUNCMD=("$PROJECT_ROOT/scripts/run_orinth.sh" "${EFFORT:-off}") ;;
esac
setsid "${RUNCMD[@]}" &
CHILD_PID=$!
wait_child "$CHILD_PID"
exit $?
