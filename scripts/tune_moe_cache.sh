#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

MODEL_PATH="$(model_path)"
SERVER="$(server_path)"
TUNER="$PROJECT_ROOT/$LLAMA_CPP_DIR/scripts/moe-cache-tune.py"
[[ -s "$MODEL_PATH" ]] || fail "Model is missing. Run ./scripts/setup.sh first."
[[ -x "$SERVER" && -f "$TUNER" ]] || fail "Runtime or official llama.cpp cache tuner is missing."
if pgrep -f "${SERVER//\//\/}" >/dev/null 2>&1; then
  fail "Stop the model server before running the cache calibration."
fi

mkdir -p "$PROFILE_DIR/tuning"
log "Running official llama.cpp MoE cache calibration."
warn "This deliberately restarts the model several times and writes a small set of calibration traces under profiles/tuning/."

# Do not impose an arbitrary cache ceiling: the upstream tuner inspects model/device memory
# and reports the largest tested cache that fits. Its output remains inside this project.
python3 "$TUNER" --out "$PROFILE_DIR/tuning" -- \
  "$SERVER" \
  --model "$MODEL_PATH" --alias "$MODEL_ALIAS" \
  --host 127.0.0.1 --jinja \
  --temp "$TEMPERATURE" --top-p "$TOP_P" --top-k "$TOP_K" \
  -t "$THREADS" -tb "$THREADS_BATCH" \
  -c "$CTX_SIZE" -b "$BATCH_SIZE" -ub "$UBATCH_SIZE" \
  -fa on -ctk f16 -ctv f16 \
  -ngl "$N_GPU_LAYERS" -cmoe --load-mode none -np 1 \
  --oasiskv --oasiskv-index "$OASIS_INDEX" --oasiskv-alpha "$OASIS_ALPHA" \
  --oasiskv-kv-quant "$OASIS_KV_QUANT" --oasiskv-resident "$OASIS_RESIDENT" --oasiskv-cap "$OASIS_CAP"

log "Calibration finished. Review the recommendation above before changing config/config.env."
