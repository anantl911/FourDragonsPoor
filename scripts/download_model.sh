#!/usr/bin/env bash
set -Eeuo pipefail
# shellcheck source=common.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

MODEL_PATH="$(model_path)"
MIN_MODEL_BYTES=9000000000

if [[ -s "$MODEL_PATH" ]]; then
  SIZE="$(stat -c '%s' "$MODEL_PATH")"
  if (( SIZE >= MIN_MODEL_BYTES )); then
    log "Model already present. Skipping download."
    info "$(du -h "$MODEL_PATH" | cut -f1)  $MODEL_PATH"
    exit 0
  fi
  warn "An incomplete model file exists. The Hugging Face client will resume/repair the download."
fi

command -v python3 >/dev/null 2>&1 || fail "python3 is required."
VENV="$PROJECT_ROOT/$VENV_DIR"

apt_root() {
  local apt_root="$CACHE_DIR/apt"
  local apt_options=(
    -o "Dir::Cache=$apt_root"
    -o "Dir::Cache::archives=$apt_root/archives"
    -o "Dir::State::lists=$apt_root/lists"
  )
  if (( EUID == 0 )); then
    env TMPDIR="$TMP_DIR" apt-get "${apt_options[@]}" "$@"
  else
    command -v sudo >/dev/null 2>&1 || fail "Python's venv support is missing. Install it with: sudo apt-get install python3-venv"
    sudo env TMPDIR="$TMP_DIR" apt-get "${apt_options[@]}" "$@"
  fi
}

install_venv_support() {
  command -v apt-get >/dev/null 2>&1 || fail "This Python installation has no pip/ensurepip support. Install python3-venv for your distribution, then rerun setup."
  log "Installing Ubuntu's Python virtual-environment support."
  mkdir -p "$CACHE_DIR/apt/lists/partial" "$CACHE_DIR/apt/archives/partial"
  apt_root update -qq
  apt_root install -y -qq python3-venv
}

venv_has_pip() {
  [[ -x "$VENV/bin/python" ]] && "$VENV/bin/python" -m pip --version >/dev/null 2>&1
}

# Repair environments created by Ubuntu Python builds where ensurepip was not
# installed. First try ensurepip in-place; if unavailable, install python3-venv
# and recreate this project-owned environment at its final path.
if [[ ! -x "$VENV/bin/python" ]]; then
  log "Creating the project-local Python environment."
  if ! python3 -m venv "$VENV" >/dev/null 2>&1; then
    install_venv_support
    rm -rf -- "$VENV"
    python3 -m venv "$VENV" || fail "Could not create the project Python environment. Check python3-venv and your Python installation."
  fi
fi

if ! venv_has_pip; then
  log "Repairing the project Python environment (pip is missing)."
  if [[ -x "$VENV/bin/python" ]]; then
    "$VENV/bin/python" -m ensurepip --upgrade >/dev/null 2>&1 || true
  fi
fi

if ! venv_has_pip; then
  install_venv_support
  rm -rf -- "$VENV"
  python3 -m venv "$VENV" || fail "Python venv creation still failed after installing python3-venv."
fi

venv_has_pip || fail "The project environment still has no pip. Run: sudo apt-get install --reinstall python3-venv"

HF="$VENV/bin/hf"
if [[ ! -x "$HF" ]]; then
  log "Installing the Hugging Face downloader into the project environment."
  "$VENV/bin/python" -m pip install --disable-pip-version-check --upgrade 'huggingface_hub[hf_xet]'
fi
[[ -x "$HF" ]] || fail "Hugging Face CLI installation completed but the 'hf' executable is missing."

FREE_KB="$(df -Pk "$PROJECT_ROOT" | awk 'NR==2 {print $4}')"
if [[ "${FREE_KB:-0}" -lt 14680064 ]]; then
  fail "At least 14 GiB free is recommended on the project filesystem. Available: ${FREE_KB:-unknown} KiB."
fi

log "Downloading $MODEL_FILE from $HF_REPO."
"$HF" download "$HF_REPO" "$MODEL_FILE" --local-dir "$PROJECT_ROOT/$MODEL_DIR"

[[ -s "$MODEL_PATH" ]] || fail "The download finished but the model file is missing."
SIZE="$(stat -c '%s' "$MODEL_PATH")"
(( SIZE >= MIN_MODEL_BYTES )) || fail "Model file is unexpectedly small ($SIZE bytes). Check the download."
log "Model download verified."
info "$(du -h "$MODEL_PATH" | cut -f1)  $MODEL_PATH"
