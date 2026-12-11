#!/usr/bin/env bash
# Build the BasinKV runtime: llama-server with BasinKV's K/V-in-RAM extension and the upstream fix for the
# multi-gigabyte VRAM reserve on looped MoE layers (ggml-org/llama.cpp PR #33256, still unmerged upstream).
# Everything stays inside this project: sources in runtime/src, the CUDA toolchain in runtime/toolchain,
# the binary in runtime/build. Nothing is installed system-wide.
# Usage: scripts/build_runtime.sh [--force]     (without --force: skip when the server already exists)
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

SERVER="$(server_path)"
BUILD_PATH="$PROJECT_ROOT/$BUILD_DIR"
TOOLCHAIN="$PROJECT_ROOT/runtime/toolchain"
PREFIX="$TOOLCHAIN/cuda"
MAMBA="$TOOLCHAIN/bin/micromamba"
BASINKV="$PROJECT_ROOT/$BASINKV_DIR"
LLAMA="$PROJECT_ROOT/$LLAMA_CPP_DIR"
PATCHES="$PROJECT_ROOT/runtime/src/patches"
FIX_PATCH="$PATCHES/pr_33256.diff"
FIX_URL="https://github.com/ggml-org/llama.cpp/pull/33256.diff"
INKLING_PATCH="$PATCHES/inkling_keep_full_expert_copy.diff"

skip_build=0
if [[ -x "$SERVER" && "${1:-}" != "--force" ]]; then
  log "BasinKV runtime already built. Skipping build."
  info "$SERVER"
  skip_build=1
fi

if (( ! skip_build )); then
need() { command -v "$1" >/dev/null 2>&1 || fail "Missing required command: $1"; }
for cmd in git python3 curl nvidia-smi; do need "$cmd"; done
nvidia-smi -L >/dev/null 2>&1 || fail "The NVIDIA driver cannot see a GPU. Fix the driver before building."

"$PROJECT_ROOT/scripts/bootstrap_toolchain.sh"
# Run a command inside the toolchain's environment (its nvcc, GCC 14 and cmake). A stray LD_LIBRARY_PATH
# from another program's launcher, or CUDAARCHS, would change what the configure tests find.
mc() { env -u LD_LIBRARY_PATH -u CUDAARCHS "$MAMBA" run -p "$PREFIX" "$@"; }

# fetch_pinned DIR URL COMMIT: a shallow checkout of exactly COMMIT (a clean one when it differs from HEAD)
fetch_pinned() {
  local dir="$1" url="$2" commit="$3"
  if [[ ! -d "$dir/.git" ]]; then
    log "Fetching $url"
    mkdir -p "$(dirname -- "$dir")"
    git init -q "$dir"
    git -C "$dir" remote add origin "$url"
  fi
  if [[ "$(git -C "$dir" rev-parse HEAD 2>/dev/null || true)" != "$commit" ]]; then
    git -C "$dir" reset -q --hard
    git -C "$dir" clean -q -fd
    git -C "$dir" fetch -q --depth 1 origin "$commit"
    git -C "$dir" checkout -q --detach "$commit"
  fi
}

fetch_pinned "$BASINKV" https://github.com/zellige-ai/basinkv.git "$BASINKV_COMMIT"
fetch_pinned "$LLAMA" https://github.com/ggml-org/llama.cpp.git "$LLAMA_CPP_COMMIT"

if [[ ! -f "$FIX_PATCH" ]]; then
  log "Downloading the VRAM-reserve fix (llama.cpp PR #33256) into $PATCHES"
  mkdir -p "$PATCHES"
  curl -fsSL --connect-timeout 15 --retry 3 "$FIX_URL" -o "$FIX_PATCH"
fi

# Both steps are skipped when already applied, so the script can be re-run.
if ! git -C "$LLAMA" apply -q --check --reverse "$FIX_PATCH" 2>/dev/null; then
  git -C "$LLAMA" apply --check "$FIX_PATCH" 2>/dev/null || fail "PR #33256 does not apply to llama.cpp $LLAMA_CPP_COMMIT"
  git -C "$LLAMA" apply "$FIX_PATCH"
  info "Applied llama.cpp PR #33256 (a separate host weight copy for each graph split: no 4.8 GB expert buffer)"
