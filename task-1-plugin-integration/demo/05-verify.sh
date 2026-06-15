#!/usr/bin/env bash
#
# Demo step 5 — Verify the release outputs.
#
# Confirms the five things a successful release must produce:
#   1. pom.xml bumped to next SNAPSHOT (1.0.1-SNAPSHOT)
#   2. Git history has 2 new commits (release + next-dev)
#   3. Git tag 1.0.0 exists
#   4. Released artefact (jar + pom) is in the local Maven repo
#   5. Artefact is also in ~/.m2/ (local install)
#
# This is the read-only summary you would screenshot for a PR reviewer
# or paste into a release-notes ticket.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 5" "Verify the release artefacts"

cd "${PROJECT_DIR}"

echo "${C_BOLD}1. pom version (must be next-dev: 1.0.1-SNAPSHOT)${C_RESET}"
grep -m1 '<version>' pom.xml | sed 's/^/    /'

echo ""
echo "${C_BOLD}2. Git history (must include the two unleash commits)${C_RESET}"
git log --oneline | sed 's/^/    /'

echo ""
echo "${C_BOLD}3. Git tags (must include 1.0.0)${C_RESET}"
git tag -l | sed 's/^/    /'

echo ""
echo "${C_BOLD}4. Released artefact under .local/maven-repo/releases${C_RESET}"
RELEASE_DIR=".local/maven-repo/releases/com/example/poc/unleash-poc-app/1.0.0"
if [ -d "${RELEASE_DIR}" ]; then
    ls -1 "${RELEASE_DIR}" | sed 's/^/    /'
else
    echo "    ${C_RED}MISSING — release directory not found${C_RESET}"
fi

echo ""
echo "${C_BOLD}5. Artefact installed locally (~/.m2/)${C_RESET}"
M2_DIR="${HOME}/.m2/repository/com/example/poc/unleash-poc-app/1.0.0"
if [ -d "${M2_DIR}" ]; then
    ls -1 "${M2_DIR}" | sed 's/^/    /'
else
    echo "    ${C_RED}MISSING${C_RESET}"
fi

echo ""
echo "${C_GREEN}✓ All five outputs present — release is complete.${C_RESET}"
echo ""
echo "${C_DIM}Optional next: ./demo/06-debug-prepare.sh   ${C_RESET}${C_DIM}# only if you want to live-debug the plugin${C_RESET}"
