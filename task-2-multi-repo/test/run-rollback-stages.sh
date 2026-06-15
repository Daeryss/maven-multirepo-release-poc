#!/usr/bin/env bash
#
# Staged rollback test for the 4-service dependency graph:
#
#     service-a            (standalone)
#     service-b -> a
#     service-c -> a
#     service-d -> b       (transitive chain d -> b -> a)
#
# For each target service in a, b, c, d it injects a DEPLOY failure on exactly
# that service (by making only that artifact's directory read-only) and asserts
# that the rollback restores ALL FOUR submodule remotes to their pre-release
# revision and deletes the parent tag — regardless of how far the deploy got
# before failing.
#
# It also reports which artifacts were already deployed before the failure: those
# are immutable and are NOT un-deployed (that is the Feature 4/6 boundary — the
# git side is fully compensated, the artifact repository is not).
#
# Exits non-zero if any assertion fails.

set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SKELETON="${ROOT}/skeleton"
FIX="${ROOT}/fix"
REL_REPO="${SKELETON}/.local/maven-repo/releases"
GROUP="com/example/poc/multirepo"
POM="${SKELETON}/parent-app/pom.xml"
SERVICES="a b c d"
MVN_OPTS_OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"

PASS=0; FAIL=0
ok()  { echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad() { echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
assert_contains() { if grep -q "$2" "$1"; then ok "$3"; else bad "$3"; fi; }
assert_eq()       { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (expected '$2', got '$1')"; fi; }
section() { echo ""; echo "=============================================================="; echo " $1"; echo "=============================================================="; }
remote_head() { git --git-dir="${SKELETON}/.local/remote/service-$1.git" rev-parse main 2>/dev/null; }
use_fork() { sed -i.bak "s#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#" "${POM}" && rm -f "${POM}.bak"; }
run_release() { ( cd "${SKELETON}/parent-app" && MAVEN_OPTS="${MVN_OPTS_OPENS}" mvn -B unleash:perform -DenableLogTimestamps=true ) > "$1" 2>&1; }

section "Setup — build the submodule-aware fork"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/stages-buildfork.log 2>&1 && ok "fork built" || { bad "fork build failed"; exit 1; }

for TARGET in ${SERVICES}; do
  section "Stage ${TARGET} — inject deploy failure on service-${TARGET}"
  rm -rf "${HOME}/.m2/repository/${GROUP}"
  "${SKELETON}/reset.sh" >/dev/null 2>&1
  "${SKELETON}/bootstrap.sh" >/dev/null 2>&1
  use_fork

  # record pre-release remote heads of all four submodules
  for s in ${SERVICES}; do remote_head "$s" > "/tmp/pre-$s"; done

  # inject: make only service-${TARGET}'s release directory unwritable
  mkdir -p "${REL_REPO}/${GROUP}/service-${TARGET}"
  chmod 555 "${REL_REPO}/${GROUP}/service-${TARGET}"

  run_release "/tmp/stage-${TARGET}.log"; rc=$?
  chmod -R 755 "${REL_REPO}" 2>/dev/null || true

  [ "$rc" -ne 0 ] && ok "release failed at deploy (exit $rc)" || bad "release unexpectedly succeeded"
  assert_contains "/tmp/stage-${TARGET}.log" "service-${TARGET}" "failure mentions service-${TARGET}"

  # every submodule must be rolled back and its remote restored
  for s in ${SERVICES}; do
    assert_contains "/tmp/stage-${TARGET}.log" "Rolled back submodule 'service-$s'" "service-$s rollback logged"
    assert_eq "$(remote_head "$s")" "$(cat /tmp/pre-$s)" "service-$s remote restored to pre-release"
  done
  [ -z "$(git --git-dir="${SKELETON}/.local/remote/parent-app.git" tag -l)" ] \
    && ok "parent tag deleted" || bad "parent tag survived"

  # informational: artifacts deployed (immutably) before the failure
  deployed="$(find "${REL_REPO}/${GROUP}" -name '*-1.0.0.jar' 2>/dev/null | sed "s#.*/${GROUP}/##;s#/.*##" | sort -u | tr '\n' ' ')"
  echo "  [INFO] artifacts deployed before failure (immutable, not rolled back): ${deployed:-none}"
done

section "Cleanup"
"${SKELETON}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""
echo "=============================================================="
echo " RESULT: ${PASS} passed, ${FAIL} failed"
echo "=============================================================="
[ "${FAIL}" -eq 0 ] || exit 1
