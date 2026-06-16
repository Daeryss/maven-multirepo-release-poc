#!/usr/bin/env bash
#
# Dry-run (plan) + validate modes integration test (scope #20 + #21).
#
#   Test A — plan mode prints the full release plan (versions, tags, artifacts,
#            publish order) and makes ZERO changes.
#   Test B — validate mode on a clean tree reports "ready" (BUILD SUCCESS), no changes.
#   Test C — validate mode with a diverged submodule remote reports the problem
#            and fails (BUILD FAILURE), no changes.
#   Test D — validate mode with a detached submodule HEAD reports it and fails.
#
# Both modes are one-step workflows, so neither commits, tags, pushes or deploys.
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; POM="${SK}/parent-app/pom.xml"
GROUP="com.example.poc.multirepo"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }
rh(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-parse main 2>/dev/null; }

wire(){ python3 - "${POM}" <<'PY'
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
run_wf(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dworkflow="${FIX}/$1" ) > "$2" 2>&1; }
fresh(){ "${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire; }
assert_no_side_effects(){ # $1 = label
  local oksum=1
  [ -z "$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l)" ] || oksum=0
  for s in a b c d; do [ -z "$(git --git-dir="${SK}/.local/remote/service-$s.git" tag -l)" ] || oksum=0; done
  grep -q "1.0.0-SNAPSHOT" "${SK}/parent-app/service-a/pom.xml" || oksum=0
  [ ! -f "${SK}/parent-app/release-metadata.json" ] || oksum=0
  [ "$oksum" -eq 1 ] && ok "$1: zero side effects (no tags, pom still SNAPSHOT, no metadata)" || bad "$1: side effects detected"
}

section "Setup — build provider fork + publish-steps jar"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/planval-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }

# ---------------------------------------------------------------------------
section "Test A — plan mode prints the plan, changes nothing"
# ---------------------------------------------------------------------------
fresh
run_wf plan-workflow /tmp/planval-A.log; rc=$?
[ "$rc" -eq 0 ] && ok "plan run succeeded (exit 0)" || bad "plan run failed (exit $rc)"
grep -q "RELEASE PLAN (dry-run" /tmp/planval-A.log && ok "plan header printed" || bad "no plan header"
grep -q "Release version : 1.0.0" /tmp/planval-A.log && ok "release version shown (1.0.0)" || bad "release version missing"
grep -q "Publish order   : service-a -> service-b -> service-c -> service-d -> parent" /tmp/planval-A.log \
  && ok "topological publish order shown" || bad "publish order wrong/missing"
for s in a b c d; do
  grep -q "${GROUP}:service-$s:1.0.0" /tmp/planval-A.log && ok "service-$s artifact coordinate shown" || bad "service-$s artifact missing"
done
assert_no_side_effects "plan"

# ---------------------------------------------------------------------------
section "Test B — validate mode on a clean tree: ready"
# ---------------------------------------------------------------------------
fresh
run_wf validate-workflow /tmp/planval-B.log; rc=$?
[ "$rc" -eq 0 ] && ok "validate succeeded (exit 0)" || bad "validate failed (exit $rc)"
grep -q "ready — all checks passed" /tmp/planval-B.log && ok "reported ready" || bad "did not report ready"
grep -q "no dependency cycle among modules" /tmp/planval-B.log && ok "cycle check ran" || bad "cycle check missing"
assert_no_side_effects "validate(ready)"

# ---------------------------------------------------------------------------
section "Test C — validate mode with a diverged submodule remote: not ready"
# ---------------------------------------------------------------------------
fresh
( cd "${SK}/parent-app/service-a" && git commit --allow-empty -m "concurrent" -q && git push -q origin main && git reset --hard -q HEAD~1 )
run_wf validate-workflow /tmp/planval-C.log; rc=$?
[ "$rc" -ne 0 ] && ok "validate failed as expected (exit $rc)" || bad "validate unexpectedly passed"
grep -q "has diverged from its remote branch" /tmp/planval-C.log && ok "divergence reported as a problem" || bad "divergence not reported"

# ---------------------------------------------------------------------------
section "Test D — validate mode with a detached submodule HEAD: not ready"
# ---------------------------------------------------------------------------
fresh
( cd "${SK}/parent-app/service-b" && git checkout --detach -q HEAD )
run_wf validate-workflow /tmp/planval-D.log; rc=$?
[ "$rc" -ne 0 ] && ok "validate failed as expected (exit $rc)" || bad "validate unexpectedly passed"
grep -q "is on a detached HEAD" /tmp/planval-D.log && ok "detached HEAD reported as a problem" || bad "detached HEAD not reported"

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
