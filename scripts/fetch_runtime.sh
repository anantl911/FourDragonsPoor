#!/usr/bin/env bash
# Fetch + build the pinned runtimes into this project (nothing system-wide).
#
#   scripts/fetch_runtime.sh poly [--force]     PolyStrata poly.12 (461eeed) strata-poly + vision helper + Strata terminal 0.2.26
#   scripts/fetch_runtime.sh zellige [--force]  Zellige BasinKV llama.cpp (pinned commits + patches/) via build_runtime.sh
#   scripts/fetch_runtime.sh both [--force]
#
# Versions are pinned to what this project is developed and tested on; see README.
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

WHICH="${1:-}"
FORCE=0
[[ "${2:-}" == "--force" || "${1:-}" == "--force" ]] && FORCE=1
case "$WHICH" in
  poly|zellige|both) ;;
  *) fail "Usage: fetch_runtime.sh <poly|zellige|both> [--force]" ;;
esac

POLY_COMMIT="461eeedf3863208539302fe731624cfc2dbfd16e"
TOOLCHAIN="$PROJECT_ROOT/runtime/toolchain"
PREFIX="$TOOLCHAIN/cuda"
MAMBA="$TOOLCHAIN/bin/micromamba"

fetch_pinned() {  # dir url commit -- refuses to clobber a dirty tree at another commit
  local dir="$1" url="$2" commit="$3"
  if [[ ! -d "$dir/.git" ]]; then
    log "Fetching $url @ ${commit:0:12}"
    mkdir -p "$(dirname -- "$dir")"
    git init -q "$dir"
    git -C "$dir" remote add origin "$url"
  fi
  if [[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" != "$commit" ]]; then
    if [[ -n "$(git -C "$dir" status --porcelain 2>/dev/null)" ]]; then
      fail "$dir has local changes at a different commit. Commit/stash them or remove the directory, then rerun."
    fi
    git -C "$dir" fetch -q --depth 1 origin "$commit"
    git -C "$dir" checkout -q --detach "$commit"
  fi
}

mc() { env -u LD_LIBRARY_PATH -u CUDAARCHS "$MAMBA" run -p "$PREFIX" "$@"; }

build_poly() {
  local src="$PROJECT_ROOT/runtime/src/polystrata-poly12"
  fetch_pinned "$src" "https://github.com/simplexai-labs/PolyStrata.git" "$POLY_COMMIT"
  "$PROJECT_ROOT/scripts/bootstrap_toolchain.sh"
  local bin="$PROJECT_ROOT/runtime/build/polystrata-poly12/strata-poly"
  if [[ -x "$bin" && $FORCE -eq 0 ]]; then
    info "strata-poly already built: $bin (use --force to rebuild)"
  else
    log "Building strata-poly (PolyStrata $POLY_COMMIT, sm_86)"
    mc cmake -S "$src/engine" -B "$PROJECT_ROOT/runtime/build/polystrata-poly12" -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_CUDA_ARCHITECTURES=86 \
      -DSTRATA_BUILD_POLY=ON -DSTRATA_BUILD_TESTS=OFF \
      -DCMAKE_MAKE_PROGRAM="$PREFIX/bin/ninja"
    mc cmake --build "$PROJECT_ROOT/runtime/build/polystrata-poly12" --target strata-poly -j "${BUILD_JOBS:-4}"
  fi
  [[ -x "$bin" ]] || fail "strata-poly build did not produce $bin"

  local vbin="$PROJECT_ROOT/runtime/build/polystrata-poly12-vision/bin/strata-vision"
  if [[ ! -x "$vbin" || $FORCE -eq 1 ]]; then
    log "Building strata-vision (CPU picture reader)"
    mc cmake -S "$src/terminal/tools/vision" -B "$PROJECT_ROOT/runtime/build/polystrata-poly12-vision" -G Ninja \
      -DCMAKE_BUILD_TYPE=Release -DSTRATA_PORTABLE=OFF \
      -DCMAKE_MAKE_PROGRAM="$PREFIX/bin/ninja"
    mc cmake --build "$PROJECT_ROOT/runtime/build/polystrata-poly12-vision" --target strata-vision -j "${BUILD_JOBS:-4}"
  fi
  mkdir -p "$PROJECT_ROOT/$MODEL_DIR"
  cp -f "$vbin" "$PROJECT_ROOT/$MODEL_DIR/strata-vision"
  chmod +x "$PROJECT_ROOT/$MODEL_DIR/strata-vision"
  info "Vision helper: $PROJECT_ROOT/$MODEL_DIR/strata-vision"

  if [[ ! -x "$PROJECT_ROOT/runtime/strata/terminal/current/bin/strata" ]]; then
    "$PROJECT_ROOT/scripts/install_strata.sh"
  else
    info "Strata terminal already present (pinned v0.2.26 by install_strata.sh)"
  fi
}

build_zellige() {
  mkdir -p "$PROJECT_ROOT/runtime/src/patches"
  cp -f "$PROJECT_ROOT/patches/"*.diff "$PROJECT_ROOT/runtime/src/patches/"
  if [[ $FORCE -eq 1 ]]; then
    "$PROJECT_ROOT/scripts/build_runtime.sh" --force
  else
    "$PROJECT_ROOT/scripts/build_runtime.sh"
  fi
}

case "$WHICH" in
  poly) build_poly ;;
  zellige) build_zellige ;;
  both) build_poly; build_zellige ;;
esac
log "Runtime ready: $WHICH"
