#!/usr/bin/env bash
#
# Demo step 1 — Reset.
#
# Wipes any state left over from a previous demo run so we start from a
# guaranteed-clean baseline:
#   - .local/ (local git remote + Maven repo) is removed
#   - inner working .git/ is removed
#   - target/ build output is removed
#   - pom.xml is restored to 1.0.0-SNAPSHOT from the outer repo
#   - unleash temp files are deleted
#
# After this step the project looks exactly like a fresh clone from
# the outer repository: source files only, no derived state.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 1" "Reset to a clean baseline"

echo "${C_DIM}# Removes .local/, target/, inner .git/, and restores pom.xml from outer Git${C_RESET}"
echo ""

cd "${PROJECT_DIR}"

echo "  ${C_DIM}\$${C_RESET} rm -rf .local target .git"
rm -rf .local target .git

echo "  ${C_DIM}\$${C_RESET} find . -name '*.releaseBackup' -delete"
find . -name '*.releaseBackup' -delete 2>/dev/null || true
find . -name 'release.properties' -delete 2>/dev/null || true
find . -name '.unleash-backup-pom.xml' -delete 2>/dev/null || true

OUTER_REPO_ROOT="$(cd "${PROJECT_DIR}/../.." && pwd)"
POM_REL_PATH="task-1-plugin-integration/unleash-poc-app/pom.xml"

echo "  ${C_DIM}\$${C_RESET} git checkout HEAD -- ${POM_REL_PATH}    ${C_DIM}# from outer repo${C_RESET}"
( cd "${OUTER_REPO_ROOT}" && git checkout HEAD -- "${POM_REL_PATH}" )

echo ""
POM_VERSION=$(grep -m1 '<version>' "${PROJECT_DIR}/pom.xml" | sed -E 's|.*<version>(.*)</version>.*|\1|')
echo "${C_GREEN}✓ Clean baseline ready.${C_RESET}"
echo "  pom version : ${C_BOLD}${POM_VERSION}${C_RESET}"
echo "  .local/     : absent"
echo "  inner .git/ : absent"
echo ""
echo "${C_DIM}Next: ./demo/02-setup.sh${C_RESET}"
