# Fix — submodule-aware release for `unleash-maven-plugin`

This directory turns the multi-repo investigation from "here is why it breaks"
into "here is the change that makes it work". It is a minimal fork of
`unleash-scm-provider-git` 2.3.0 that lets `unleash:perform` release an
aggregator whose modules are `git submodule`s — and roll the submodules back
cleanly if the release fails.

- [`submodule-aware-commit.patch`](./submodule-aware-commit.patch) — the fix
  (+398 / −4 in one file, plus a 2-line POM change). Atomic publish adds a small
  separate jar — see [`publish-steps/`](./publish-steps/) and [`ATOMICITY-DESIGN.md`](./ATOMICITY-DESIGN.md).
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
   the `.git` gitlink file via `FileRepositoryBuilder.findGitDir`); if it is on a
   detached HEAD (as after `git clone --recurse-submodules`), put it back on its
   release branch first (`ensureOnBranch`); commit the change *there*, and push
   the submodule branch so the commit is reachable on its remote.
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

The compensation is **idempotent** (resetting to a revision that is already HEAD
is a no-op, so re-running is safe) and the force-push is **retried** (a transient
remote hiccup shouldn't leave a half-rolled-back release). Best-effort across all
submodules: every one is attempted even if an earlier one fails.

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

## Failure modes & coverage

This implements Features 1 and 5 of [`../REQUIREMENTS.md`](../REQUIREMENTS.md):
submodule-aware commit, and rollback of a release that fails on a **graceful
workflow-step error** (e.g. a rejected deploy). The rollback is a hand-rolled
**saga**: each submodule commit has a compensating reset+force-push, run from the
plugin's existing `TagScm` rollback chain.

The remaining gaps are not a flat list — they collapse onto three axes, plus
feature-completeness. Being explicit about which is which is the point.

### Axis 1 — Atomicity (the big one; Feature 4)

A true all-or-nothing release across N git remotes + an artifact repository needs
a coordinator (think 2-phase commit) or a durable saga. Three observed gaps are
all faces of *not having that*:

| Failure mode | Status |
|---|---|
| **Graceful failure (build/deploy) before publish** | ✅ **Handled by atomic-publish.** With `-Dunleash.atomicPublish=true` + the `publishScm` step, all pushes are deferred to one final phase, so a failure anywhere earlier leaves **zero** state on any remote — nothing to roll back. Verified by [`../test/run-atomic-publish.sh`](../test/run-atomic-publish.sh). |
| The rollback itself fails partway | ✅ **Handled.** Compensation is idempotent and the force-push is retried; all submodules are attempted even if one fails. |
| Process killed / power loss **during** the publish phase | ✅ **Handled.** `publishScm` journals its plan before pushing; the `recoverSubmodules` preflight step (runs first, before any POM edit) rolls the interrupted publish forward on the next run. Verified by [`../test/run-crash-recovery.sh`](../test/run-crash-recovery.sh). |
| Already-deployed artifacts are immutable | ✅ **Guarded and auto-bumpable.** The `burnGuard` step fails fast if the target version is already deployed (verified by [`../test/run-version-burning.sh`](../test/run-version-burning.sh)); `BurnAutoBumpStep` + `release-with-autobump.sh` rewrite POMs to the next free version in a preflight and then launch a fresh release JVM (verified by [`../test/run-autobump.sh`](../test/run-autobump.sh)). |

So *stage-local → publish-last* is implemented (see
[`ATOMICITY-DESIGN.md`](./ATOMICITY-DESIGN.md)), including `recoverSubmodules`
which closes the crash-during-publish window by rolling the journaled publish
forward. The immutable artifact repository remains the irreversible boundary;
`burnGuard` prevents reuse, and the auto-bump wrapper moves the next attempt to a
fresh version.

> **Negative result (worth recording).** A provider-only version of crash recovery
> was prototyped — persist the pre-release SHAs to a journal, and on the next
> release detect the journal and roll the orphaned submodule commits back. It was
> **reverted**: the recovery runs inside `commit()`, which is *after* the plugin's
> `SetReleaseVersions` step has already edited the submodule POMs, so the
> `reset --hard` wipes those in-flight edits and the re-run produces an
> *incoherent* release (the new tag points at pre-release submodule commits — a
> green build hiding a broken release). Safe recovery therefore needs a hook that
> runs **before** any POM is touched — which is plugin-level, not provider-level.
> This is exactly why true atomicity is the harder, plugin-side milestone.

### Axis 2 — Commit robustness (independent of atomicity)

| Failure mode | Note |
|---|---|
| Submodule in **detached HEAD** | ✅ **Handled.** A submodule checked out by `git clone --recurse-submodules` sits on a detached HEAD; committing there then fails to push (`Nothing to push`). `ensureOnBranch` detects this and checks the submodule back onto its release branch (from `.gitmodules`, else `origin/HEAD`, else `main`/`master`) before committing. Verified by [`../test/run-detached-head.sh`](../test/run-detached-head.sh). |
| Force-push vs revert on rollback | Hard-reset + force-push is honest for a commit pushed seconds earlier; on a long-lived shared branch a revert-commit would be safer. |

### Axis 3 — Concurrency / isolation

| Failure mode | Note |
|---|---|
| Submodule push rejected (non-fast-forward) | ✅ **Detected, not silent.** Before the first release commit in a submodule, `validateSubmoduleRemoteState` ls-remotes it and fails fast if the remote tip is not reachable from local HEAD (the push would be non-fast-forward) — **before any mutation**. As a backstop, `assertPushAccepted` inspects each submodule push/tag result and fails on `REJECTED_NONFASTFORWARD` (these previously passed silently). Mode: `-Dunleash.scmSafety=refuse`(default)`\|warn\|off`. Automatic rebase/merge is the deeper, unbuilt option. Verified by [`../test/run-scm-safety.sh`](../test/run-scm-safety.sh). |
| Two releases at once | No locking. This is isolation (ACID's "I"), adjacent to atomicity. |

### Feature-completeness (not reliability)

- **Submodule tagging** — ✅ done: each submodule is tagged in its own repo as
  `<submodule>-<tag>` (e.g. `service-a-1.0.0`) at the released commit, deferred
  under atomic mode and rolled back on failure (`test/run-submodule-tags.sh`).
- **Nested submodules** — only top-level `.gitmodules` entries are handled.

> Cyclic dependency graphs are **not** in any of these tables: Maven rejects a
> cyclic reactor with `ProjectCycleException` before unleash runs, so the release
> fails fast with zero SCM side-effects. (Verified.)

## Where to start (development roadmap)

Ordered by value-for-effort, with concrete entry points:

1. ~~**Detached-HEAD robustness.**~~ ✅ **Done** — `ensureOnBranch` in
   `commitInSubmodule` checks a detached submodule back onto its release branch
   before committing. Verified by [`../test/run-detached-head.sh`](../test/run-detached-head.sh).

2. **Make the saga durable + idempotent (the Feature 4 milestone).**
   - ✅ **Done:** `rollbackSubmodules` is idempotent and retries transient push
     failures (closes the "rollback fails partway" gap above).
   - ⛔ **Tried provider-only crash recovery and reverted it** — see the *Negative
     result* above. A durable journal + recover-on-next-release corrupts the
     in-flight release because recovery runs after the POMs are edited.
   - ✅ **Done: *stage-local → publish-last*.** Provider atomic-mode defers all
     pushes; the separate [`publish-steps/`](./publish-steps/) jar's `publishScm`
     step (added last via the [`atomic-workflow`](./atomic-workflow) descriptor)
     pushes everything in one final phase. No plugin fork. A graceful failure
     before publish leaves zero remote state — verified by
     [`../test/run-atomic-publish.sh`](../test/run-atomic-publish.sh).
   - ✅ **Done: crash-*during*-publish recovery.** `publishScm` journals its plan;
     the `recoverSubmodules` preflight step rolls an interrupted publish forward —
     verified by [`../test/run-crash-recovery.sh`](../test/run-crash-recovery.sh).

3. ✅ **Done: version burning (Feature 6).** The `burnGuard` step refuses to
   clobber an already-deployed version and reports the next free one — verified by
   [`../test/run-version-burning.sh`](../test/run-version-burning.sh). The
   `BurnAutoBumpStep` preflight plus `release-with-autobump.sh` then applies that
   next free version before starting a fresh release JVM — verified by
   [`../test/run-autobump.sh`](../test/run-autobump.sh).

4. **Concurrency.** Push submodules with the request's merge strategy instead of a
   bare push; add an advisory lock around a release. *Entry: `commitInSubmodule`
   push call + a lockfile in the parent repo.*

5. **Nested submodules.** Only top-level `.gitmodules` entries are handled today.
   (Submodule tagging — once a roadmap item here — is now implemented; see the
   feature-completeness note above and `test/run-submodule-tags.sh`.)

## Configuration

Every added behaviour is driven by `-D` flags and the `-Dworkflow=` descriptor —
the full reference (flags, defaults, workflows, and the honest boundaries) is in
[`CONFIGURATION.md`](./CONFIGURATION.md).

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
# portable in-place edit (works with both BSD/macOS and GNU sed)
sed -i.bak 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' parent-app/pom.xml && rm -f parent-app/pom.xml.bak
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

For the **atomic** path (*stage-local → publish-last*: all pushes deferred to a
final `publishScm` step), add the publish-steps jar and run with the atomic flag
and workflow:

```bash
./build-fork.sh                  # builds the provider fork AND the publish-steps jar
cd ../skeleton && ./bootstrap.sh
# parent-app must depend on the publish-steps jar too; then:
cd parent-app
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -Dunleash.atomicPublish=true -Dworkflow=../fix/atomic-workflow
```

`../test/run-atomic-publish.sh` does all of this and asserts both the green run
and the zero-remote-state-on-failure guarantee.
