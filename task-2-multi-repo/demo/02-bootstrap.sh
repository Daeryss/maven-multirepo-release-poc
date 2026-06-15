#!/usr/bin/env bash
#
# Demo step 2 — Bootstrap the multi-repo skeleton.
#
# Sets up the entire fictional multi-repo layout locally:
#
#   .local/remote/parent-app.git    ← bare Git repo, parent's "GitHub remote"
#   .local/remote/service-a.git     ← bare Git repo, service-a's "GitHub remote"
#   .local/remote/service-b.git     ← bare Git repo, service-b's "GitHub remote"
#   .local/maven-repo/{releases,snapshots}/  ← file-based "Nexus replacement"
#
# Then for each working copy:
#   - service-a, service-b: git init, commit, push to their bare remote
#   - parent-app: git init, commit, then re-add service-a and service-b
#                  as REAL Git submodules pointing at the bare remotes
#
# The result mirrors the invesdwin-oss layout in miniature: an aggregator
# project whose modules live in independent Git repositories.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 2" "Bootstrap multi-repo skeleton"

echo "${C_DIM}# Creates 3 bare repos, initialises 3 working copies, wires submodules${C_RESET}"
echo ""

cd "${SKELETON_DIR}"
./bootstrap.sh

echo ""
echo "${C_GREEN}✓ Multi-repo skeleton ready.${C_RESET}"
echo ""
echo "${C_BOLD}Note the SHA pointers above.${C_RESET} Those two SHAs are the"
echo "${C_BOLD}entire content${C_RESET} parent-app stores about its submodules — not the"
echo "files. From parent-app's Git tree perspective, ${C_YELLOW}service-a/pom.xml${C_RESET}"
echo "${C_BOLD}does not exist as a file${C_RESET}; only the pointer does."
echo "That gap is what step 4 will demonstrate failing."
echo ""
echo "${C_DIM}Next: ./demo/03-show-structure.sh${C_RESET}"
