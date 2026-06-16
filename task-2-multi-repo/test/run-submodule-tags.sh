#!/usr/bin/env bash
#
# Submodule-tagging integration test (scope #4 + naming policy #16).
#
# A release must tag not only the parent repo (bare "1.0.0") but each released
# submodule in its OWN repository, named "<submodule>-<tag>" (e.g.
# "service-a-1.0.0"), anchored at exactly the released commit the parent's
# gitlink points at.
#
#   Test A — normal (non-atomic) green release: every submodule remote carries
#            "service-X-1.0.0", and that tag points at the released commit.
#   Test B — atomic release (-Dunleash.atomicPublish=true): the deferred
#            submodule tags are published by the final publishScm phase.
#   Test C — injected deploy failure: the submodule tags are rolled back
#            (not left dangling on any remote).
#
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; REL="${SK}/.local/maven-repo/releases"; GROUP="com/example/poc/multirepo"
POM="${SK}/parent-app/pom.xml"
WF="${FIX}/atomic-workflow"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }

# tags on a submodule's bare remote
rtags(){ git --git-dir="${SK}/.local/remote/service-$1.git" tag -l; }
# the gitlink commit the parent's tag records for service-$1
ptr(){ git -C "${SK}/parent-app" ls-tree "$2" "service-$1" 2>/dev/null | awk '{print $3}'; }
# the commit a submodule tag points at, read from the submodule's bare remote
tagcommit(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-list -n1 "service-$1-$2" 2>/dev/null; }

use_provider(){ sed -i.bak "s#<version>2.3.0\(-submodule-aware\)\{0,1\}</version>#<version>$1</version>#" "${POM}" && rm -f "${POM}.bak"; }

wire_steps(){ # add the publish-steps jar dependency (for the atomic workflow)
  python3 - "${POM}" <<'PY'
import sys
p=sys.argv[1]; t=open(p).read()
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
if "publish-steps" not in t and prov in t:
    t=t.replace(prov, prov+"\n"+steps); open(p,"w").write(t)
PY
}

run_release(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -DenableLogTimestamps=true ) > "$1" 2>&1; }
atomic_release(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${WF}" ) > "$1" 2>&1; }
tagof(){ grep -oE "Tagging local repository with '[^']+'" "$1" | head -1 | sed "s/.*'\(.*\)'/\1/"; }

section "Setup — build provider fork + publish-steps jar"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/subtags-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }

# ---------------------------------------------------------------------------
section "Test A — normal release tags every submodule (service-X-1.0.0)"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
run_release /tmp/subtags-A.log; rc=$?
[ "$rc" -eq 0 ] && ok "release succeeded (exit 0)" || bad "release failed (exit $rc)"
TAG="$(tagof /tmp/subtags-A.log)"; [ -n "$TAG" ] && ok "parent tagged ($TAG)" || bad "no parent tag in log"
[ -n "$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l | grep -x "$TAG")" ] \
  && ok "parent remote carries the bare tag '$TAG'" || bad "parent remote missing '$TAG'"
for s in a b c d; do
  if rtags "$s" | grep -qx "service-$s-$TAG"; then ok "service-$s remote carries 'service-$s-$TAG'"; else bad "service-$s remote missing 'service-$s-$TAG'"; fi
done
# each submodule tag must point at exactly the released commit the parent records
for s in a b c d; do
  [ -n "$(tagcommit "$s" "$TAG")" ] && [ "$(tagcommit "$s" "$TAG")" = "$(ptr "$s" "$TAG")" ] \
    && ok "service-$s-$TAG points at the released commit (matches parent gitlink)" \
    || bad "service-$s-$TAG does NOT match the parent's gitlink pointer"
done

# ---------------------------------------------------------------------------
section "Test B — atomic release publishes the deferred submodule tags"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"; wire_steps
atomic_release /tmp/subtags-B.log; rc=$?
[ "$rc" -eq 0 ] && ok "atomic release succeeded (exit 0)" || bad "atomic release failed (exit $rc)"
grep -q "push deferred to publishScm" /tmp/subtags-B.log && ok "submodule tags were deferred during the release" || bad "submodule tags were not deferred"
TAG="$(tagof /tmp/subtags-B.log)"
for s in a b c d; do
  if rtags "$s" | grep -qx "service-$s-$TAG"; then ok "service-$s-$TAG published by publishScm"; else bad "service-$s-$TAG not on remote after atomic publish"; fi
done

# ---------------------------------------------------------------------------
section "Test C — a failed release rolls the submodule tags back"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
chmod -R 555 "${REL}"
run_release /tmp/subtags-C.log; rc=$?
chmod -R 755 "${REL}" 2>/dev/null || true
[ "$rc" -ne 0 ] && ok "release failed as injected (exit $rc)" || bad "release unexpectedly succeeded"
TAG="$(tagof /tmp/subtags-C.log)"; [ -z "$TAG" ] && TAG="1.0.0"
for s in a b c d; do
  if rtags "$s" | grep -qx "service-$s-$TAG"; then bad "service-$s-$TAG survived rollback on its remote"; else ok "service-$s-$TAG not left dangling on its remote"; fi
done

# ---------------------------------------------------------------------------
section "Test D — -Dunleash.tagSubmodules=false tags the parent only (#18 config)"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -DenableLogTimestamps=true -Dunleash.tagSubmodules=false ) >/tmp/subtags-D.log 2>&1; rc=$?
[ "$rc" -eq 0 ] && ok "release succeeded with tagSubmodules=false (exit 0)" || bad "release failed (exit $rc)"
TAG="$(tagof /tmp/subtags-D.log)"; [ -z "$TAG" ] && TAG="1.0.0"
[ -n "$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l | grep -x "$TAG")" ] \
  && ok "parent still tagged ($TAG)" || bad "parent tag missing"
nonefound=1
for s in a b c d; do rtags "$s" | grep -qx "service-$s-$TAG" && nonefound=0; done
[ "$nonefound" -eq 1 ] && ok "no submodule tags created (parent-only, as configured)" || bad "a submodule tag was created despite tagSubmodules=false"

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
