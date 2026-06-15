#!/usr/bin/env bash
#
# Demo step 3 — Sanity check.
#
# Runs `mvn -B clean deploy` to publish the SNAPSHOT artefact to the
# local Maven repository. This is a non-negotiable pre-flight: if a
# regular deploy doesn't work, the release plugin (which calls deploy
# internally) cannot work either.
#
# Why we do this BEFORE running unleash:
#   - Catches misconfiguration cheaply, before unleash has rewritten
#     pom.xml or created Git tags.
#   - Demonstrates that the local Maven repository accepts uploads —
#     i.e. the file-based "Nexus replacement" is wired correctly.
#
# Expected outcome: BUILD SUCCESS + a SNAPSHOT jar visible under
# .local/maven-repo/snapshots/...

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 3" "Sanity check — does mvn deploy work at all?"

echo "${C_DIM}# Publishing the SNAPSHOT to verify the local infrastructure${C_RESET}"
echo ""

cd "${PROJECT_DIR}"

echo "  ${C_DIM}\$${C_RESET} mvn -B clean deploy"
echo ""

mvn -B clean deploy 2>&1 | tail -8

echo ""

ARTIFACT_DIR=".local/maven-repo/snapshots/com/example/poc/unleash-poc-app/1.0.0-SNAPSHOT"
if [ -d "${ARTIFACT_DIR}" ]; then
    echo "${C_GREEN}✓ SNAPSHOT artifact deployed.${C_RESET}"
    echo "  ${C_DIM}contents:${C_RESET}"
    ls -1 "${ARTIFACT_DIR}" | grep -E '\.(jar|pom)$|metadata' | sed 's/^/    /'
else
    echo "${C_RED}✗ Expected snapshot directory not found at ${ARTIFACT_DIR}${C_RESET}" >&2
    exit 1
fi

echo ""
echo "${C_DIM}Next: ./demo/04-release.sh${C_RESET}"
