#!/usr/bin/env bash
#
# Demo step 4 — The actual release.
#
# Runs `mvn -B unleash:perform` — the single command that:
#   1. Verifies all reactor projects are at -SNAPSHOT versions
#   2. Calculates: 1.0.0-SNAPSHOT → release 1.0.0 → next 1.0.1-SNAPSHOT
#   3. Stores SCM revision (rollback anchor)
#   4. Rewrites pom.xml: SNAPSHOT → release version
#   5. Builds the release artefact
#   6. Creates Git tag 1.0.0
#   7. Deploys jar+pom to the local Maven "Nexus" repo
#   8. Rewrites pom.xml again: release → next SNAPSHOT
#   9. Pushes both commits and the tag to the bare remote
#
# All in ONE Maven JVM — no fork-and-relaunch as in maven-release-plugin.
#
# The MAVEN_OPTS --add-opens flags are required because unleash bundles
# Weld 2.3.3 (2016) which does reflective access blocked on Java 17+.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 4" "Run the release with unleash:perform"

echo "${C_DIM}# unleash:perform = bump version + tag + build + deploy + bump again + push${C_RESET}"
echo ""

cd "${PROJECT_DIR}"

echo "  ${C_DIM}\$${C_RESET} MAVEN_OPTS=\"--add-opens ...\" mvn -B unleash:perform"
echo ""

MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true 2>&1 \
  | grep -E "^\[INFO\] [0-9]+:[0-9]+:[0-9]+|BUILD (SUCCESS|FAILURE)" \
  | tail -20

echo ""
echo "${C_GREEN}✓ Release complete (BUILD SUCCESS).${C_RESET}"
echo ""
echo "${C_DIM}Next: ./demo/05-verify.sh${C_RESET}"
