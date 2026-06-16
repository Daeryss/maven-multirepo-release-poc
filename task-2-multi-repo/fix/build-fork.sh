#!/usr/bin/env bash
#
# Builds the submodule-aware fork of unleash-scm-provider-git and installs it
# into the local Maven repository (~/.m2) so the multi-repo PoC can consume it.
#
# What it does:
#   1. Clones the upstream provider at its 2.3.0 release tag.
#   2. Applies submodule-aware-commit.patch (the fix — see README.md).
#   3. Builds and installs com.itemis.maven.plugins:unleash-scm-provider-git:2.3.0-submodule-aware
#
# The patch itself bumps the artifact version to 2.3.0-submodule-aware and the
# Java source/target to 1.8 (the upstream 1.6 is rejected by modern javac), so
# no extra Maven flags are needed for those.
#
# Usage:  ./build-fork.sh
# Requires: git, mvn, a JDK (tested on Java 21), network access to GitHub + Maven Central.

set -euo pipefail

FIX_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${FIX_DIR}/.build"
UPSTREAM="https://github.com/shillner/unleash-scm-provider-git"
TAG="2.3.0"

echo "[build-fork] Clean build dir: ${BUILD_DIR}"
rm -rf "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo "[build-fork] Cloning ${UPSTREAM} @ ${TAG}"
git clone --depth 1 --branch "${TAG}" "${UPSTREAM}" "${BUILD_DIR}/unleash-scm-provider-git" >/dev/null 2>&1

echo "[build-fork] Applying submodule-aware-commit.patch"
git -C "${BUILD_DIR}/unleash-scm-provider-git" apply "${FIX_DIR}/submodule-aware-commit.patch"

echo "[build-fork] Building and installing the fork into ~/.m2"
( cd "${BUILD_DIR}/unleash-scm-provider-git" \
  && mvn -q -DskipTests -Dgpg.skip=true -Dmaven.javadoc.skip=true install )

# The atomic-publish workflow steps live in a SEPARATE jar (they must not be in
# the provider jar — the framework loads the provider into a synthetic Weld
# archive, so a beans.xml there would double-register the steps). Build it too.
echo "[build-fork] Building and installing the atomic-publish steps jar into ~/.m2"
( cd "${FIX_DIR}/publish-steps" && mvn -q -DskipTests install )

echo ""
echo "[build-fork] Done. Installed:"
echo "  com.itemis.maven.plugins:unleash-scm-provider-git:2.3.0-submodule-aware"
echo "  com.example.unleash:unleash-multirepo-publish-steps:1.0.0"
echo ""
echo "The skeleton ships pointing at the STOCK provider (2.3.0) so the default"
echo "demo reproduces the failure. To run a GREEN release with this fork, point"
echo "parent-app at it and run unleash:perform — or just use the demo step that"
echo "does both for you:"
echo ""
echo "  ../demo/06-apply-fix-and-release.sh"
echo ""
echo "Manual equivalent:"
echo "  cd ../skeleton && ./bootstrap.sh"
echo "  sed -i.bak 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' parent-app/pom.xml && rm -f parent-app/pom.xml.bak"
echo "  cd parent-app && MAVEN_OPTS=\"--add-opens java.base/java.lang=ALL-UNNAMED \\"
echo "                --add-opens java.base/java.util=ALL-UNNAMED \\"
echo "                --add-opens java.base/java.lang.reflect=ALL-UNNAMED\" \\"
echo "    mvn -B unleash:perform"
