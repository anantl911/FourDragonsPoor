#!/usr/bin/env bash
# Shared project paths and isolated cache/temp environment.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"
CONFIG_FILE="$PROJECT_ROOT/config/config.env"

if [[ ! -f "$CONFIG_FILE" ]]; then
  printf 'ERROR: project configuration is missing: %s\n' "$CONFIG_FILE" >&2
  exit 1
fi
# shellcheck source=/dev/null
source "$CONFIG_FILE"

STATE_DIR="$PROJECT_ROOT/state"
CACHE_DIR="$STATE_DIR/cache"
TMP_DIR="$STATE_DIR/tmp"
PROFILE_DIR="$PROJECT_ROOT/profiles"

mkdir -p \
  "$PROJECT_ROOT/models" \
  "$PROJECT_ROOT/runtime/src" \
  "$PROJECT_ROOT/runtime/build" \
  "$STATE_DIR/home" "$STATE_DIR/config" "$STATE_DIR/data" \
  "$CACHE_DIR/xdg" "$CACHE_DIR/huggingface/hub" "$CACHE_DIR/huggingface/xet" "$CACHE_DIR/huggingface/assets" \
  "$CACHE_DIR/pip" "$CACHE_DIR/cuda" "$CACHE_DIR/apt/lists/partial" \
  "$CACHE_DIR/apt/archives/partial" \
  "$TMP_DIR" "$STATE_DIR/logs" "$PROFILE_DIR"

# Isolate tool-managed caches, HOME and temporary files inside this project.
export HOME="$STATE_DIR/home"
export XDG_CONFIG_HOME="$STATE_DIR/config"
export XDG_DATA_HOME="$STATE_DIR/data"
export XDG_CACHE_HOME="$CACHE_DIR/xdg"
export TMPDIR="$TMP_DIR"
export TEMP="$TMP_DIR"
export TMP="$TMP_DIR"
export PIP_CACHE_DIR="$CACHE_DIR/pip"
export HF_HOME="$CACHE_DIR/huggingface"
export HF_HUB_CACHE="$CACHE_DIR/huggingface/hub"
export HF_XET_CACHE="$CACHE_DIR/huggingface/xet"
export HF_ASSETS_CACHE="$CACHE_DIR/huggingface/assets"
export CUDA_CACHE_PATH="$CACHE_DIR/cuda"
export CUDA_CACHE_MAXSIZE="1073741824"
export PYTHONDONTWRITEBYTECODE="1"
export CMAKE_BUILD_PARALLEL_LEVEL="${BUILD_JOBS:-4}"

log()  { printf '\n\033[1;36m%s\033[0m %s\n' '[setup]' "$*"; }
info() { printf '  %s\n' "$*"; }
warn() { printf '\n  WARNING: %s\n' "$*" >&2; }
fail() { printf '\n  ERROR: %s\n' "$*" >&2; exit 1; }

model_path() { printf '%s/%s/%s' "$PROJECT_ROOT" "$MODEL_DIR" "$MODEL_FILE"; }
server_path() { printf '%s/%s/bin/llama-server' "$PROJECT_ROOT" "$BUILD_DIR"; }
