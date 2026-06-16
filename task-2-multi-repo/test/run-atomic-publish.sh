#!/usr/bin/env bash
#
# Atomic-publish integration test (Feature 4 core: stage-local -> publish-last).
#
# With -Dunleash.atomicPublish=true the provider makes every commit/tag locally
# and defers all pushes; a custom workflow runs the 'publishScm' step (from the
# separate publish-steps jar) last, pushing everything in one phase.
#
#   Test A — green atomic release: ends coherent (everything published at the end).
#   Test B — deploy fails before publish: ZERO state on any remote (nothing was
#            pushed, so there is nothing to roll back).
#
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; REL="${SK}/.local/maven-repo/releases"; GROUP="com/example/poc/multirepo"
WF="${FIX}/atomic-workflow"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }
rh(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-parse main 2>/dev/null; }

wire_pom(){ # point parent-app at the fork provider + add the publish-steps jar
  python3 - "${SK}/parent-app/pom.xml" <<'PY'
import sys
p=sys.argv[1]; t=open(p).read()
t=t.replace("<version>2.3.0</version>","<version>2.3.0-submodule-aware</version>")
prov='''                    <dependency>
                        <groupId>com.itemis.maven.plugins</groupId>
                        <artifactId>unleash-scm-provider-git</artifactId>
                        <version>2.3.0-submodule-aware</version>
                    </dependency>'''
steps='''                    <dependency>
                        <groupId>com.example.unleash</groupId>
                        <artifactId>unleash-multirepo-publish-steps</artifactId>
                        <version>1.0.0</version>
                    </dependency>'''
if "publish-steps" not in t:
    t=t.replace(prov, prov+"\n"+steps)
open(p,"w").write(t)
PY
}
atomic_release(){ # $1 = log
  ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" \
      mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${WF}" ) > "$1" 2>&1
}

section "Setup — build provider fork + publish-steps jar"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/atomic-test-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }

section "Test A — green atomic release is coherent"
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire_pom
atomic_release /tmp/atomic-A.log; rc=$?
[ "$rc" -eq 0 ] && ok "release succeeded (exit 0)" || bad "release failed (exit $rc)"
grep -q "publishScm: all repositories published" /tmp/atomic-A.log && ok "publishScm ran (final publish phase)" || bad "publishScm did not run"
grep -q "committed locally (push deferred)" /tmp/atomic-A.log && ok "pushes were deferred during the release" || bad "pushes were not deferred"
TAG="$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l | tail -1)"
[ -n "$TAG" ] && ok "parent tag published ($TAG)" || bad "no parent tag on remote"
for s in a b c d; do
  ptr="$(git -C "${SK}/parent-app" ls-tree "$TAG" service-$s 2>/dev/null | awk '{print $3}')"
  [ "$(git --git-dir="${SK}/.local/remote/service-$s.git" cat-file -t "$ptr" 2>/dev/null)" = "commit" ] \
    && ok "service-$s tag pointer reachable on its remote" || bad "service-$s pointer NOT on remote"
done

section "Test B — deploy fails before publish => ZERO remote state"
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire_pom
for s in a b c d; do rh "$s" > "/tmp/atomic-pre-$s"; done
parent_pre="$(git --git-dir="${SK}/.local/remote/parent-app.git" rev-parse main 2>/dev/null)"
chmod -R 555 "${REL}"
atomic_release /tmp/atomic-B.log; rc=$?
chmod -R 755 "${REL}" 2>/dev/null || true
[ "$rc" -ne 0 ] && ok "release failed at deploy (exit $rc)" || bad "release unexpectedly succeeded"
grep -q "publishScm: atomic publish phase" /tmp/atomic-B.log && bad "publishScm executed despite earlier failure" || ok "publishScm never executed (failure was before it)"
for s in a b c d; do
  [ "$(rh "$s")" = "$(cat /tmp/atomic-pre-$s)" ] && ok "service-$s remote UNCHANGED (no push happened)" || bad "service-$s remote changed"
done
[ "$(git --git-dir="${SK}/.local/remote/parent-app.git" rev-parse main 2>/dev/null)" = "${parent_pre}" ] \
  && ok "parent-app remote branch UNCHANGED (no push happened)" || bad "parent-app remote branch changed"
[ -z "$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l)" ] && ok "no parent tag on remote" || bad "parent tag leaked to remote"

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"
echo ""
echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
