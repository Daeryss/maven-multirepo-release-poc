#!/usr/bin/env bash
#
# Bootstrap script for the multi-repo PoC.
#
# Re-creates the local file-based bare Git remotes (.local/remote/*.git) and
# the local Maven repository (.local/maven-repo/), and rewires every working
# copy to its bare remote using whatever absolute path the user actually has.
#
# Necessary because .gitmodules in a checked-out copy still references the
# original author's filesystem paths; a clean clone cannot work without this
# re-bootstrap.
#
# Usage:
#   cd task-2-multi-repo/skeleton
#   ./bootstrap.sh
#
# Then:
#   cd parent-app
#   MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
#               --add-opens java.base/java.util=ALL-UNNAMED \
#               --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
#     mvn -B unleash:perform -DenableLogTimestamps=true
#
# Expected outcome: the deterministic JGit failure documented in ANALYSIS.md.

set -euo pipefail

SKELETON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL_DIR="${SKELETON_DIR}/.local"

# Color codes — only when stdout is a TTY (so log files stay clean).
if [ -t 1 ]; then
    C_CYAN=$'\033[1;36m'
    C_YELLOW=$'\033[1;33m'
    C_BOLD=$'\033[1m'
    C_RESET=$'\033[0m'
else
    C_CYAN=''
    C_YELLOW=''
    C_BOLD=''
    C_RESET=''
fi

echo "[bootstrap] Skeleton root: ${SKELETON_DIR}"

# 1. Bare remotes
mkdir -p "${LOCAL_DIR}/remote"
mkdir -p "${LOCAL_DIR}/maven-repo/releases"
mkdir -p "${LOCAL_DIR}/maven-repo/snapshots"

for svc in parent-app service-a service-b; do
    REMOTE="${LOCAL_DIR}/remote/${svc}.git"
    if [ ! -d "${REMOTE}" ]; then
        echo "[bootstrap] Creating bare remote for ${svc}"
        git init --bare --initial-branch=main "${REMOTE}" >/dev/null
    fi
done

# 2. Init service-a and service-b working copies, push to their bare
GIT_USER_EMAIL="imiftakhov@protonmail.com"
GIT_USER_NAME="Ilias Miftakhov"

for svc in service-a service-b; do
    cd "${SKELETON_DIR}/${svc}"
    if [ ! -d ".git" ]; then
        echo "[bootstrap] Initialising ${svc} working repo"
        git init -b main -q
        git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" add . >/dev/null
        git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" commit -m "Initial ${svc}" -q
        git remote add origin "file://${LOCAL_DIR}/remote/${svc}.git"
        git push -u origin main 2>&1 | tail -1
    else
        echo "[bootstrap] ${svc} already initialised, skipping."
    fi
done

# 3. Init parent-app with submodules pointing at the local bare remotes
cd "${SKELETON_DIR}/parent-app"
if [ ! -d ".git" ]; then
    echo "[bootstrap] Initialising parent-app working repo with submodules"
    # Drop the "ghost" service-a/ and service-b/ directories that ship in this
    # repo so that `git submodule add` can re-create them as real submodules.
    rm -rf service-a service-b .gitmodules

    git init -b main -q
    git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" add . >/dev/null
    git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" commit -m "Initial parent-app" -q
    git remote add origin "file://${LOCAL_DIR}/remote/parent-app.git"

    git -c protocol.file.allow=always submodule add "file://${LOCAL_DIR}/remote/service-a.git" service-a
    git -c protocol.file.allow=always submodule add "file://${LOCAL_DIR}/remote/service-b.git" service-b
    git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" commit -m "Add service-a and service-b as submodules" -q
    git push -u origin main 2>&1 | tail -1
else
    echo "[bootstrap] parent-app already initialised, skipping."
fi

echo ""
echo "[bootstrap] Done. Layout:"
cd "${SKELETON_DIR}"
ls -la "${LOCAL_DIR}/remote"
echo ""
echo "${C_BOLD}[bootstrap] parent-app submodule status:${C_RESET}"
cd "${SKELETON_DIR}/parent-app"
# Highlight the submodule status output in cyan so it stands out during demos.
# We capture and reprint with color rather than piping through sed so the
# layout (leading space / +/- markers) stays exact.
while IFS= read -r line; do
    printf "%s%s%s\n" "${C_CYAN}" "${line}" "${C_RESET}"
done < <(git submodule status)

echo ""
echo "[bootstrap] To reproduce the documented failure, now run:"
echo ""
echo "  cd ${SKELETON_DIR}/parent-app"
echo "  MAVEN_OPTS=\"--add-opens java.base/java.lang=ALL-UNNAMED \\"
echo "              --add-opens java.base/java.util=ALL-UNNAMED \\"
echo "              --add-opens java.base/java.lang.reflect=ALL-UNNAMED\" \\"
echo "    mvn -B unleash:perform -DenableLogTimestamps=true"
echo ""
echo "Compare what you see with task-2-multi-repo/logs/parent-release-attempt.log"
