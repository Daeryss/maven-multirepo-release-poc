#!/usr/bin/env bash
#
# Rollback / compensation strategy menu (scope #9) + protected-branch-safe
# publish (scope #17).
#
# A failed release pushes submodule release commits; how they are undone is
# configurable via -Dunleash.rollbackStrategy:
#
#   Test A — reset-force (default): the submodule remote is hard-reset back to
#            its pre-release revision (history rewritten — strictest undo).
#   Test B — revert: revert commits are added and pushed WITHOUT force, so the
#            pre-release commit stays reachable (history preserved) while the
#            content is rolled back — safe on protected branches that forbid
#            force-push (#17).
#   Test C — manual: the remote is left untouched and a precise advisory is
#            printed for the operator.
#
# All run in normal (non-atomic) mode so the release is actually pushed before
# the injected deploy failure. Exits non-zero on any assertion failure.

set -uo pipefail
TEST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${TEST_DIR}/.." && pwd)"
SK="${ROOT}/skeleton"; FIX="${ROOT}/fix"; POM="${SK}/parent-app/pom.xml"; REL="${SK}/.local/maven-repo/releases"
OPENS="--add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.util=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
PASS=0; FAIL=0
ok(){ echo "  [PASS] $1"; PASS=$((PASS+1)); }
bad(){ echo "  [FAIL] $1"; FAIL=$((FAIL+1)); }
section(){ echo ""; echo "============ $1 ============"; }
rh(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-parse main 2>/dev/null; }
rtree(){ git --git-dir="${SK}/.local/remote/service-$1.git" rev-parse "$2^{tree}" 2>/dev/null; }
is_ancestor(){ git --git-dir="${SK}/.local/remote/service-$1.git" merge-base --is-ancestor "$2" "$3" 2>/dev/null; }
use_provider(){ sed -i.bak "s#<version>2.3.0\(-submodule-aware\)\{0,1\}</version>#<version>$1</version>#" "${POM}" && rm -f "${POM}.bak"; }
release(){ # $1=log  $2=extra -D (optional)
  ( cd "${SK}/parent-app" && MAVEN_OPTS="${OPENS}" mvn -B unleash:perform -DenableLogTimestamps=true ${2:-} ) > "$1" 2>&1
}
fail_release(){ # $1=log  $2=extra -D ; injects a deploy failure
  chmod -R 555 "${REL}"; release "$1" "${2:-}"; local rc=$?; chmod -R 755 "${REL}" 2>/dev/null || true; return $rc
}

section "Setup — build provider fork"
rm -rf "${HOME}/.m2/repository/com/example/poc/multirepo"
"${FIX}/build-fork.sh" >/tmp/rbstrat-build.log 2>&1 && ok "fork built" || { bad "build failed"; exit 1; }

# ---------------------------------------------------------------------------
section "Test A — reset-force (default): remote reset to pre-release"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
for s in a b c d; do eval "PRE_$s=$(rh $s)"; done
fail_release /tmp/rbstrat-A.log; rc=$?
[ "$rc" -ne 0 ] && ok "release failed as injected (exit $rc)" || bad "release unexpectedly succeeded"
for s in a b c d; do
  pre="PRE_$s"
  [ "$(rh $s)" = "${!pre}" ] && ok "service-$s remote reset to pre-release (history rewritten)" || bad "service-$s not reset"
done

# ---------------------------------------------------------------------------
section "Test B — revert: revert commits pushed without force (protected-branch safe)"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
PRE_a="$(rh a)"
fail_release /tmp/rbstrat-B.log "-Dunleash.rollbackStrategy=revert"; rc=$?
[ "$rc" -ne 0 ] && ok "release failed as injected (exit $rc)" || bad "release unexpectedly succeeded"
grep -q "by reverting" /tmp/rbstrat-B.log && ok "revert strategy ran (revert commits + push)" || bad "revert strategy did not run"
POST_a="$(rh a)"
[ -n "$POST_a" ] && [ "$POST_a" != "$PRE_a" ] && ok "service-a remote advanced (commits added, NOT force-reset)" || bad "service-a was reset, not reverted"
[ "$(rtree a "$POST_a")" = "$(rtree a "$PRE_a")" ] && ok "service-a content rolled back (HEAD tree == pre-release tree)" || bad "service-a content not rolled back"
is_ancestor a "$PRE_a" "$POST_a" && ok "pre-release commit still reachable (history preserved, no force)" || bad "history was rewritten"

# ---------------------------------------------------------------------------
section "Test C — manual: remote untouched, advisory printed"
# ---------------------------------------------------------------------------
"${SK}/reset.sh" >/dev/null 2>&1; "${SK}/bootstrap.sh" >/dev/null 2>&1; use_provider "2.3.0-submodule-aware"
PRE_a="$(rh a)"
fail_release /tmp/rbstrat-C.log "-Dunleash.rollbackStrategy=manual"; rc=$?
[ "$rc" -ne 0 ] && ok "release failed as injected (exit $rc)" || bad "release unexpectedly succeeded"
grep -q "strategy 'manual'" /tmp/rbstrat-C.log && ok "manual strategy advisory printed" || bad "no manual advisory"
[ "$(rh a)" != "$PRE_a" ] && ok "service-a remote left at the released state (operator decides)" || bad "remote was modified despite manual strategy"

section "Cleanup"
"${SK}/reset.sh" >/dev/null 2>&1 && ok "skeleton reset to clean baseline"

echo ""; echo "============ RESULT: ${PASS} passed, ${FAIL} failed ============"
[ "${FAIL}" -eq 0 ] || exit 1
