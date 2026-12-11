#!/usr/bin/env bash
# Download one model's files into models/ (resumable, size-verified).
# Everything stays inside this project (see scripts/common.sh isolation).
#
# Usage:
#   scripts/fetch_model.sh qwen4 [--vision]
#   scripts/fetch_model.sh inkling
#   scripts/fetch_model.sh ornith
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

MODEL="${1:-}"
WANT_VISION=0
[[ "${2:-}" == "--vision" ]] && WANT_VISION=1
case "$MODEL" in
  qwen4|inkling|ornith) ;;
  *) fail "Usage: fetch_model.sh <qwen4|inkling|ornith> [--vision]" ;;
esac
if (( WANT_VISION )) && [[ "$MODEL" != "qwen4" ]]; then
  fail "--vision is only available for qwen4 (the others have no vision module in this setup)"
fi

MODELS_DIR="$PROJECT_ROOT/$MODEL_DIR"
mkdir -p "$MODELS_DIR"

# --- project-local Python env with the HF downloader (pinned version) ---
VENV="$PROJECT_ROOT/.venv"
if [[ ! -x "$VENV/bin/hf" ]]; then
  command -v python3 >/dev/null 2>&1 || fail "python3 is required."
  if [[ ! -x "$VENV/bin/python" ]]; then
    log "Creating project Python environment (.venv)"
    python3 -m venv "$VENV" || fail "venv creation failed. Install python3-venv (sudo apt-get install python3-venv), then rerun."
  fi
  log "Installing huggingface_hub 2.5.0 into .venv"
  "$VENV/bin/python" -m pip install --disable-pip-version-check --upgrade "huggingface_hub==2.5.0" \
    || fail "pip install failed (network?). Rerun to resume."
fi
HF="$VENV/bin/hf"

# --- expected files: name|repo|path-in-repo|revision (empty=HEAD)|bytes|final-name-in-models ---
FILES=()
case "$MODEL" in
  qwen4)
    FILES+=(
      "Qwen4-35B-A3B-GSQ-RCO-IQ3_S-00001-of-00002.gguf|ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF|Qwen4-35B-A3B-GSQ-RCO-IQ3_S-00001-of-00002.gguf||16613949728|Qwen4-35B-A3B-GSQ-RCO-IQ3_S-00001-of-00002.gguf"
      "Qwen4 n-gram Q8_0|ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF|ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf||21760487616|Qwen4-35B-A3B-ngram-Q8_0.gguf"
    )
    if (( WANT_VISION )); then
      FILES+=(
        "Qwen4 vision encoder|unsloth/Qwen4-35B-A3B-GGUF|mmproj-BF16.gguf|85a51187d937d87d799be9a10fa30732ee31432c|902822144|mmproj-BF16.gguf"
      )
    fi
    ;;
  inkling)
    FILES+=(
      "Swift Inkling 2 Mini GSQ IQ3_S|ukisai/Swift-Inkling-2-GSQ-RCO-GGUF|Swift-Inkling-2-GSQ-RCO-IQ3_S.gguf||11425259488|Swift-Inkling-2-GSQ-RCO-IQ3_S.gguf"
    )
    ;;
  ornith)
    FILES+=(
      "Ornith-1.5-35B Q4_K_M|ornith-ai/Ornith-1.5-35B-A3B-GGUF|Ornith-1.5-35B-Q4_K_M.gguf||21713463040|Ornith-1.5-35B-Q4_K_M.gguf"
    )
    ;;
esac

total=0
for entry in "${FILES[@]}"; do
  IFS='|' read -r _ repo path rev bytes final <<<"$entry"
  total=$((total + bytes))
done
FREE_KB="$(df -Pk "$PROJECT_ROOT" | awk 'NR==2 {print $4}')"
NEED_KB=$((total / 1024 * 115 / 100 + 1048576))
if [[ "${FREE_KB:-0}" -lt "$NEED_KB" ]]; then
  fail "Not enough free space in $PROJECT_ROOT for $MODEL (need ~$((NEED_KB / 1048576)) GiB incl. headroom, have $((FREE_KB / 1048576)) GiB)."
fi

for entry in "${FILES[@]}"; do
  IFS='|' read -r label repo path rev bytes final <<<"$entry"
  dest="$MODELS_DIR/$final"
  if [[ -s "$dest" ]]; then
    have="$(stat -c '%s' "$dest")"
    if [[ "$have" == "$bytes" ]]; then
      info "Present: $final ($have bytes)"
      continue
    fi
    warn "Existing $final has wrong size ($have != $bytes); re-downloading."
    rm -f "$dest"
  fi
  log "Downloading $label ($bytes bytes) from $repo"
  rev_args=()
  [[ -n "$rev" ]] && rev_args=(--revision "$rev")
  "$HF" download "$repo" "$path" "${rev_args[@]}" --local-dir "$MODELS_DIR"
  src="$MODELS_DIR/$path"
  [[ -s "$src" ]] || fail "Download finished but $src is missing."
  if [[ "$src" != "$dest" ]]; then
    mv -f "$src" "$dest"
    rmdir --ignore-fail-on-non-empty "$(dirname -- "$src")" 2>/dev/null || true
  fi
  have="$(stat -c '%s' "$dest")"
  [[ "$have" == "$bytes" ]] || fail "Size mismatch for $final: got $have, expected $bytes. Delete it and rerun (download resumes)."
  info "Verified: $final ($have bytes)"
done

log "Model files ready in $MODELS_DIR"
