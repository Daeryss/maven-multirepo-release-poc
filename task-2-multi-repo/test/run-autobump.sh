#!/usr/bin/env bash
#
# Burned-version auto-bump (scope #8).
#
# Phase 1 deploys (burns) 1.0.0 by failing a release at service-d's deploy (a/b/c
# land at 1.0.0, git remotes stay clean in atomic mode, the POM is restored to
# 1.0.0-SNAPSHOT). Phase 2 runs release-with-autobump.sh: burnAutoBump sees 1.0.0
# is burned, rewrites every POM to the next free version (1.0.1-SNAPSHOT), and the
# release goes out at 1.0.1 — automatically, no manual edit.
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
ptags(){ git --git-dir="${SK}/.local/remote/parent-app.git" tag -l; }
rtags(){ git --git-dir="${SK}/.local/remote/service-$1.git" tag -l; }
rel(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${WF}" ) > "$1" 2>&1; }

wire(){ python3 - "${SK}/parent-app/pom.xml" <<'PY'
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

section "Setup — build provider fork + publish-steps jar"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/autobump-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }

section "Phase 1 — burn 1.0.0 (deploy a/b/c, fail at service-d)"
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire
mkdir -p "${REL}/${GROUP}/service-d"; chmod 555 "${REL}/${GROUP}/service-d"
rel /tmp/autobump-1.log; rc=$?
chmod -R 755 "${REL}" 2>/dev/null || true
deployed="$(ls "${REL}/${GROUP}/service-a/1.0.0" 2>/dev/null | head -1)"
[ -n "${deployed}" ] && ok "1.0.0 is burned (service-a deployed)" || bad "scenario not set up — 1.0.0 not deployed"

section "Phase 2 — auto-bump release (no re-bootstrap; .local persists)"
"${FIX}/release-with-autobump.sh" "${SK}/parent-app" >/tmp/autobump-2.log 2>&1; rc=$?
[ "$rc" -eq 0 ] && ok "auto-bump release succeeded (exit 0)" || bad "auto-bump release failed (exit $rc)"
grep -q "bumped all modules to 1.0.1-SNAPSHOT" /tmp/autobump-2.log && ok "burnAutoBump applied the next free version (1.0.1)" || bad "auto-bump did not apply"
ptags | grep -qx "1.0.1" && ok "parent released at the auto-bumped 1.0.1" || bad "parent not tagged 1.0.1 (got: $(ptags | tr '\n' ' '))"
for s in a b c d; do
  rtags "$s" | grep -qx "service-$s-1.0.1" && ok "service-$s tagged at 1.0.1" || bad "service-$s missing 1.0.1 tag"
done
[ -d "${REL}/${GROUP}/service-a/1.0.1" ] && ok "service-a:1.0.1 deployed" || bad "service-a:1.0.1 not deployed"
[ -z "$(ptags | grep -x 1.0.0)" ] && ok "burned 1.0.0 was never re-released (no 1.0.0 parent tag)" || bad "1.0.0 was clobbered"

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
