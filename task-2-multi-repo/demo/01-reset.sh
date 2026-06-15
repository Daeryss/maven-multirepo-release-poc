#!/usr/bin/env bash
#
# Demo step 1 — Reset.
#
# Wipes any state left over from a previous demo run so we start
# from a guaranteed-clean baseline. Delegates to the canonical
# skeleton/reset.sh which handles:
#   - .local/ removal (bare remotes + Maven repo)
#   - inner .git/ removal in parent-app, service-a, service-b
#   - parent-app/.gitmodules restoration from outer Git
#   - cleanup of transient submodule clones under parent-app/

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 1" "Reset to a clean baseline"

echo "${C_DIM}# Delegates to skeleton/reset.sh${C_RESET}"
echo ""

cd "${SKELETON_DIR}"
./reset.sh

echo ""
echo "${C_DIM}Next: ./demo/02-bootstrap.sh${C_RESET}"
