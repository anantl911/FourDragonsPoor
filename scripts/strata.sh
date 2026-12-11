#!/usr/bin/env bash
# Run Strata with everything it reads or writes kept inside this project:
#   runtime/strata/terminal/<version>   the Terminal (strata CLI + server)
#   runtime/strata/share/strata/        engine components it downloads
#   runtime/strata/home/                host state
#   state/                              config, cache, logs and temp files (via common.sh)
# Usage: scripts/strata.sh <any strata command>   e.g. scripts/strata.sh launch --status
set -Eeuo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/common.sh"
set +e +o pipefail

export STRATA_DATA_DIR="$PROJECT_ROOT/runtime/strata"
export STRATA_HOME="$STRATA_DATA_DIR/home"
export XDG_DATA_HOME="$STRATA_DATA_DIR/share"   # components land in share/strata/components
export XDG_STATE_HOME="$STATE_DIR/state"
mkdir -p "$STRATA_DATA_DIR" "$STRATA_HOME" "$XDG_STATE_HOME"

STRATA_BIN="$STRATA_DATA_DIR/terminal/current/bin/strata"
if [[ ! -x "$STRATA_BIN" ]]; then
  printf 'Strata is not installed here. Run: %s/scripts/install_strata.sh\n' "$PROJECT_ROOT" >&2
  exit 1
fi
exec "$STRATA_BIN" "$@"
