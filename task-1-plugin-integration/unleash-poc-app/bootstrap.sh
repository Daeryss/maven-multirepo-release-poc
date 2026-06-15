#!/usr/bin/env bash
#
# Bootstrap script for unleash-poc-app.
#
# Creates the local file-based Git remote and Maven repository under .local/
# so that `mvn unleash:perform` can run without depending on any external
# infrastructure (no GitHub / no Nexus).
#
# Usage: ./bootstrap.sh
#
# After bootstrap, run:
#   git remote remove origin 2>/dev/null || true
#   git remote add origin "file://$(pwd)/.local/remote/unleash-poc-app.git"
#   git push -u origin main
#
#   MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
#               --add-opens java.base/java.util=ALL-UNNAMED \
#               --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
#     mvn -B unleash:perform -DenableLogTimestamps=true

set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LOCAL_DIR="${PROJECT_DIR}/.local"
REMOTE_DIR="${LOCAL_DIR}/remote/unleash-poc-app.git"
MAVEN_REPO_DIR="${LOCAL_DIR}/maven-repo"

echo "[bootstrap] Project directory: ${PROJECT_DIR}"
echo "[bootstrap] Creating .local/ structure..."

mkdir -p "${LOCAL_DIR}/remote"
mkdir -p "${MAVEN_REPO_DIR}/releases"
mkdir -p "${MAVEN_REPO_DIR}/snapshots"

if [ ! -d "${REMOTE_DIR}" ]; then
    echo "[bootstrap] Initializing bare Git repository at ${REMOTE_DIR}"
    git init --bare --initial-branch=main "${REMOTE_DIR}" >/dev/null
else
    echo "[bootstrap] Bare Git repository already exists at ${REMOTE_DIR}"
fi

echo ""
echo "[bootstrap] Done. Layout:"
echo "  ${LOCAL_DIR}/"
echo "  ├── remote/unleash-poc-app.git    ← bare Git remote"
echo "  └── maven-repo/"
echo "      ├── releases/                 ← releases (immutable)"
echo "      └── snapshots/                ← snapshots (mutable)"
echo ""
echo "[bootstrap] Next steps:"
echo ""
echo "  # 1. Wire the local clone to the bare remote:"
echo "  git remote remove origin 2>/dev/null || true"
echo "  git remote add origin \"file://\${PWD}/.local/remote/unleash-poc-app.git\""
echo "  git push -u origin main"
echo ""
echo "  # 2. Validate that mvn deploy works (sanity check before unleash):"
echo "  mvn -B clean deploy"
echo ""
echo "  # 3. Run unleash release. The --add-opens flags are required because the"
echo "  #    plugin uses Weld 2.3.3 (2016) which relies on reflective access that"
echo "  #    Java 17+ blocks by default."
echo "  MAVEN_OPTS=\"--add-opens java.base/java.lang=ALL-UNNAMED \\"
echo "              --add-opens java.base/java.util=ALL-UNNAMED \\"
echo "              --add-opens java.base/java.lang.reflect=ALL-UNNAMED\" \\"
echo "    mvn -B unleash:perform -DenableLogTimestamps=true"
echo ""
