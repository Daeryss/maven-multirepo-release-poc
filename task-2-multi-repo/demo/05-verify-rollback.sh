#!/usr/bin/env bash
#
# Demo step 5 — Inspect the rollback at three different layers.
#
# unleash's rollback claims to undo the release. Closer inspection
# shows the rollback succeeds at the parent's history level (L1) but
# leaves leftover state at two other layers (L2, L3). This script
# walks through all three.
#
# The three layers:
#   L1 — Parent commits + tags  : ✅ rolled back cleanly
#   L2 — Parent staging area    : ⚠ staged 1.0.1-SNAPSHOT survives,
#                                  invisible to `git diff HEAD` but a
#                                  trap for `git commit -am`
#   L3 — Submodule working trees: 🔴 versions restored, but XML format
#                                  irreversibly modified by parse-and-
#                                  serialize cycle, AND submodule SCM
#                                  context is unreachable from parent's
#                                  rollback hooks
#
# This step is the strongest evidence that submodule support requires
# architectural changes (see REQUIREMENTS.md Feature 5) — not just
# better commit message wording or extra workflow hooks.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 5" "Three layers of rollback — what's actually clean?"

cd "${SKELETON_DIR}/parent-app"

echo "${C_BOLD}${C_GREEN}L1 — Parent's history (commits, tags)${C_RESET}"
echo ""
echo "  ${C_DIM}\$${C_RESET} git log --oneline"
git log --oneline | sed 's/^/    /'
echo ""
echo "  ${C_DIM}\$${C_RESET} git tag -l"
TAGS=$(git tag -l)
if [ -z "${TAGS}" ]; then
    echo "    ${C_GREEN}(empty — tag 1.0.0 was deleted by rollback ✓)${C_RESET}"
else
    echo "    ${C_RED}${TAGS}${C_RESET}"
fi
echo ""
echo "  ${C_GREEN}✓ L1 clean — release commit gone, tag gone.${C_RESET}"

echo ""
echo "${C_BOLD}${C_YELLOW}L2 — Parent's staging area${C_RESET}"
echo ""
echo "  ${C_DIM}\$${C_RESET} git status -s"
git status -s | sed 's/^/    /'
echo ""
echo "  ${C_DIM}\$${C_RESET} git diff --staged HEAD -- pom.xml"
git diff --staged HEAD -- pom.xml | head -10 | sed 's/^/    /'
echo ""
echo "  ${C_YELLOW}⚠ L2 incomplete${C_RESET}: staged area still contains 1.0.1-SNAPSHOT."
echo "    \`git diff HEAD\` shows nothing (because working-tree change cancels"
echo "    out the staged change), but a careless \`git commit -am\` would"
echo "    commit the stale staged content."

echo ""
echo "${C_BOLD}${C_RED}L3 — Submodule working trees${C_RESET}"
echo ""
for svc in service-a service-b; do
    echo "  ${C_DIM}\$${C_RESET} cd ${svc} && git diff HEAD -- pom.xml"
    cd "${svc}"
    DIFF=$(git diff HEAD -- pom.xml)
    if [ -z "${DIFF}" ]; then
        echo "    ${C_GREEN}(no diff)${C_RESET}"
    else
        echo "${DIFF}" | head -8 | sed 's/^/    /'
    fi
    cd ..
    echo ""
done

echo "  ${C_RED}🔴 L3 incomplete${C_RESET}: versions restored ✓ but XML format changed"
echo "    irreversibly by unleash's DOM parse-and-serialize cycle."
echo "    Parent's rollback hooks have no SCM context inside submodules"
echo "    — architecturally unreachable. This is what REQUIREMENTS.md"
echo "    Feature 5 (\"Submodule-pointer rollback hooks\") is for."

echo ""
echo "${C_BOLD}Summary table${C_RESET}"
echo ""
printf "    %-32s | %s\n" "Layer" "Status"
printf "    %-32s | %s\n" "$(printf -- '-%.0s' {1..32})" "$(printf -- '-%.0s' {1..40})"
printf "    %-32s | ${C_GREEN}clean ✓${C_RESET}\n"               "L1 — Parent commits + tags"
printf "    %-32s | ${C_YELLOW}staged 1.0.1-SNAPSHOT survives${C_RESET}\n" "L2 — Parent staging area"
printf "    %-32s | ${C_RED}format diff + arch unreachable${C_RESET}\n"   "L3 — Submodule working trees"

echo ""
echo "${C_DIM}Demo complete. See ANALYSIS.md and REQUIREMENTS.md for full detail.${C_RESET}"
