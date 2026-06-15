#!/usr/bin/env bash
#
# Reset script for unleash-poc-app.
#
# Brings the project back to a clean "pre-release" baseline so the full
# release cycle (or a debug session) can be re-run from scratch:
#
#   1. Removes derived state: .local/ (bare remote + Maven repo),
#      target/ (build output), .git/ (inner working repo).
#   2. Restores pom.xml to its canonical 1.0.0-SNAPSHOT version stored in
#      the outer Git repository (maven-multirepo-release-poc).
#   3. Re-runs bootstrap.sh to recreate the local infrastructure.
#   4. Re-initialises the inner Git working repo and pushes the initial
#      commit to the local bare remote.
#
# Use this whenever you want to test the release cycle "as a reviewer
# who just cloned the repository would" — no leftover state from prior
# experiments interferes.
#
# Usage: ./reset.sh

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTER_REPO_ROOT="$(cd "${PROJECT_DIR}/../.." && pwd)"
POM_RELATIVE_PATH="task-1-plugin-integration/unleash-poc-app/pom.xml"

GIT_USER_EMAIL="imiftakhov@protonmail.com"
GIT_USER_NAME="Ilias Miftakhov"

cd "${PROJECT_DIR}"

echo "[reset] Removing derived state (.local/, target/, .git/)..."
rm -rf .local target .git

echo "[reset] Restoring pom.xml from outer Git repository..."
if [ ! -d "${OUTER_REPO_ROOT}/.git" ]; then
    echo "[reset] ERROR: Outer Git repository not found at ${OUTER_REPO_ROOT}" >&2
    echo "[reset] Cannot restore pom.xml. Aborting." >&2
    exit 1
fi
( cd "${OUTER_REPO_ROOT}" && git checkout HEAD -- "${POM_RELATIVE_PATH}" )

POM_VERSION=$(grep -m1 '<version>' "${PROJECT_DIR}/pom.xml" | sed -E 's|.*<version>(.*)</version>.*|\1|')
echo "[reset] pom.xml version after restore: ${POM_VERSION}"
if [ "${POM_VERSION}" != "1.0.0-SNAPSHOT" ]; then
    echo "[reset] WARNING: expected 1.0.0-SNAPSHOT, got ${POM_VERSION}" >&2
    echo "[reset]          Outer repo's HEAD might not be on the canonical baseline." >&2
fi

echo "[reset] Re-running bootstrap.sh..."
./bootstrap.sh

echo "[reset] Initialising inner Git working repository..."
git init -b main -q
git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" add . >/dev/null
git -c user.email="${GIT_USER_EMAIL}" -c user.name="${GIT_USER_NAME}" \
    commit -m "Initial POC for unleash debug/release session" -q
git remote add origin "file://${PROJECT_DIR}/.local/remote/unleash-poc-app.git"
git push -u origin main 2>&1 | tail -1

echo ""
echo "[reset] Done. Final state:"
echo "  pom version : $(grep -m1 '<version>' pom.xml | sed -E 's|.*<version>(.*)</version>.*|\1|')"
echo "  inner git   : $(git log --oneline | head -1)"
echo "  bare remote : ${PROJECT_DIR}/.local/remote/unleash-poc-app.git"
echo "  maven repo  : ${PROJECT_DIR}/.local/maven-repo/{releases,snapshots}"
echo ""
echo "Ready for:"
echo "  mvn -B clean deploy   (sanity check)"
echo "  mvn -B unleash:perform -DenableLogTimestamps=true   (full release)"
echo "  mvnDebug -B unleash:perform -DenableLogTimestamps=true   (with JDWP @ 8000)"
echo ""
echo "Don't forget the MAVEN_OPTS for unleash on Java 17+:"
echo "  --add-opens java.base/java.lang=ALL-UNNAMED"
echo "  --add-opens java.base/java.util=ALL-UNNAMED"
echo "  --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
