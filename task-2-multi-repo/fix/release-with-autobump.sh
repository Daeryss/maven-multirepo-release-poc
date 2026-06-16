#!/usr/bin/env bash
#
# Auto-bump release (scope #8), in one command.
#
# If a previous release deployed (burned) the target version, this wrapper bumps
# past it automatically: (1) a preflight rewrites every POM to the next free
# version, then (2) a fresh unleash:perform releases it. The bump must happen in a
# separate phase because unleash reads versions from the reactor model built at
# JVM start. (burnGuard still guards the release itself as a safety net.)
#
# Usage:  ./release-with-autobump.sh [parent-app-dir]
#         (defaults to the current directory; expects the fork + publish-steps jar
#          already wired into the POM)

set -euo pipefail
FIX_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="${1:-$PWD}"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"

echo "[release-with-autobump] Phase 1/2 — auto-bumping past any burned version (preflight, no release)…"
( cd "${APP}" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dworkflow="${FIX_DIR}/autobump-workflow" )

echo "[release-with-autobump] Phase 2/2 — releasing…"
( cd "${APP}" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${FIX_DIR}/atomic-workflow" )

echo "[release-with-autobump] Done."
