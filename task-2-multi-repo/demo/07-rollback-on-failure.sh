#!/usr/bin/env bash
#
# Demo step 7 — Roll back a *failed* multi-repo release.
#
# Step 6 showed the happy path. This one shows the compensation path: we inject
# a failure AFTER the submodule release commits have already been made and pushed
# (a deploy failure — think "Nexus rejected the upload"), and watch the fix roll
# the submodules back to their pre-release state.
#
# What it does:
#   1. Build the fork and point parent-app at it (as in step 6).
#   2. Record each submodule remote's pre-release HEAD.
#   3. Make the release Maven repo read-only so the deploy step fails.
#   4. Run unleash:perform — it commits+pushes the submodules, then fails on
#      deploy, then the rollback chain resets each submodule (local + remote)
#      back to its pre-release revision and deletes the parent tag.
#   5. Verify the submodule remotes and the parent tag are back to square one.
#
# Restore the stock baseline afterwards with ./01-reset.sh.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"
FIX_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)/fix"
REL_REPO="${SKELETON_DIR}/.local/maven-repo/releases"

banner "STEP 7" "Roll back a failed release (inject a deploy failure)"

echo "${C_DIM}# 1/4 Build the fork + point parent-app at it${C_RESET}"
"${FIX_DIR}/build-fork.sh" >/dev/null 2>&1 || { echo "${C_RED}✗ fork build failed${C_RESET}"; exit 1; }
"${SKELETON_DIR}/reset.sh"     >/dev/null 2>&1
"${SKELETON_DIR}/bootstrap.sh" >/dev/null 2>&1
sed -i.bak 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' \
  "${SKELETON_DIR}/parent-app/pom.xml" && rm -f "${SKELETON_DIR}/parent-app/pom.xml.bak"
echo "${C_GREEN}✓ ready${C_RESET}"

echo ""
echo "${C_DIM}# 2/4 Pre-release submodule remote HEADs${C_RESET}"
SA_PRE="$(git --git-dir="${SKELETON_DIR}/.local/remote/service-a.git" rev-parse main)"
SB_PRE="$(git --git-dir="${SKELETON_DIR}/.local/remote/service-b.git" rev-parse main)"
echo "  service-a: ${SA_PRE}"
echo "  service-b: ${SB_PRE}"

echo ""
echo "${C_DIM}# 3/4 Inject failure: make the release Maven repo read-only${C_RESET}"
chmod -R 555 "${REL_REPO}"
echo "${C_YELLOW}  ${REL_REPO} is now read-only — the deploy step will fail.${C_RESET}"

echo ""
echo "${C_DIM}# 4/4 Run the release (expect FAILURE, then rollback)${C_RESET}"
(
  cd "${SKELETON_DIR}/parent-app"
  MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
              --add-opens java.base/java.util=ALL-UNNAMED \
              --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
    mvn -B unleash:perform -DenableLogTimestamps=true 2>&1
) | grep -E "(Submodule '.*' (committed|pushed)|Failed to deploy|Rolling back|Reverting Git commits|Rolled back submodule|Deleting Git tag|BUILD FAILURE)" \
  | tail -25
chmod -R 755 "${REL_REPO}" 2>/dev/null || true

echo ""
echo "${C_BOLD}Verification — everything back to pre-release:${C_RESET}"
SA_POST="$(git --git-dir="${SKELETON_DIR}/.local/remote/service-a.git" rev-parse main)"
SB_POST="$(git --git-dir="${SKELETON_DIR}/.local/remote/service-b.git" rev-parse main)"
[ "${SA_POST}" = "${SA_PRE}" ] && echo "  ${C_GREEN}✓ service-a remote restored${C_RESET} (${SA_POST})" \
                               || echo "  ${C_RED}✗ service-a remote NOT restored${C_RESET} (${SA_POST})"
[ "${SB_POST}" = "${SB_PRE}" ] && echo "  ${C_GREEN}✓ service-b remote restored${C_RESET} (${SB_POST})" \
                               || echo "  ${C_RED}✗ service-b remote NOT restored${C_RESET} (${SB_POST})"
if [ -z "$(git --git-dir="${SKELETON_DIR}/.local/remote/parent-app.git" tag -l)" ]; then
  echo "  ${C_GREEN}✓ parent tag 1.0.0 deleted${C_RESET}"
else
  echo "  ${C_RED}✗ parent tag still present${C_RESET}"
fi

echo ""
echo "${C_DIM}A failed multi-repo release left no partial state behind. Restore with ./01-reset.sh${C_RESET}"
