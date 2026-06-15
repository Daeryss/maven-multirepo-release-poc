#!/usr/bin/env bash
#
# Regression test for detached-HEAD submodules.
#
# A submodule checked out by `git clone --recurse-submodules` sits on a detached
# HEAD. Without the fix, the release commits there but the push fails with
# "Nothing to push", leaving the parent pointing at a commit that never reaches
# the submodule remote. This test detaches every submodule, runs the release, and
# asserts it still succeeds coherently.
#
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; REL="${SK}/.local/maven-repo/releases"; GROUP="com/example/poc/multirepo"
POM="${SK}/parent-app/pom.xml"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }

echo "### Setup — build fork, bootstrap, detach every submodule HEAD"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/dh-test-build.log 2>&1 && ok "fork built" || { bad "fork build failed"; exit 1; }
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1
sed -i.bak 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' "${POM}" && rm -f "${POM}.bak"
for s in a b c d; do ( cd "${SK}/parent-app/service-$s" && git checkout --detach -q HEAD ); done
detached=0
for s in a b c d; do ( cd "${SK}/parent-app/service-$s" && git symbolic-ref -q HEAD >/dev/null ) || detached=$((detached+1)); done
[ "$detached" -eq 4 ] && ok "all 4 submodules on detached HEAD" || bad "expected 4 detached, got $detached"

echo "### Release"
( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -DenableLogTimestamps=true ) >/tmp/dh-test-rel.log 2>&1
rc=$?
[ "$rc" -eq 0 ] && ok "release succeeded on detached-HEAD submodules (exit 0)" || bad "release failed (exit $rc)"
grep -q "BUILD SUCCESS" /tmp/dh-test-rel.log && ok "BUILD SUCCESS" || bad "no BUILD SUCCESS"

echo "### Assertions"
for s in a b c d; do
  grep -q "Submodule 'service-$s' was on a detached HEAD; checked out release branch" /tmp/dh-test-rel.log \
    && ok "service-$s recovered from detached HEAD" || bad "service-$s detached-HEAD recovery not logged"
done
TAG="$(grep -oE "Tagging local repository with '[^']+'" /tmp/dh-test-rel.log | head -1 | sed "s/.*'\(.*\)'/\1/")"
[ -n "$TAG" ] && ok "release tag created ($TAG)" || bad "no tag created"
for s in a b c d; do
  ptr="$(git -C "${SK}/parent-app" ls-tree "$TAG" service-$s 2>/dev/null | awk '{print $3}')"
  [ "$(git --git-dir="${SK}/.local/remote/service-$s.git" cat-file -t "$ptr" 2>/dev/null)" = "commit" ] \
    && ok "service-$s tag pointer reachable on its remote" || bad "service-$s pointer NOT on remote"
done

"${SK}/reset.sh" >/dev/null 2>&1 && ok "reset to clean baseline"
echo ""
echo "### RESULT: ${PASS} passed, ${FAIL} failed"
[ "${FAIL}" -eq 0 ] || exit 1
