#!/usr/bin/env bash
#
# Reset script for the multi-repo skeleton.
#
# Brings the skeleton back to its pristine "as-shipped" state — exactly
# what a reviewer who just ran `git clone` would see — so a fresh
# bootstrap + release attempt can be run from scratch.
#
# What it does, in order:
#
#   1. Removes derived state:
#        - .local/                     (bare remotes + Maven repo)
#        - parent-app/.git/            (inner working repo)
#        - service-{a,b}/.git/          (inner working repos)
#        - any target/ Maven build dirs
#        - .unleash-backup-pom.xml etc. unleash temp files
#
#   2. Restores all tracked files in the skeleton from the outer Git
#      repository's HEAD — recovers any pom.xml or .gitmodules edits
#      that an unfinished release run might have left in the working
#      tree.
#
#   3. Removes any UNTRACKED file inside parent-app/service-a/ and
#      parent-app/service-b/ — these are the transient submodule clones
#      created by bootstrap.sh's `git submodule add`. The tracked
#      placeholder files (.gitignore, pom.xml, src/) are left in place
#      because Step 2 already restored them.
#
# Use this whenever:
#   - A previous bootstrap or release attempt has left state behind.
#   - You want to demonstrate the failure from scratch (e.g. in a live
#     walkthrough — chain `./reset.sh && ./bootstrap.sh && cd parent-app && mvn …`).
#   - You're not sure what happened on disk and want a known-good baseline.
#
# Usage: ./reset.sh

set -euo pipefail

# Color codes — only when stdout is a TTY.
if [ -t 1 ]; then
    C_GREEN=$'\033[1;32m'
    C_BOLD=$'\033[1m'
    C_RESET=$'\033[0m'
else
    C_GREEN=''
    C_BOLD=''
    C_RESET=''
fi

SKELETON_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUTER_REPO_ROOT="$(cd "${SKELETON_DIR}/../.." && pwd)"
SKELETON_RELATIVE_PATH="task-2-multi-repo/skeleton"

cd "${SKELETON_DIR}"

echo "${C_BOLD}[reset] Skeleton root:${C_RESET} ${SKELETON_DIR}"
echo ""

# ----------------------------------------------------------------------
# 1. Remove derived state
# ----------------------------------------------------------------------
echo "[reset] Removing derived state..."

rm -rf .local

for d in parent-app service-a service-b service-c service-d; do
    rm -rf "${d}/.git"
    rm -rf "${d}/target"
done

# parent-app's .gitmodules file is created by bootstrap; it is also
# tracked in outer git, so step 2 restores it. Removing here so step 2
# can put back the canonical version.
rm -f parent-app/.gitmodules

# unleash temp files left by an interrupted run
find . -name "*.releaseBackup" -delete 2>/dev/null || true
find . -name "release.properties" -delete 2>/dev/null || true
find . -name ".unleash-backup-pom.xml" -delete 2>/dev/null || true
# multi-repo release artifacts (publish journal + metadata document + report)
find . -name ".unleash-publish-journal" -delete 2>/dev/null || true
find . -name "release-metadata.json" -delete 2>/dev/null || true
find . -name "release-report.md" -delete 2>/dev/null || true
find . -name "release-versions.yml" -delete 2>/dev/null || true

# ----------------------------------------------------------------------
# 2. Restore tracked files from outer Git's HEAD
# ----------------------------------------------------------------------
echo "[reset] Restoring tracked files from outer Git..."

if [ ! -d "${OUTER_REPO_ROOT}/.git" ]; then
    echo "[reset] ERROR: Outer Git repository not found at ${OUTER_REPO_ROOT}" >&2
    exit 1
fi

(
    cd "${OUTER_REPO_ROOT}"
    git checkout HEAD -- "${SKELETON_RELATIVE_PATH}"
)

# ----------------------------------------------------------------------
# 3. Clean up transient submodule-clone content under parent-app/
# ----------------------------------------------------------------------
echo "[reset] Cleaning transient submodule clones inside parent-app/..."

# Walk untracked files reported by outer git and remove them — but only
# inside parent-app/service-{a,b,c,d}/, since those are the directories that
# bootstrap.sh re-populates as submodules.
(
    cd "${OUTER_REPO_ROOT}"
    git ls-files --others --exclude-standard \
        "${SKELETON_RELATIVE_PATH}/parent-app/service-a/" \
        "${SKELETON_RELATIVE_PATH}/parent-app/service-b/" \
        "${SKELETON_RELATIVE_PATH}/parent-app/service-c/" \
        "${SKELETON_RELATIVE_PATH}/parent-app/service-d/" \
        | while read -r file; do
            rm -f "${file}"
        done

    # Drop empty directories left behind, except the directories that
    # are themselves tracked by outer git.
    find "${SKELETON_RELATIVE_PATH}/parent-app/service-a" \
         "${SKELETON_RELATIVE_PATH}/parent-app/service-b" \
         "${SKELETON_RELATIVE_PATH}/parent-app/service-c" \
         "${SKELETON_RELATIVE_PATH}/parent-app/service-d" \
         -type d -empty -delete 2>/dev/null || true
)

# ----------------------------------------------------------------------
# Final sanity check
# ----------------------------------------------------------------------
echo ""
echo "${C_GREEN}[reset] Done.${C_RESET} Final state:"
echo ""

if [ -d "${SKELETON_DIR}/.local" ]; then
    echo "  ⚠ .local/ still present — manual cleanup may be needed"
else
    echo "  ✓ .local/                        absent"
fi

for d in parent-app service-a service-b service-c service-d; do
    if [ -d "${SKELETON_DIR}/${d}/.git" ]; then
        echo "  ⚠ ${d}/.git still present"
    else
        echo "  ✓ ${d}/.git                  absent"
    fi
done

echo ""
echo "Tracked source files restored to HEAD:"
(
    cd "${OUTER_REPO_ROOT}"
    if git status -s "${SKELETON_RELATIVE_PATH}" | grep -q .; then
        echo "  ⚠ working tree has uncommitted changes:"
        git status -s "${SKELETON_RELATIVE_PATH}" | sed 's/^/    /'
    else
        echo "  ✓ clean (outer git status is empty for the skeleton)"
    fi
)

echo ""
echo "Ready for:"
echo "  ./bootstrap.sh                                    (recreate .local + submodules)"
echo "  cd parent-app && MAVEN_OPTS=\"--add-opens ...\" \\"
echo "    mvn -B unleash:perform -DenableLogTimestamps=true   (reproduce the failure)"
