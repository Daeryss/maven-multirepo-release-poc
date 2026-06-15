#!/usr/bin/env bash
#
# Demo step 3 — Visualise "Maven view vs Git view".
#
# Displays the skeleton from two angles to make the structural mismatch
# concrete BEFORE the failure happens:
#
#   - Maven sees: parent-app is an aggregator, with <modules> = service-a,
#     service-b. To Maven these look like ordinary nested directories.
#
#   - Git sees: parent-app's tree at the location "service-a" contains
#     a submodule pointer (mode 160000) — NOT a directory, NOT a file.
#     Same for service-b.
#
# This step prints both views side by side. Once you understand the gap,
# the JGit error message in step 4 explains itself.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 3" "What Maven sees vs. what Git sees"

cd "${SKELETON_DIR}/parent-app"

echo "${C_BOLD}Maven sees the reactor:${C_RESET}  ${C_DIM}# from <modules> in pom.xml${C_RESET}"
echo ""
grep -A4 '<modules>' pom.xml | head -8 | sed 's/^/    /'

echo ""
echo "${C_BOLD}Git sees the parent-app tree:${C_RESET}  ${C_DIM}# git ls-tree HEAD${C_RESET}"
echo ""
git ls-tree HEAD | grep -E "(160000|service-)" | while IFS= read -r line; do
    if echo "${line}" | grep -q "160000"; then
        echo "    ${C_YELLOW}${line}${C_RESET}"
    else
        echo "    ${line}"
    fi
done

echo ""
echo "${C_BOLD}Submodule status:${C_RESET}  ${C_DIM}# git submodule status${C_RESET}"
echo ""
git submodule status | sed 's/^/    /'

echo ""
echo "${C_BOLD}Conclusion${C_RESET}"
echo ""
echo "  The lines marked ${C_YELLOW}160000${C_RESET} are NOT files. They are commit-pointer"
echo "  entries to other Git repositories. Any Git command operating on"
echo "  parent-app's index will see them as opaque pointers, not as the"
echo "  pom.xml files unleash needs to commit."
echo ""
echo "${C_DIM}Next: ./demo/04-attempt-release.sh${C_RESET}"