fi
# The same PR also switches on a selective expert upload for Inkling's looped layers, which upstream keeps off.
# With it on, prompt processing of natural text crashed here with a CUDA "illegal memory access" (Xid 13) between
# 8K and 19K tokens, with and without BasinKV and with and without the MoE cache; with it off the same prompts pass.
# Only the selective upload is turned off again; the memory fix above stays.
if ! git -C "$LLAMA" apply -q --check --reverse "$INKLING_PATCH" 2>/dev/null; then
  git -C "$LLAMA" apply --check "$INKLING_PATCH" 2>/dev/null || fail "inkling_keep_full_expert_copy.diff does not apply on top of PR #33256"
  git -C "$LLAMA" apply "$INKLING_PATCH"
  info "Kept the full expert copy for Inkling's looped layers (the selective upload of PR #33256 faults on them)"
fi
if [[ ! -f "$LLAMA/ggml/src/ggml-cuda/oasiskv_ggml_cuda.cu" ]]; then
  log "Applying BasinKV's llama.cpp integration."
  python3 "$BASINKV/integrations/llamacpp/apply_llamacpp_wiring.py" "$LLAMA"
fi

log "Configuring a CUDA build for compute capability 8.6 only (RTX 3050 Laptop)."
mc cmake -S "$LLAMA" -B "$BUILD_PATH" -G Ninja \
  -DGGML_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=86 -DCMAKE_BUILD_TYPE=Release \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TOOLS=ON -DLLAMA_BUILD_SERVER=ON \
  -DGGML_CUDA_NCCL=OFF -DLLAMA_OPENSSL=OFF -DGGML_CUDA_FA_QUANTS="f16-f16;bf16-bf16"

log "Building llama-server with ${BUILD_JOBS:-4} jobs."
mc cmake --build "$BUILD_PATH" --target llama-server -j"${BUILD_JOBS:-4}"
fi   # end of the build

[[ -x "$SERVER" ]] || fail "llama-server was not produced by the build."
SERVER_HELP="$("$SERVER" --help 2>&1 || true)"
for flag in --oasiskv --oasiskv-resident --moe-cache-mib --moe-cache-cpu-share --metrics; do
  grep -q -- "$flag" <<<"$SERVER_HELP" || fail "The built server does not expose required flag $flag. Check the selected commits."
done
if ldd "$SERVER" | grep -q 'not found'; then
  fail "The built server needs libraries that cannot be found: $(ldd "$SERVER" | grep 'not found' | tr -s ' ' | tr '\n' ';')"
fi

mkdir -p "$STATE_DIR"
python3 -I - "$BASINKV" "$LLAMA" "$STATE_DIR/runtime-manifest.json" "${CUDA_ARCH:-86}" <<'PY'
import datetime, json, pathlib, subprocess, sys
basinkv, llama, output, arch = sys.argv[1:]
def rev(path):
    return subprocess.check_output(["git", "-C", path, "rev-parse", "HEAD"], text=True).strip()
manifest = {
    "built_at_utc": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
    "basinkv_commit": rev(basinkv),
    "llama_cpp_commit": rev(llama),
    "llama_cpp_local_changes": [
        "ggml-org/llama.cpp PR #33256 (separate host weight copy for each graph split), with its selective expert "
        "upload turned off again for Inkling's looped layers (patches/inkling_keep_full_expert_copy.diff)",
        "BasinKV wiring (integrations/llamacpp/apply_llamacpp_wiring.py)",
    ],
    "cuda_architecture": arch,
}
pathlib.Path(output).write_text(json.dumps(manifest, indent=2) + "\n")
PY

log "BasinKV runtime build verified."
info "$SERVER"
info "Build manifest: $STATE_DIR/runtime-manifest.json"
