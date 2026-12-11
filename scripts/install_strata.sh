#!/usr/bin/env bash
# Install the Strata Terminal inside this project using Strata's own installer,
# with every path it uses redirected into the project (see scripts/strata.sh).
# The installer verifies the archive's SHA-256 and the signed release feed.
# Usage: scripts/install_strata.sh
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"

STRATA_DIR="$PROJECT_ROOT/runtime/strata"
export STRATA_DATA_DIR="$STRATA_DIR"
export STRATA_BIN_DIR="$STRATA_DIR/bin"
export STRATA_HOME="$STRATA_DIR/home"
export XDG_DATA_HOME="$STRATA_DIR/share"
export XDG_STATE_HOME="$STATE_DIR/state"
mkdir -p "$STRATA_DIR" "$STRATA_HOME" "$XDG_STATE_HOME"

log "Installing the Strata Terminal into $STRATA_DIR"
env TMPDIR="$TMP_DIR" HOME="$STATE_DIR/home" sh -c '
  set -e
  work=$(mktemp -d "$TMPDIR/strata-install.XXXXXX")
  curl -fsSL --connect-timeout 15 --max-time 120 https://github.com/Niko1221/Strata/releases/download/v0.2.26/install.sh -o "$work/install.sh"
  sh "$work/install.sh"
  rm -rf "$work"
'
log "Strata Terminal installed."
info "Run it with: $PROJECT_ROOT/scripts/strata.sh"
