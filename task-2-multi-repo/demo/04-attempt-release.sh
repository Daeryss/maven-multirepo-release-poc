#!/usr/bin/env bash
#
# Demo step 4 — Attempt the multi-repo release.
#
# Runs `mvn -B unleash:perform` on parent-app and lets it fail. The
# expected failure mode is documented in ANALYSIS.md:
#
#   1. Maven reactor builds service-a, service-b, parent-app — fine.
#   2. unleash creates Git tag 1.0.0 in parent-app — fine.
#   3. unleash bumps pom.xml of every module to next-SNAPSHOT — fine.
#   4. unleash asks JGit to commit those pom.xml files into parent-app's
#      index — JGit refuses with:
#
#         JGitInternalException: Entry not found by path: service-a/pom.xml
#
#      because parent-app's tree has a submodule pointer at "service-a",
#      not a tracked file.
#
#   5. unleash's rollback machinery deletes the tag and reverts the
#      release-version commit on parent-app.
#
# This script does NOT exit with an error code on the unleash failure —
# the failure IS the demo. It exits cleanly so the next demo step can run.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 4" "Run unleash on the aggregator (expect FAILURE)"

echo "${C_DIM}# We expect a deterministic JGit error at the setDevVersion step${C_RESET}"
echo "${C_DIM}# followed by automatic rollback of the parent's tag and commit${C_RESET}"
echo ""

cd "${SKELETON_DIR}/parent-app"

echo "  ${C_DIM}\$${C_RESET} MAVEN_OPTS=\"--add-opens ...\" mvn -B unleash:perform"
echo ""

# We grep for the most informative lines and let mvn run to completion
# (which here means: workflow throws, rollback runs, BUILD FAILURE).
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true 2>&1 \
  | grep -E "(SUCCESS$|FAILURE|setDevVersion|JGitInternalException|Entry not found|Rolling back|Deleting Git tag|Tagging local|Updating project modules|Service [AB])" \
  | tail -25 \
  || true

echo ""
echo "${C_RED}✗ As expected: BUILD FAILURE.${C_RESET}"
echo ""
echo "${C_BOLD}Key error line${C_RESET} (the heart of the multi-repo problem):"
echo ""
echo "    ${C_RED}JGitInternalException: Entry not found by path: service-a/pom.xml${C_RESET}"
echo ""
echo "${C_DIM}Next: ./demo/05-verify-rollback.sh${C_RESET}"
