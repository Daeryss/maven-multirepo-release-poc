#!/usr/bin/env bash
#
# Integration test suite for the multi-repo release behaviour.
#
# These are real end-to-end tests: they drive Maven + unleash-maven-plugin +
# JGit against the actual git-submodule PoC and assert on the observable
# outcomes (build result, git tags, submodule remote SHAs, deployed POMs).
# No mocks — the JGit/submodule interaction is the whole point, so it is
# exercised for real.
#
# Three tests:
#   A. STOCK plugin    -> the bug reproduces (deterministic JGit failure).
#   B. FIX, happy path -> green coordinated release, invariants hold.
#   C. FIX, failure    -> injected deploy failure rolls everything back.
#
# Exits non-zero if any assertion fails (CI-friendly).
#
# Usage:  ./run-tests.sh

set -uo pipefail

TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SKELETON="${ROOT}/skeleton"
FIX="${ROOT}/fix"
REL_REPO="${SKELETON}/.local/maven-repo/releases"
POM="${SKELETON}/parent-app/pom.xml"
MVN_OPTS_OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"

PASS=0
FAIL=0
ok()   { echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad()  { echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
assert_contains() { if grep -q "$2" "$1"; then ok "$3"; else bad "$3 (not found: $2)"; fi; }
assert_eq()       { if [ "$1" = "$2" ]; then ok "$3"; else bad "$3 (expected '$2', got '$1')"; fi; }
section() { echo ""; echo "=============================================================="; echo " $1"; echo "=============================================================="; }

run_release() { # $1 = log file ; returns mvn exit code
  ( cd "${SKELETON}/parent-app" && MAVEN_OPTS="${MVN_OPTS_OPENS}" \
      mvn -B unleash:perform -DenableLogTimestamps=true ) > "$1" 2>&1
  return $?
}
use_provider() { sed -i.bak "s#<version>2.3.0\(-submodule-aware\)\{0,1\}</version>#<version>$1</version>#" "${POM}" && rm -f "${POM}.bak"; }

# Make sure the fork is installed for tests B and C.
section "Setup — build the submodule-aware fork"
# Remove PoC artifacts left in the local Maven repo by earlier runs, so the
# computed release version is deterministic across repeated test runs.
rm -rf "${HOME}/.m2/repository/com/example/poc/multirepo"
if "${FIX}/build-fork.sh" >/tmp/test-buildfork.log 2>&1; then
  ok "fork built and installed (2.3.0-submodule-aware)"
else
  bad "fork build failed (see /tmp/test-buildfork.log)"; echo "ABORT"; exit 1
fi

# ----------------------------------------------------------------------
section "Test A — STOCK plugin must fail deterministically"
# ----------------------------------------------------------------------
"${SKELETON}/reset.sh" >/dev/null 2>&1; "${SKELETON}/bootstrap.sh" >/dev/null 2>&1
use_provider "2.3.0"
run_release /tmp/test-A.log; rc=$?
[ "$rc" -ne 0 ] && ok "release failed as expected (exit $rc)" || bad "release unexpectedly succeeded"
assert_contains /tmp/test-A.log "Entry not found by path: service-a/pom.xml" "JGit submodule-path error present"
assert_contains /tmp/test-A.log "BUILD FAILURE" "BUILD FAILURE reported"

# ----------------------------------------------------------------------
section "Test B — FIX must produce a green, coherent release"
# ----------------------------------------------------------------------
"${SKELETON}/reset.sh" >/dev/null 2>&1; "${SKELETON}/bootstrap.sh" >/dev/null 2>&1
use_provider "2.3.0-submodule-aware"
run_release /tmp/test-B.log; rc=$?
[ "$rc" -eq 0 ] && ok "release succeeded (exit 0)" || bad "release failed (exit $rc)"
assert_contains /tmp/test-B.log "BUILD SUCCESS" "BUILD SUCCESS reported"
# Discover the release version/tag from the run rather than hard-coding it.
TAG="$(grep -oE "Tagging local repository with '[^']+'" /tmp/test-B.log | head -1 | sed "s/.*'\(.*\)'/\1/")"
[ -n "${TAG}" ] && ok "release tag created (${TAG})" || bad "no release tag found in log"
# the tag's submodule pointers must be reachable on the submodule remotes
SA_PTR="$(git -C "${SKELETON}/parent-app" ls-tree "${TAG}" service-a 2>/dev/null | awk '{print $3}')"
SB_PTR="$(git -C "${SKELETON}/parent-app" ls-tree "${TAG}" service-b 2>/dev/null | awk '{print $3}')"
[ "$(git --git-dir="${SKELETON}/.local/remote/service-a.git" cat-file -t "${SA_PTR}" 2>/dev/null)" = "commit" ] \
  && ok "service-a tag pointer reachable on its remote" || bad "service-a pointer NOT on remote"
[ "$(git --git-dir="${SKELETON}/.local/remote/service-b.git" cat-file -t "${SB_PTR}" 2>/dev/null)" = "commit" ] \
  && ok "service-b tag pointer reachable on its remote" || bad "service-b pointer NOT on remote"
# released service-b POM must depend on the RELEASED service-a (the tag, not a SNAPSHOT)
SB_POM="$(find "${REL_REPO}" -name "service-b-${TAG}.pom" 2>/dev/null | head -1)"
if [ -n "${SB_POM}" ] && grep -A3 '<artifactId>service-a</artifactId>' "${SB_POM}" | grep -q "<version>${TAG}</version>"; then
  ok "service-b:${TAG} depends on service-a:${TAG} (not SNAPSHOT)"
else
  bad "service-b cross-dependency not released-coherent"
fi

# ----------------------------------------------------------------------
section "Test C — FIX must roll back a failed release"
# ----------------------------------------------------------------------
"${SKELETON}/reset.sh" >/dev/null 2>&1; "${SKELETON}/bootstrap.sh" >/dev/null 2>&1
use_provider "2.3.0-submodule-aware"
SA_PRE="$(git --git-dir="${SKELETON}/.local/remote/service-a.git" rev-parse main)"
SB_PRE="$(git --git-dir="${SKELETON}/.local/remote/service-b.git" rev-parse main)"
chmod -R 555 "${REL_REPO}"            # make deploy fail
run_release /tmp/test-C.log; rc=$?
chmod -R 755 "${REL_REPO}"            # restore so we can inspect/clean
[ "$rc" -ne 0 ] && ok "release failed as injected (exit $rc)" || bad "release unexpectedly succeeded"
assert_contains /tmp/test-C.log "Rolled back submodule 'service-a'" "service-a rollback logged"
assert_contains /tmp/test-C.log "Rolled back submodule 'service-b'" "service-b rollback logged"
SA_POST="$(git --git-dir="${SKELETON}/.local/remote/service-a.git" rev-parse main)"
SB_POST="$(git --git-dir="${SKELETON}/.local/remote/service-b.git" rev-parse main)"
assert_eq "${SA_POST}" "${SA_PRE}" "service-a remote restored to pre-release"
assert_eq "${SB_POST}" "${SB_PRE}" "service-b remote restored to pre-release"
[ -z "$(git --git-dir="${SKELETON}/.local/remote/parent-app.git" tag -l)" ] \
  && ok "parent tag 1.0.0 deleted on rollback" || bad "parent tag survived rollback"

# ----------------------------------------------------------------------
section "Cleanup"
# ----------------------------------------------------------------------
"${SKELETON}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""
echo "=============================================================="
echo " RESULT: ${PASS} passed, ${FAIL} failed"
echo "=============================================================="
[ "${FAIL}" -eq 0 ] || exit 1
