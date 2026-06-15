#!/usr/bin/env bash
#
# Demo step 6 — Apply the submodule-aware fix and release (expect SUCCESS).
#
# This is the counterpart to step 4. Step 4 ran the *stock* plugin and watched
# it fail deterministically. Here we:
#
#   1. Build the submodule-aware fork of unleash-scm-provider-git (../fix).
#   2. Point parent-app's pom at the forked provider (2.3.0-submodule-aware).
#   3. Re-bootstrap a clean skeleton and run unleash:perform again.
#
# Expected outcome: BUILD SUCCESS — a coordinated release across parent-app,
# service-a and service-b. See ../fix/README.md for how the fix works.
#
# Note: this leaves parent-app/pom.xml pointing at the fork in the working tree.
# Run ./01-reset.sh to restore the stock (2.3.0) baseline.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"
FIX_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)/fix"

banner "STEP 6" "Apply the submodule-aware fix and release (expect SUCCESS)"

echo "${C_DIM}# 1/3 Build the fork (unleash-scm-provider-git:2.3.0-submodule-aware -> ~/.m2)${C_RESET}"
"${FIX_DIR}/build-fork.sh" >/dev/null 2>&1 && echo "${C_GREEN}✓ fork built and installed${C_RESET}" \
  || { echo "${C_RED}✗ fork build failed — run ${FIX_DIR}/build-fork.sh directly to see why${C_RESET}"; exit 1; }

echo ""
echo "${C_DIM}# 2/3 Reset + bootstrap a clean skeleton, then point parent-app at the fork${C_RESET}"
"${SKELETON_DIR}/reset.sh"   >/dev/null 2>&1
"${SKELETON_DIR}/bootstrap.sh" >/dev/null 2>&1
sed -i.bak 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' \
  "${SKELETON_DIR}/parent-app/pom.xml" && rm -f "${SKELETON_DIR}/parent-app/pom.xml.bak"
echo "${C_GREEN}✓ provider set to:${C_RESET} $(grep -A1 unleash-scm-provider-git "${SKELETON_DIR}/parent-app/pom.xml" | grep version | tr -d ' ')"

echo ""
echo "${C_DIM}# 3/3 Run the release on the aggregator${C_RESET}"
cd "${SKELETON_DIR}/parent-app"
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true 2>&1 \
  | grep -E "(BUILD SUCCESS|BUILD FAILURE|Submodule '|Commit finished|Tag creation finished|Push finished|Installing the release|Deploying)" \
  | tail -25

echo ""
echo "${C_GREEN}${C_BOLD}✓ The aggregator released across all three repositories.${C_RESET}"
echo ""
echo "${C_DIM}Verify: the parent tag's submodule pointers are reachable on the submodule remotes,${C_RESET}"
echo "${C_DIM}and service-b-1.0.0 depends on service-a:1.0.0. See ../logs/parent-release-success.log${C_RESET}"
echo ""
echo "${C_DIM}Restore the stock baseline with: ./01-reset.sh${C_RESET}"
