# Fix — submodule-aware release for `unleash-maven-plugin`

This directory turns the multi-repo investigation from "here is why it breaks"
into "here is the change that makes it work". It is a minimal fork of
`unleash-scm-provider-git` 2.3.0 that lets `unleash:perform` release an
aggregator whose modules are `git submodule`s — and roll the submodules back
cleanly if the release fails.

- [`submodule-aware-commit.patch`](./submodule-aware-commit.patch) — the fix
  (+260 / −2 in one file, plus a 2-line POM change).
- [`build-fork.sh`](./build-fork.sh) — clones upstream @ `2.3.0`, applies the
  patch, installs `unleash-scm-provider-git:2.3.0-submodule-aware` to `~/.m2`.

## The bug, in one sentence

`ScmProviderGit.commit()` stages every changed `pom.xml` — including
`service-a/pom.xml` — into the **parent** repository's index. The parent tracks
`service-a` only as a `160000` gitlink pointer, not as a directory of files, so
JGit throws `Entry not found by path: service-a/pom.xml` and the release rolls
back. (Full walkthrough in [`../ANALYSIS.md`](../ANALYSIS.md).)

## The fix

`commit()` now detects, from `.gitmodules`, which of the paths it was asked to
commit live inside a submodule, and routes them correctly:

1. **Partition** the requested paths into *parent-owned* paths and
   *submodule-owned* paths (grouped by submodule).
2. For each touched submodule: open the submodule's **own** repository (resolving
   the `.git` gitlink file via `FileRepositoryBuilder.findGitDir`), commit the
   change *there*, and push the submodule branch so the commit is reachable on
   its remote.
3. Back in the parent, stage the **updated gitlink pointer** (`git add service-a`)
   instead of the non-existent file path, and commit that alongside the parent's
   own changes.

This covers both commit call sites in the plugin's workflow — the pre-tag
release-version commit (inside `tag()`) and the next-development-version commit
(`SetNextDevVersion`) — because both funnel through `commit()`.

**Backwards compatible by construction:** when `.gitmodules` is absent the
submodule set is empty, every new branch is skipped, and the method behaves
exactly as upstream. Single-repo releases are unaffected.

## Rollback on failure (Feature 5)

A release that pushes into submodules and *then* fails (say, the deploy is
rejected) must not leave those commits stranded. The fix handles this **without
modifying the plugin**, by reusing the plugin's existing rollback chain:

- `commitInSubmodule()` records each submodule's HEAD **before** its first
  release commit.
- The plugin's `TagScm` rollback hook already calls `ScmProvider.revertCommits()`
  when a step fails. The fix extends `revertCommits()` to first roll every touched
  submodule back to its recorded pre-release revision (hard reset + force-push),
  then let the parent revert restore the gitlink pointers to match.

Demonstrated by [`../demo/07-rollback-on-failure.sh`](../demo/07-rollback-on-failure.sh),
which injects a deploy failure after the submodule pushes and verifies that both
submodule remotes and the parent tag are restored to their pre-release state
(evidence: [`../logs/parent-release-rollback.log`](../logs/parent-release-rollback.log)).

## Verified result

With the fork wired into the PoC's `parent-app/pom.xml`, `mvn unleash:perform`
on the aggregator reaches **BUILD SUCCESS**. Observed end state:

- `service-a` and `service-b` each get a release commit in their own repo,
  pushed to their own remote.
- The parent's tag `1.0.0` records gitlink pointers that **are reachable on the
  submodule remotes** (the exact invariant the original plugin violated).
- Released artifacts `service-a:1.0.0`, `service-b:1.0.0`, `parent-app:1.0.0`
  are deployed; `service-b-1.0.0.pom` correctly depends on `service-a:1.0.0`
  (not the SNAPSHOT).
- Working trees advance to `1.0.1-SNAPSHOT` for the next cycle.
- On an injected mid-release failure, both submodule remotes and the parent tag
  are restored to their pre-release state (see Rollback above).

## Honest boundaries (what this fix does *not* do)

This implements Features 1 and 5 of the programme in
[`../REQUIREMENTS.md`](../REQUIREMENTS.md). Still deliberately out of scope:

- **True atomicity (Feature 4).** Submodule rollback compensates failures that the
  plugin's rollback chain actually catches (a failing workflow step). It does
  **not** protect against a process that dies *between* a submodule push and the
  parent push — there is no rollback hook to run then. A real guarantee needs the
  prepare-all-locally-then-push-all ordering described in REQUIREMENTS, so nothing
  reaches any remote until everything is ready.
- **Submodule tagging.** Only the parent is tagged `1.0.0`; the submodules are
  released as commits, not tags.
- **Force-push vs revert.** Rollback restores submodules by hard-reset +
  force-push — honest for a commit pushed seconds earlier, but on a long-lived
  shared branch a revert-commit would be safer.

These are the next features, not regressions — spelled out so a reviewer can see
exactly where the demonstrated capability ends.

## How to run

The skeleton ships pointing at the **stock** provider (`2.3.0`) so the default
demo reproduces the failure. The simplest way to run a green release with this
fork is the demo step that builds it, switches the provider, and releases:

```bash
../demo/06-apply-fix-and-release.sh
```

Manual equivalent:

```bash
./build-fork.sh                 # build + install the fork to ~/.m2
cd ../skeleton && ./bootstrap.sh
sed -i '' 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' parent-app/pom.xml
cd parent-app
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform
```

To watch the **rollback** path instead (inject a deploy failure after the
submodule pushes and verify everything is restored):

```bash
../demo/07-rollback-on-failure.sh
```
