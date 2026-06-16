#!/usr/bin/env bash
#
# Release report (#22) + partial-publish detection / burned-state report (#10/#13).
#
#   Test A — after a green atomic release: recordReleaseMetadata wrote a Markdown
#            release-report.md, and releaseStatus reports FULLY PUBLISHED.
#   Test B — delete one submodule's remote tag, then releaseStatus reports PARTIAL
#            and names exactly what is missing (expected-vs-actual diff).
#   Test C — on a fresh tree (no release): releaseStatus reports NOTHING PUBLISHED.
#
# releaseStatus is a read-only one-step workflow. Exits non-zero on any failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; POM="${SK}/parent-app/pom.xml"
WF="${FIX}/atomic-workflow"
REPORT="${SK}/parent-app/release-report.md"
GROUP="com.example.poc.multirepo"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }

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
atomic_release(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${WF}" ) > "$1" 2>&1; }
status_run(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dworkflow="${FIX}/status-workflow" ) > "$1" 2>&1; }

section "Setup — build provider fork + publish-steps jar"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/status-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }

# ---------------------------------------------------------------------------
section "Test A — green atomic release: report written + FULLY PUBLISHED"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire
atomic_release /tmp/status-A-rel.log; rc=$?
[ "$rc" -eq 0 ] && ok "atomic release succeeded (exit 0)" || bad "atomic release failed (exit $rc)"
[ -f "${REPORT}" ] && ok "release-report.md written (#22)" || bad "release-report.md missing"
grep -q "# Release report — 1.0.0" "${REPORT}" 2>/dev/null && ok "report has the 1.0.0 header" || bad "report header missing"
for s in a b c d; do
  grep -q "${GROUP}:service-$s:1.0.0" "${REPORT}" 2>/dev/null && ok "report row for service-$s" || bad "report row for service-$s missing"
done
status_run /tmp/status-A.log
grep -q "Verdict: FULLY PUBLISHED" /tmp/status-A.log && ok "status: FULLY PUBLISHED" || bad "status not fully published"

# ---------------------------------------------------------------------------
section "Test B — drop one submodule's remote tag => PARTIAL with the diff"
# ---------------------------------------------------------------------------
git --git-dir="${SK}/.local/remote/service-d.git" tag -d "service-d-1.0.0" >/dev/null 2>&1
status_run /tmp/status-B.log
grep -q "Verdict: PARTIAL" /tmp/status-B.log && ok "status: PARTIAL after tag loss" || bad "status did not detect partial"
grep -q "service-d (tag)" /tmp/status-B.log && ok "diff names the missing service-d tag" || bad "missing tag not named"

# ---------------------------------------------------------------------------
section "Test C — fresh tree (no release): NOTHING PUBLISHED"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire
status_run /tmp/status-C.log
grep -q "Verdict: NOTHING PUBLISHED" /tmp/status-C.log && ok "status: NOTHING PUBLISHED on a fresh tree" || bad "status wrong on fresh tree"

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
