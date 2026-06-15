#!/usr/bin/env bash
#
# Demo step 2 — Setup local infrastructure.
#
# Creates the two pieces of "infrastructure" the release will use:
#   - .local/remote/unleash-poc-app.git    : a bare Git repository that
#                                            plays the role of the
#                                            project's GitHub remote
#   - .local/maven-repo/{releases,snapshots}/  : a file-based Maven
#                                            repository that plays the
#                                            role of Nexus
#
# Then it initialises the working repo, makes the initial commit, wires
# `origin` to the bare remote, and pushes — so the release process has a
# proper Git history to start from.
#
# After this step:
#   - mvn -B clean deploy  will publish to the local Maven repo
#   - mvn -B unleash:perform  will tag, deploy, and push to the bare remote

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=_lib.sh
source "${SCRIPT_DIR}/_lib.sh"

banner "STEP 2" "Setup local Git remote + Maven repository"

echo "${C_DIM}# Bootstrap creates the bare git repo and the file-based Maven repo${C_RESET}"
echo ""

cd "${PROJECT_DIR}"

echo "  ${C_DIM}\$${C_RESET} ./bootstrap.sh"
./bootstrap.sh | sed 's/^/    /'

echo ""
echo "${C_DIM}# Now wire the working repository to the bare remote and push${C_RESET}"
echo ""

GIT_USER_EMAIL="imiftakhov@protonmail.com"
GIT_USER_NAME="Ilias Miftakhov"

echo "  ${C_DIM}\$${C_RESET} git init -b main"
git init -b main -q

echo "  ${C_DIM}\$${C_RESET} git add . && git commit -m 'Initial POC'"
git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" add . >/dev/null
git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" \
    commit -m "Initial POC for unleash-maven-plugin evaluation" -q

echo "  ${C_DIM}\$${C_RESET} git remote add origin file://...local/remote/unleash-poc-app.git"
git remote add origin "file://$(pwd)/.local/remote/unleash-poc-app.git"

echo "  ${C_DIM}\$${C_RESET} git push -u origin main"
git push -u origin main 2>&1 | tail -1 | sed 's/^/    /'

echo ""
echo "${C_GREEN}✓ Local infrastructure ready.${C_RESET}"
echo "  Bare Git remote : ${C_CYAN}.local/remote/unleash-poc-app.git${C_RESET}"
echo "  Releases repo   : ${C_CYAN}.local/maven-repo/releases${C_RESET}"
echo "  Snapshots repo  : ${C_CYAN}.local/maven-repo/snapshots${C_RESET}"
echo "  Working tree    : 1 commit, pushed to origin"
echo ""
echo "${C_DIM}Next: ./demo/03-sanity-deploy.sh${C_RESET}"
