#!/usr/bin/env bash
#
# Release-metadata model integration test (scope #5).
#
# After an atomic release the recordReleaseMetadata step writes a machine-readable
# release-metadata.json at the parent: release version, parent repo, and one entry
# per submodule with branch / HEAD / released commit / tag / artifact coordinates /
# published flag. This test drives a real atomic release and validates that file.
#
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; POM="${SK}/parent-app/pom.xml"
WF="${FIX}/atomic-workflow"
MF="${SK}/parent-app/release-metadata.json"
GROUP="com.example.poc.multirepo"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }

wire_pom(){ python3 - "${POM}" <<'PY'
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
atomic_release(){ ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow="${WF}" ) > "$1" 2>&1; }
# extract a top-level / nested key:  mf releaseVersion   |  mf parent tag
mf(){ python3 - "${MF}" "$@" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); cur=d
for k in sys.argv[2:]:
    cur = cur[int(k)] if isinstance(cur, list) else cur[k]
print(cur)
PY
}
# a submodule module entry by repo name:  mod service-a tag
mod(){ python3 - "${MF}" "$1" "$2" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
m=[x for x in d["modules"] if x["repo"]==sys.argv[2]]
print(m[0][sys.argv[3]] if m else "")
PY
}
rtagcommit(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-list -n1 "service-$1-$2" 2>/dev/null; }

section "Setup — build provider fork + publish-steps jar"
rm -rf "${HOME}/.m2/repository/com/example/poc/multirepo"
"${FIX}/build-fork.sh" >/tmp/relmeta-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }

section "Atomic release, then inspect release-metadata.json"
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire_pom
atomic_release /tmp/relmeta.log; rc=$?
[ "$rc" -eq 0 ] && ok "release succeeded (exit 0)" || bad "release failed (exit $rc)"
grep -q "recordReleaseMetadata: wrote release-metadata.json" /tmp/relmeta.log && ok "recordReleaseMetadata ran" || bad "recordReleaseMetadata did not run"
[ -f "${MF}" ] && ok "release-metadata.json present at the parent" || { bad "release-metadata.json missing"; echo "RESULT: ${PASS} passed, $((FAIL+1)) failed"; exit 1; }

V="1.0.0"
[ "$(mf releaseVersion)" = "$V" ] && ok "releaseVersion = $V" || bad "wrong releaseVersion ($(mf releaseVersion))"
[ "$(mf parent tag)" = "$V" ] && ok "parent.tag = $V" || bad "wrong parent.tag ($(mf parent tag))"
[ "$(mf parent repo)" = "." ] && ok "parent.repo = '.'" || bad "wrong parent.repo"
[ -n "$(mf parent headSha)" ] && ok "parent.headSha recorded" || bad "parent.headSha missing"
N="$(python3 -c "import json;print(len(json.load(open('${MF}'))['modules']))")"
[ "$N" = "4" ] && ok "4 modules recorded" || bad "expected 4 modules, got $N"

for s in a b c d; do
  [ "$(mod service-$s tag)" = "service-$s-$V" ] && ok "service-$s tag = service-$s-$V" || bad "service-$s wrong tag ($(mod service-$s tag))"
  [ "$(mod service-$s artifact)" = "${GROUP}:service-$s:$V" ] && ok "service-$s artifact = ${GROUP}:service-$s:$V" || bad "service-$s wrong artifact ($(mod service-$s artifact))"
  [ "$(mod service-$s published)" = "True" ] && ok "service-$s published = true" || bad "service-$s not marked published"
  [ -n "$(mod service-$s releaseCommit)" ] && [ "$(mod service-$s releaseCommit)" = "$(rtagcommit "$s" "$V")" ] \
    && ok "service-$s releaseCommit matches its remote tag target" || bad "service-$s releaseCommit mismatch"
done

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
