#!/usr/bin/env bash
#
# Crash-during-publish recovery test (completes Feature 4).
#
# A crash inside the final publish phase leaves: local release state intact, a
# durable publish journal, and only SOME repos pushed. On the next run the
# 'recoverSubmodules' step (ordered first, before any POM edit) rolls the publish
# FORWARD from the journal — idempotently re-pushing the journaled revisions — then
# aborts so the operator re-runs deliberately.
#
# A true kill -9 inside the ~60ms publish burst is not reliably timable, so this
# test CONSTRUCTS that exact state: it runs a local-only release (atomic mode,
# default workflow — no publishScm, so nothing is pushed and no journal is written),
# then fabricates the journal publishScm would have written and pushes ONE submodule
# to mimic "pushed service-a, then crashed". Then it runs the atomic workflow and
# asserts the recovery rolls everything forward.
#
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; GROUP="com/example/poc/multirepo"
WF="${FIX}/atomic-workflow"; J="${SK}/parent-app/.unleash-publish-journal"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
rh(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-parse main 2>/dev/null; }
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
"${FIX}/build-fork.sh" >/tmp/crash-rec-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire_pom

echo "============ Phase 1: local-only release (atomic mode, no publishScm) ============"
( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true ) >/tmp/crash-rec-p1.log 2>&1
[ "$?" -eq 0 ] && ok "local release succeeded (nothing pushed yet)" || bad "local release failed"

echo "============ Phase 2: fabricate a crashed-publish state ============"
: > "${J}"
for s in a b c d; do printf 'service-%s\tmain\t%s\n' "$s" "$(git -C "${SK}/parent-app/service-$s" rev-parse HEAD)" >> "${J}"; done
printf '.\tmain\t%s\n' "$(git -C "${SK}/parent-app" rev-parse HEAD)" >> "${J}"
# mimic "publishScm pushed service-a, then crashed"
git -C "${SK}/parent-app/service-a" push origin main >/dev/null 2>&1
[ -f "${J}" ] && ok "publish journal present (5 entries)" || bad "no journal"
[ "$(rh a)" != "$(rh b)" ] || true   # (just to use rh)
echo "  pre-recovery remotes: a=$(rh a) b=$(rh b) c=$(rh c) d=$(rh d)  (only a pushed)"

echo "============ Phase 3: next run recovers (rolls the publish forward) ============"
( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${WF}" ) >/tmp/crash-rec-p3.log 2>&1
rc=$?
[ "$rc" -ne 0 ] && ok "run aborted by recovery (exit $rc)" || bad "run did not abort"
grep -q "Rolling it forward" /tmp/crash-rec-p3.log && ok "recoverSubmodules detected the interrupted publish" || bad "recovery not triggered"
grep -q "completed the previous release's interrupted publish" /tmp/crash-rec-p3.log && ok "aborted with the re-run advisory" || bad "no advisory message"
# every repo now matches the journaled (local) revision => publish rolled forward
allok=1
for s in a b c d; do [ "$(rh "$s")" = "$(git -C "${SK}/parent-app/service-$s" rev-parse HEAD)" ] || allok=0; done
[ "$allok" -eq 1 ] && ok "all submodule remotes rolled forward to the journaled revisions" || bad "a submodule remote was not rolled forward"
[ "$(git --git-dir="${SK}/.local/remote/parent-app.git" rev-parse main 2>/dev/null)" = "$(git -C "${SK}/parent-app" rev-parse HEAD)" ] \
  && ok "parent-app remote branch rolled forward to the journaled revision" || bad "parent-app branch not rolled forward"
[ -n "$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l | grep -x 1.0.0)" ] && ok "parent tag 1.0.0 published by recovery" || bad "parent tag not published"
[ ! -f "${J}" ] && ok "journal cleared after recovery" || bad "journal still present"

echo "============ Cleanup ============"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"
echo ""
echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
