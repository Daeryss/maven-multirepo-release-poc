#!/usr/bin/env bash
#
# Per-module version policy release (scope #19), in one command.
#
# unleash reads each module's version from the reactor model Maven builds at JVM
# start, so per-module versions can't be set mid-run. This wrapper does it in two
# phases: (1) a preflight that rewrites the POMs from release-versions.yml, then
# (2) a fresh unleash:perform that releases the now per-module versions.
#
# Usage:  ./release-with-policy.sh [parent-app-dir]
#         (defaults to the current directory; expects release-versions.yml there
#          and the fork + publish-steps jar already wired into the POM)

set -euo pipefail
FIX_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="${1:-$PWD}"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"

echo "[release-with-policy] Phase 1/2 — applying per-module version policy (preflight, no release)…"
( cd "${APP}" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dworkflow="${FIX_DIR}/version-policy-workflow" )

echo "[release-with-policy] Phase 2/2 — releasing with the applied per-module versions…"
( cd "${APP}" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${FIX_DIR}/atomic-workflow" )

echo "[release-with-policy] Done."
