#!/usr/bin/env bash
#
# Version-burning test (Feature 6): a released version is never reused.
#
# A release deploys some 1.0.0 artifacts (immutable) and then fails; the git side
# rolls back, but those 1.0.0 artifacts remain. unleash on its own re-releases
# 1.0.0 on retry (verified — a clobber). The burnGuard step fixes this: on retry
# it sees 1.0.0 is already deployed and bumps every module to the next free
# version (1.0.1) before the release proceeds.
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
rel(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${WF}" -DenableLogTimestamps=true ) > "$1" 2>&1; }
tagver(){ grep -oE "Tagging local repository with '[^']+'" "$1" | head -1 | sed "s/.*'\(.*\)'/\1/"; }
wire_pom(){ python3 - "${SK}/parent-app/pom.xml" <<'PY'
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
if "publish-steps" not in t: t=t.replace(prov, prov+"\n"+steps)
open(p,"w").write(t)
PY
}

echo "============ Setup ============"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/burn-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire_pom

echo "============ Phase 1: partial release deploys 1.0.0 of some modules, then fails ============"
mkdir -p "${REL}/${GROUP}/service-d"; chmod 555 "${REL}/${GROUP}/service-d"   # block service-d deploy
rel /tmp/burn-1.log; rc=$?
chmod -R 755 "${REL}" 2>/dev/null || true
[ "$rc" -ne 0 ] && ok "first release failed at deploy (exit $rc)" || bad "first release unexpectedly succeeded"
deployed1="$(find "${REL}/${GROUP}" -name '*-1.0.0.jar' 2>/dev/null | sed "s#.*/${GROUP}/##;s#/.*##" | sort -u | tr '\n' ' ')"
echo "  1.0.0 artifacts now deployed (burned): ${deployed1:-none}"
[ -n "${deployed1}" ] && ok "1.0.0 is burned (some artifacts deployed)" || bad "scenario not set up — nothing deployed"

echo "============ Phase 2: retry — burnGuard must refuse to clobber the burned 1.0.0 ============"
rel /tmp/burn-2.log; rc2=$?
[ "$rc2" -ne 0 ] && ok "retry was blocked before any release work (exit $rc2)" || bad "retry was NOT blocked (clobber risk)"
grep -q "is already deployed (burned)" /tmp/burn-2.log && ok "burnGuard refused with a clear 'burned' message + next free version" || bad "burnGuard did not guard"
[ -z "$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l)" ] && ok "no tag created on the blocked retry (no clobber)" || bad "a tag leaked on the blocked retry"

echo "============ Phase 3: operator bumps SNAPSHOTs as advised, then release succeeds at 1.0.1 ============"
for pom in "${SK}/parent-app/pom.xml" "${SK}/parent-app/service-a/pom.xml" "${SK}/parent-app/service-b/pom.xml" "${SK}/parent-app/service-c/pom.xml" "${SK}/parent-app/service-d/pom.xml"; do
  [ -f "$pom" ] && { sed -i.bak 's#1\.0\.0-SNAPSHOT#1.0.1-SNAPSHOT#g' "$pom" && rm -f "$pom.bak"; }
done
rel /tmp/burn-3.log; rc3=$?
V3="$(tagver /tmp/burn-3.log)"
[ "$rc3" -eq 0 ] && ok "release after bump succeeded" || bad "release after bump failed (exit $rc3)"
[ "$V3" = "1.0.1" ] && ok "released 1.0.1 (the next free version)" || bad "released '${V3}', expected 1.0.1"

echo "============ Cleanup ============"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"
echo ""
echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
