#!/usr/bin/env bash
#
# Per-module version policy (scope #19).
#
# A release-versions.yml at the parent assigns each module its own target release
# version; release-with-policy.sh rewrites the POMs in a preflight, then releases.
# This test gives the four services four DISTINCT versions and asserts each is
# released and tagged at its own version, with the cross-module dependency bumped
# coherently.
#
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; POM="${SK}/parent-app/pom.xml"; REL="${SK}/.local/maven-repo/releases"; GROUP="com/example/poc/multirepo"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }
rtags(){ git --git-dir="${SK}/.local/remote/service-$1.git" tag -l; }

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

section "Setup — build provider fork + publish-steps jar"
rm -rf "${HOME}/.m2/repository/${GROUP}"
"${FIX}/build-fork.sh" >/tmp/policy-build.log 2>&1 && ok "fork + steps jar built" || { bad "build failed"; exit 1; }

section "Per-module version policy: a=1.1.0 b=2.0.0 c=1.5.0 d=3.0.0"
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; wire
cat > "${SK}/parent-app/release-versions.yml" <<'EOF'
# per-module target release versions
service-a: 1.1.0
service-b: 2.0.0
service-c: 1.5.0
service-d: 3.0.0
EOF
"${FIX}/release-with-policy.sh" "${SK}/parent-app" >/tmp/policy.log 2>&1; rc=$?
[ "$rc" -eq 0 ] && ok "two-phase policy release succeeded (exit 0)" || bad "policy release failed (exit $rc)"
grep -q "applied per-module version policy" /tmp/policy.log && ok "applyVersionPolicy preflight ran" || bad "preflight did not run"

declare -a want=("a:1.1.0" "b:2.0.0" "c:1.5.0" "d:3.0.0")
for pair in "${want[@]}"; do
  s="${pair%%:*}"; v="${pair##*:}"
  rtags "$s" | grep -qx "service-$s-$v" && ok "service-$s released+tagged at its own version $v" || bad "service-$s missing tag service-$s-$v (got: $(rtags "$s" | tr '\n' ' '))"
done

# released coordinates exist at the per-module versions
for pair in "${want[@]}"; do
  s="${pair%%:*}"; v="${pair##*:}"
  [ -d "${REL}/${GROUP}/service-$s/$v" ] && ok "service-$s:$v deployed" || bad "service-$s:$v not deployed"
done

# cross-module coherence: service-b:2.0.0 must depend on the RELEASED service-a:1.1.0
SB_POM="$(find "${REL}" -name 'service-b-2.0.0.pom' 2>/dev/null | head -1)"
if [ -n "${SB_POM}" ] && grep -A3 '<artifactId>service-a</artifactId>' "${SB_POM}" | grep -q '<version>1.1.0</version>'; then
  ok "service-b:2.0.0 depends on the released service-a:1.1.0 (per-module coherence)"
else
  bad "service-b cross-dependency not coherent with per-module versions"
fi

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
