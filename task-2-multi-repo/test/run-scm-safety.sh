#!/usr/bin/env bash
#
# SCM-safety integration test (scope #14 remote-branch validation + #15
# non-fast-forward handling).
#
# Before the first release commit in a submodule, the provider validates that
# the submodule's remote branch lets the release push fast-forward; if the
# remote has diverged it fails fast (default -Dunleash.scmSafety=refuse) BEFORE
# any mutation. The same rejection is also caught at push time (#15) rather than
# passing silently.
#
#   Test A — happy path: validation passes and logs it (no regression).
#   Test B — diverged remote, refuse (default): release fails fast, with a clear
#            non-fast-forward message and ZERO remote state (no push, no tag).
#   Test C — diverged remote, off: the guard is bypassed (mode plumbing works).
#
# Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; POM="${SK}/parent-app/pom.xml"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }
rh(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-parse main 2>/dev/null; }
use_provider(){ sed -i.bak "s#<version>2.3.0\(-submodule-aware\)\{0,1\}</version>#<version>$1</version>#" "${POM}" && rm -f "${POM}.bak"; }
release(){ # $1 = log ; extra -D args in $2 (optional)
  ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -DenableLogTimestamps=true ${2:-} ) > "$1" 2>&1
}
# Make service-a's remote diverge: advance the remote one commit, then move the
# local working copy back so it is BEHIND the remote (a release push would be
# non-fast-forward).
diverge_service_a(){
  ( cd "${SK}/parent-app/service-a"
    git commit --allow-empty -m "concurrent change on the remote" -q
    git push -q origin main
    git reset --hard -q HEAD~1 )
}

section "Setup — build provider fork"
rm -rf "${HOME}/.m2/repository/com/example/poc/multirepo"
"${FIX}/build-fork.sh" >/tmp/scmsafety-build.log 2>&1 && ok "fork built" || { bad "build failed"; exit 1; }

# ---------------------------------------------------------------------------
section "Test A — happy path validates and passes"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
release /tmp/scmsafety-A.log; rc=$?
[ "$rc" -eq 0 ] && ok "release succeeded (exit 0)" || bad "release failed (exit $rc)"
grep -q "remote branch 'main' validated (" /tmp/scmsafety-A.log \
  && ok "submodule remote state was validated on the happy path" || bad "no validation log on happy path"

# ---------------------------------------------------------------------------
section "Test B — diverged remote fails fast (refuse, default) with zero state"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
diverge_service_a
A_DIVERGED="$(rh a)"
release /tmp/scmsafety-B.log; rc=$?
[ "$rc" -ne 0 ] && ok "release failed fast (exit $rc)" || bad "release unexpectedly succeeded despite a diverged remote"
grep -q "is not in sync with its remote branch" /tmp/scmsafety-B.log \
  && ok "clear non-fast-forward message reported" || bad "no non-fast-forward message"
[ "$(rh a)" = "$A_DIVERGED" ] && ok "service-a remote UNTOUCHED (fail-fast before any push)" || bad "service-a remote was modified"
[ -z "$(git --git-dir="${SK}/.local/remote/parent-app.git" tag -l)" ] && ok "no parent tag on remote" || bad "parent tag leaked"
for s in b c d; do
  # b/c/d remotes equal their freshly-bootstrapped local HEAD (no release commit pushed)
  [ "$(rh "$s")" = "$(git -C "${SK}/parent-app/service-$s" rev-parse HEAD)" ] \
    && ok "service-$s remote unchanged (no partial release)" || bad "service-$s remote changed"
done

# ---------------------------------------------------------------------------
section "Test C — -Dunleash.scmSafety=off bypasses the guard (mode plumbing)"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
diverge_service_a
release /tmp/scmsafety-C.log "-Dunleash.scmSafety=off"; rc=$?
grep -q "is not in sync with its remote branch" /tmp/scmsafety-C.log \
  && bad "guard still aborted despite scmSafety=off" || ok "guard bypassed under scmSafety=off (no fail-fast abort)"

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
