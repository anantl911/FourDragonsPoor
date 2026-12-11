#!/usr/bin/env bash
# FourDragonsPoor coordinator: pick a model + engine, fetch everything pinned
# into this project (runtime, model files, optional vision module), then run it.
#
#   ./coordinator.sh                                    interactive menu
#   ./coordinator.sh --model qwen4 --mode basinkv-vision --run
#   ./coordinator.sh --model ornith --engine zellige --run --effort medium --detach
#   ./coordinator.sh --model inkling --engine poly --setup-only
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

MODEL=""; ENGINE=""; QMODE=""; RUN=0; SETUP_ONLY=0; DETACH=0; EFFORT=""
while (( $# )); do
  case "$1" in
    --model) MODEL="$2"; shift 2 ;;
    --engine) ENGINE="$2"; shift 2 ;;
    --mode) QMODE="$2"; shift 2 ;;
    --effort) EFFORT="$2"; shift 2 ;;
    --run) RUN=1; shift ;;
    --setup-only) SETUP_ONLY=1; shift ;;
    --detach) DETACH=1; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) fail "Unknown argument: $1 (see --help)" ;;
  esac
done

need() { command -v "$1" >/dev/null 2>&1 || fail "Missing prerequisite: $1. Install it first (Ubuntu: sudo apt-get install -y git python3 curl) and check the NVIDIA driver (nvidia-smi)."; }
for c in git curl python3 nvidia-smi; do need "$c"; done
nvidia-smi -L >/dev/null 2>&1 || fail "The NVIDIA driver cannot see a GPU. Fix the driver before continuing."

if [[ -z "$MODEL" && -t 0 && -t 1 ]]; then
  echo
  echo "  FourDragonsPoor coordinator"
  echo "  ---------------------------"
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
case "$MODEL" in
  qwen4) exec "$PROJECT_ROOT/scripts/run_qwen4.sh" "$QMODE" "${DETACH_ARG[@]}" "${EFFORT_ARG[@]}" ;;
  inkling)
    if [[ "$ENGINE" == "zellige" ]]; then
      exec "$PROJECT_ROOT/scripts/run_server.sh"
    else
      exec "$PROJECT_ROOT/scripts/run_inkling.sh" "${DETACH_ARG[@]}" "${EFFORT_ARG[@]}"
    fi
    ;;
  ornith) exec "$PROJECT_ROOT/scripts/run_orinth.sh" "${EFFORT:-off}" ;;
esac
