#!/usr/bin/env bash
# Bring a CUDA 12.8 build toolchain into this project: nvcc, cuBLAS, cmake, ninja and GCC 14
# (the system GCC 15 is newer than nvcc 12.8 accepts). It comes from conda-forge through micromamba;
# nothing is installed system-wide and deleting runtime/toolchain/ removes all of it.
# Usage: scripts/bootstrap_toolchain.sh
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

TOOLCHAIN="$PROJECT_ROOT/runtime/toolchain"
PREFIX="$TOOLCHAIN/cuda"                   # the toolchain itself
MAMBA="$TOOLCHAIN/bin/micromamba"
MAMBA_VERSION="2.10.0-0"
MAMBA_URL="https://github.com/mamba-org/micromamba-releases/releases/download/$MAMBA_VERSION/micromamba-linux-64.tar.bz2"
export MAMBA_ROOT_PREFIX="$TOOLCHAIN/mamba"   # repodata and logs stay in the project
export MAMBA_PKGS_DIRS="$MAMBA_ROOT_PREFIX/pkgs"   # the package cache too (micromamba 2.x would else use $HOME/.mamba)

if [[ -x "$PREFIX/bin/nvcc" && -x "$PREFIX/bin/cmake" && -s "$PREFIX/targets/x86_64-linux/include/nvml.h" ]]; then
  log "Toolchain already present: $PREFIX"
  "$PREFIX/bin/nvcc" --version | tail -1
  exit 0
fi
mkdir -p "$TOOLCHAIN/bin" "$MAMBA_ROOT_PREFIX"
work="$(mktemp -d "$TMPDIR/toolchain.XXXXXX")"
trap 'rm -rf "$work"' EXIT

if [[ ! -x "$PREFIX/bin/nvcc" || ! -x "$PREFIX/bin/cmake" ]]; then
  if [[ ! -x "$MAMBA" ]]; then
    log "Downloading micromamba $MAMBA_VERSION"
    curl -fsSL --connect-timeout 15 --retry 3 "$MAMBA_URL" -o "$work/micromamba.tar.bz2"
    # The published file is a bare digest of the binary (no file name), so compare it by hand.
    published="$(curl -fsSL --connect-timeout 15 --retry 3 "https://github.com/mamba-org/micromamba-releases/releases/download/$MAMBA_VERSION/micromamba-linux-64.sha256" | cut -d' ' -f1)"
    tar -xjf "$work/micromamba.tar.bz2" -C "$work" bin/micromamba
    [[ "$(sha256sum "$work/bin/micromamba" | cut -d' ' -f1)" == "$published" ]] || fail "micromamba download does not match its published SHA-256"
    mv "$work/bin/micromamba" "$MAMBA"
  fi

  log "Installing the CUDA 12.8 toolchain from conda-forge into $PREFIX"
  # --override-channels: conda-forge only, so the solve does not depend on the user's conda configuration.
  "$MAMBA" create -y -q -p "$PREFIX" --override-channels -c conda-forge \
    "cuda-nvcc=12.8" "cuda-cudart-dev=12.8" "cuda-cccl=12.8" "libcublas-dev=12.8" "cuda-driver-dev=12.8" \
    "cmake<4.1" ninja "gxx_linux-64=14.4"
  # The downloaded packages are no longer needed once the environment is linked; drop them to save disk.
  "$MAMBA" clean -a -y -q
fi

if [[ ! -s "$PREFIX/targets/x86_64-linux/include/nvml.h" ]]; then
# ggml-cuda includes <nvml.h> (the NVIDIA Management Library header, which ships with the driver, not with the
# toolkit). conda-forge has it only in its cuda-nvml-dev package for the CUDA 13 line, whose cuda-version pin
# conflicts with 12.8, so take the single header out of that package; the library itself comes from the driver at
# run time. The download is checked against the checksum published with the package.
log "Adding nvml.h"
python3 -I - "$work" <<'PY' || fail "could not fetch cuda-nvml-dev"
import hashlib, json, os, pathlib, sys, urllib.request
out = pathlib.Path(sys.argv[1])
meta = json.load(urllib.request.urlopen("https://api.anaconda.org/package/conda-forge/cuda-nvml-dev", timeout=30))
pkg = max((f for f in meta["files"] if f["attrs"].get("subdir") == "linux-64" and f["version"] == "13.5.37"),
          key=lambda f: f["attrs"].get("build_number", 0))
url = pkg["download_url"]
data = urllib.request.urlopen("https:" + url if url.startswith("//") else url, timeout=120).read()
if hashlib.sha256(data).hexdigest() != pkg["sha256"]:
    sys.exit("cuda-nvml-dev does not match its published SHA-256")
(out / "pkg.conda").write_bytes(data)
PY
# A .conda file is a zip holding one zstd-compressed tar; only the header is taken out.
unzip -p "$work/pkg.conda" 'pkg-*' | "$PREFIX/bin/zstd" -d -c | tar -x -O 'targets/x86_64-linux/include/nvml.h' > "$PREFIX/targets/x86_64-linux/include/nvml.h"
[[ -s "$PREFIX/targets/x86_64-linux/include/nvml.h" ]] || fail "nvml.h was not extracted"
fi

log "Toolchain ready"
info "nvcc:   $("$PREFIX/bin/nvcc" --version | tail -1 | sed 's/^ *//')"
info "cmake:  $("$PREFIX/bin/cmake" --version | head -1)"
info "g++:    $("$PREFIX/bin/x86_64-conda-linux-gnu-g++" --version | head -1)"
info "cuBLAS: $(ls "$PREFIX"/lib/libcublas.so.12 "$PREFIX"/lib/libcublasLt.so.12 | xargs -n1 basename | tr '\n' ' ')"
info "size:   $(du -sh "$TOOLCHAIN" | cut -f1) in $TOOLCHAIN"
