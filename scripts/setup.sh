#!/usr/bin/env bash
set -Eeuo pipefail
# Single idempotent coordinator: model, prebuilt Strata engine, BasinKV runtime. Run from any working directory.
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

MODE="prompt"
case "${1:-}" in
  --tune) MODE="tune" ;;
  --skip-tuning) MODE="skip" ;;
  --accept-tuning)
    mkdir -p "$STATE_DIR/tuning"
    touch "$STATE_DIR/tuning/accepted"
    rm -f "$STATE_DIR/tuning/deferred"
    log "Current tuning accepted. Future setup runs will skip calibration."
    exit 0
    ;;
  --help|-h)
    printf 'Usage: %s [--tune|--skip-tuning|--accept-tuning]\n' "$0"
    exit 0
    ;;
  "") ;;
  *) fail "Unknown option: $1" ;;
esac

printf '\n  Swift Inkling 2 Mini: Strata + BasinKV\n  Self-contained setup coordinator\n\n'

MODEL_PATH="$(model_path)"
if [[ -s "$MODEL_PATH" ]] && (( $(stat -c '%s' "$MODEL_PATH") >= 9000000000 )); then
  log "Model: already downloaded. Skipping."
else
  log "Model: not ready. Starting download."
  "$SCRIPT_DIR/download_model.sh"
fi

STRATA_BIN="$PROJECT_ROOT/runtime/strata/terminal/current/bin/strata"
if [[ -x "$STRATA_BIN" ]]; then
  log "Strata: already installed. Skipping."
else
  log "Strata: not installed. Running its installer inside the project (prebuilt engine, no compiling)."
  "$SCRIPT_DIR/install_strata.sh"
fi

SERVER="$(server_path)"
if [[ -x "$SERVER" ]]; then
  log "BasinKV runtime: already built. Skipping."
else
  log "BasinKV runtime: not ready. Fetching the sources and building llama.cpp (toolchain inside the project)."
  "$SCRIPT_DIR/build_runtime.sh"
fi

if [[ "$MODE" == "tune" ]]; then
  "$SCRIPT_DIR/tune_moe_cache.sh"
  mkdir -p "$STATE_DIR/tuning"
  touch "$STATE_DIR/tuning/calibration-complete"
  rm -f "$STATE_DIR/tuning/deferred"
elif [[ -f "$STATE_DIR/tuning/accepted" ]]; then
  log "Tuning: marked accepted. Skipping calibration."
elif [[ -f "$STATE_DIR/tuning/deferred" ]]; then
  log "Tuning: previously deferred. Skipping. Run ./scripts/tune_moe_cache.sh when ready."
elif [[ -f "$STATE_DIR/tuning/calibration-complete" ]]; then
  log "Tuning: calibration result already exists. Skipping rerun."
elif [[ "$MODE" == "skip" ]]; then
  mkdir -p "$STATE_DIR/tuning"
  touch "$STATE_DIR/tuning/deferred"
  log "Tuning: skipped by request."
else
  printf '\nOptional step: MoE cache calibration restarts the model several times.\n'
  read -r -p 'Run cache calibration now? [y/N] ' answer
  case "$answer" in
    y|Y|yes|YES)
      "$SCRIPT_DIR/tune_moe_cache.sh"
      mkdir -p "$STATE_DIR/tuning"
      touch "$STATE_DIR/tuning/calibration-complete"
      ;;
    *)
      mkdir -p "$STATE_DIR/tuning"
      touch "$STATE_DIR/tuning/deferred"
      log "Tuning: deferred. The settings in config/config.env are retained."
      ;;
  esac
fi

log "Setup checks complete."
info "Fast path (Strata, prebuilt):   ./scripts/run_strata.sh"
info "Long context (BasinKV, experimental): ./scripts/run_server.sh"
info "Inspect system/profile data:    ./scripts/status.sh"
