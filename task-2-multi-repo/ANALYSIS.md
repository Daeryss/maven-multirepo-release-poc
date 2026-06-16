# Multi-Repo Release Analysis

This document examines `unleash-maven-plugin`'s behaviour when asked to
release an aggregator project whose modules live in independent Git
repositories included via `git submodule`. The reference target structure
is `invesdwin-oss`.

## The structural mismatch

Maven and Git have **two different mental models** of an aggregator project,
and the multi-repo release problem lives in the gap between them:

|  | Maven sees | Git sees |
|---|---|---|
| `parent-app/` | A `pom.xml` with `<modules>` listing `service-a`, `service-b`. | A working directory containing `.gitmodules` plus two **submodule pointer entries** (Git tree mode `160000`) — one SHA per submodule. |
| `parent-app/service-a/` | A submodule with its own `pom.xml`. | A *separate Git repository* with its own history, branches, tags. |
| When versions change… | All sub-poms must be edited and re-committed atomically. | Each submodule has its own working tree and its own commit; the parent only commits an updated SHA pointer. |

Maven release plugins assume model #1. Git submodules force model #2. The
result is that any plugin treating `<modules>` as a uniform tree will sooner
or later try to write into a path that, from Git's perspective, **does not
exist in the parent repository at all**.

## What the PoC reproduces

The skeleton has:

```
skeleton/
├── service-a/                ← independent Git repo (standalone)
├── service-b/                ← independent Git repo (depends on service-a)
├── service-c/                ← independent Git repo (depends on service-a)
├── service-d/                ← independent Git repo (depends on service-b)
├── parent-app/               ← independent Git repo
│   ├── pom.xml (aggregator, <modules> = service-a..d)
│   ├── .gitmodules
│   └── (service-a..d mounted as submodules)
└── .local/remote/{parent-app,service-a,service-b,service-c,service-d}.git
```

The cross-repo Maven dependencies are deliberate and form a small but real
graph:

```
        service-a            (standalone)
        /        \
   service-b    service-c    (both depend on service-a — a "fork")
       |
   service-d                 (depends on service-b — chain d → b → a)
```

It exercises both shapes that make multi-repo coordination hard: two
independent consumers of the same submodule, and a transitive chain that forces
a topological release order (`a` before `b`/`c`, `b` before `d`).

## What unleash actually does, step by step

The recorded run of `mvn unleash:perform` on `parent-app`
(`logs/parent-release-attempt.log`) tells a clear story.

### Steps that succeeded

```
17:38:27  Maven reactor enumerated:
            Service A  [1/3]
            Service B  [2/3]
            Parent App [3/3]
17:38:29  Service A SUCCESS (compiled, packaged, installed locally)
17:38:29  Service B SUCCESS (compiled, packaged, installed locally)
17:38:29  Parent App SUCCESS
17:38:29  Tagging local and remote SCM repositories.
17:38:29  Git - Tagging local repository with '1.0.0'
17:38:29  Git - Committing local changes.        ← release version commit
17:38:29  Git - Commit finished successfully. New revision is: 1c8a7f7…
17:38:29  Git - Tag creation finished successfully. New revision is: 7985f75…
```

So Maven, in **its** model of the aggregate, successfully built every
module and then committed the bumped poms (1.0.0) to **parent-app's**
Git repo. Tag `1.0.0` was created on the parent.

### Step that failed

```
17:38:29  Git - Committing local changes.         ← next dev-version commit (1.0.1-SNAPSHOT)
[ERROR]   An exception was caught while processing the workflow step with id 'setDevVersion'.
org.eclipse.jgit.api.errors.JGitInternalException: Entry not found by path: service-a/pom.xml
    at org.eclipse.jgit.api.CommitCommand.createTemporaryIndex (CommitCommand.java:467)
    at com.itemis.maven.plugins.unleash.scm.providers.ScmProviderGit.commit (ScmProviderGit.java:346)
    at com.itemis.maven.plugins.unleash.util.DevVersionUtil.commitChanges (DevVersionUtil.java:108)
    at com.itemis.maven.plugins.unleash.steps.actions.SetNextDevVersion.execute (SetNextDevVersion.java:69)
```

The plugin had bumped `service-a/pom.xml` and `service-b/pom.xml` on disk
to their next development versions and then asked JGit to commit those
files **into the parent-app repository**. JGit refused: `service-a/pom.xml`
is not an entry in parent-app's tree at all — what is there is a `160000`
submodule pointer.

This is the structural mismatch made executable.

### Step that recovered

```
[INFO] Rolling back after execution errors - please find the error messages …
[INFO] Rollback of all pom changes necessary for setting of the development version …
[INFO] Rollback of SCM tag creation and POM modifications due to a processing exception.
[INFO] Git - Searching for Git tag '1.0.0'
[INFO] Git - Deleting Git tag
[INFO] Rollback of artifact-spy-plugin addition to the build configuration.
[INFO] Rollback of release version updating for all project modules
```

Credit where due: unleash's rollback machinery undid all the changes it had
made. The parent repo was returned to its pre-release state, the tag was
deleted, and the working directory poms were restored.

The artifacts that **were** installed into the local Maven cache during
the successful "Service A SUCCESS" / "Service B SUCCESS" phase are *not*
rolled back — once a Maven artefact is installed, it is installed. In a
real run with a remote `<distributionManagement>` URL, the situation
would be much worse: had the deploy step run before the failure, the
released versions would now sit immutable in Nexus — see "Beyond what
this PoC shows" below.

## Why exactly the plugin breaks here

`unleash-maven-plugin`'s default workflow is built around a single SCM
provider, configured per Maven project. The plugin's `ScmProviderGit`
treats the **directory tree of the Maven reactor** as the **directory
tree of one Git repository**.

Specifically:

1. The `BuildReleaseArtifacts` and `Install/Deploy` steps walk the
   Maven reactor — these are pure Maven operations and don't care about
   Git. They work.

2. The `TagScm` and `Commit*` steps, however, ask the Git provider to
   add and commit *every modified pom.xml* to the SCM repository **rooted
   at the project's basedir**, i.e. parent-app's repo.

3. JGit then attempts to add `service-a/pom.xml` to parent-app's index.
   Parent-app's index doesn't have such a path; it has a submodule entry.
   JGit raises `Entry not found by path`.

The plugin has no model of "this submodule is its own Git repository,
the commit needs to happen *over there* and then the parent needs to
update its pointer here". That model would require:

- A way to detect that a path within the reactor is actually a submodule.
- A way to switch to that submodule's SCM provider for commits inside it.
- A way to update the parent's submodule pointer once the child commit lands.
- A way to coordinate this so that all child commits succeed before any
  parent pointer commits, with rollback if any child fails.

None of these exist in 2.10.0.

## Rollback is incomplete in three different ways (observed live)

A close inspection of the working tree right after the failed
`unleash:perform` revealed that the rollback operates correctly at the
**Git history** level but leaves three subtler kinds of leftover state.
Each one is a separate failure mode:

### L1 — Parent commits and tags ✅

This part works. The release commit on parent-app is gone; the tag
`1.0.0` is gone; `git log --oneline` shows only the original two commits.
At the level of "what's in the parent's history", rollback is clean.

### L2 — Parent's staging area is not reset ⚠️

```
Staged:    1.0.0-SNAPSHOT → 1.0.1-SNAPSHOT     ← what unleash put in the index
Unstaged:  1.0.1-SNAPSHOT → 1.0.0-SNAPSHOT     ← what rollback put in the working tree
```

Rollback restored the working tree to `1.0.0-SNAPSHOT` but **did not
reset Git's staging area**. The staged content is still
`1.0.1-SNAPSHOT`. To `git diff HEAD` they cancel out (and look clean),
but `git status -s` shows `MM` and a careless `git commit` (without
re-running `git add`) would commit the stale staged content.

This is subtle. It will not trip up anyone who routinely does
`git add -p` before commits — but in CI scripts that just call
`git commit -am` after a release, it can land an unintended version
bump as a "phantom" commit.

### L3 — Submodule working trees are not touched 🔴

Inside `service-a/` and `service-b/`, the pom.xml has been modified by
unleash's pom rewriter and **never restored**. Two distinct things show
up in the diff:

1. **Version is correct** (`1.0.0-SNAPSHOT`). The rollback's "verb"
   (what version was supposed to be) was applied to the file.
2. **Format is irreversibly changed**:

   ```diff
   -<?xml version="1.0" encoding="UTF-8"?>
   -<project xmlns="..." xmlns:xsi="..." xsi:schemaLocation="...">
   +<?xml version="1.0" encoding="UTF-8" standalone="no"?><project xmlns="..." xmlns:xsi="..." xsi:schemaLocation="...">
   ```

   This happens because unleash parses pom.xml through a DOM library,
   modifies the model, and re-serializes — and the serializer adds the
   `standalone` attribute and collapses the multi-line namespace
   declaration onto one line. The rollback works on the *model*
   (version), not on the *file bytes*; the formatting differences
   persist.

The deeper reason this can't be fixed without architectural changes:
**the submodule directories are separate Git repositories**. Parent-app's
rollback hooks operate on parent-app's `.git/`. They have no view into
`service-a/.git/` or `service-b/.git/` — at all. To restore the
submodule pom files, the plugin would need to invoke
`git checkout -- pom.xml` *inside each submodule's working tree*, which
in turn requires knowing they are submodules in the first place. That
entire mental model is exactly what is missing (see
`REQUIREMENTS.md` Feature 5).

### Summary of rollback semantics

| Layer | What rollback does today | What's actually needed |
|---|---|---|
| Parent's history (commits, tags) | ✅ Cleaned | ✅ Sufficient |
| Parent's staging area | ❌ Left dirty | Reset to HEAD |
| Parent's working tree | ✅ Version restored | ✅ Sufficient (mostly) |
| Submodule's history | (no action) | Revert child commit if any |
| Submodule's working tree | (no action) | `git checkout -- pom.xml` per submodule |
| Local Maven repo | (no action) | Acceptable — installed snapshots are by design ephemeral |

So when claiming that "rollback works correctly", qualify it:
rollback works correctly **at the parent's history level**,
which is the loudest layer. The quieter L2 and L3 failures are real
and would surface on subsequent runs or commits if the operator is not
careful.

## Beyond what this PoC shows

The PoC fails *before* `deployReleaseArtifacts` because of a Git path
issue, but that's actually convenient — it means rollback is clean. The
more dangerous family of failures, which would happen on a more permissive
configuration or simpler error mode, is:

1. `service-a` releases successfully. `service-a-1.0.0.jar` is in Nexus.
   Nexus releases are **immutable**, so this version can never be released again.
2. `service-b`'s release starts. service-b's pom is bumped to depend on
   `service-a:1.0.0` (the just-released version) — fine.
3. service-b's release fails halfway, e.g. push rejected, network partition,
   tag conflict.
4. Plugin rolls back service-b. But service-a's release in Nexus is **not
   rollable**. Now we have:
   - `service-a:1.0.0` in Nexus (consumable by anyone).
   - `service-b:1.0.0` *not* in Nexus, and on the next attempt, service-b's
     pom must point at `service-a:1.0.1` because `1.0.0` cannot be re-released.
5. The parent's submodule pointer is in an inconsistent state, possibly
   pointing at a `service-a` commit that was created during the failed run.

This is the classic distributed-transaction problem applied to release
processes: there is no "two-phase commit" across N Git repos plus a
release repository. Without compensating actions or a "burned version"
strategy, the system ends up in states that are hard to reason about and
require manual intervention.

A solid multi-repo release tool must, at minimum, plan for:

- **Burning a version** when partial failure makes the original target
  unrecoverable (so future attempts pick a fresh version number).
- **Topological release order** based on cross-module dependencies
  (service-a before service-b because service-b depends on service-a).
- **Atomic-or-nothing** behaviour at the parent level — the parent's
  submodule pointer commit only lands if every child release succeeded.
- **Coordinated cross-pom version bumping** — when service-a is bumped
  to 1.0.0, service-b's `<dependency>` on it must follow.

These requirements are detailed in [`REQUIREMENTS.md`](./REQUIREMENTS.md).

## The fix, implemented

Feature 1 of that programme — submodule-aware commit — is implemented in
[`fix/`](./fix/) as a fork of `unleash-scm-provider-git` 2.3.0 (one file,
+757 / −4 — Feature 1 is its core; the later features share the same file).
`ScmProviderGit.commit()` now partitions the paths it is
asked to commit into parent-owned and submodule-owned, commits the
submodule-owned ones inside each submodule's **own** repository (resolving the
`.git` gitlink file via `FileRepositoryBuilder.findGitDir`) and pushes them, and
then records the **updated gitlink pointer** in the parent instead of the
non-existent file path. Both commit call sites in the workflow — the pre-tag
release-version commit and the `setDevVersion` commit — funnel through this one
method, so a single change covers both.

With the fork wired into the PoC, `mvn unleash:perform` reaches **BUILD
SUCCESS** (see [`logs/parent-release-success.log`](./logs/parent-release-success.log)).
Verified end state:

- `service-a` and `service-b` each receive a release commit in their own repo,
  pushed to their own remote.
- The parent's tag `1.0.0` records gitlink SHAs that **are reachable on the
  submodule remotes** — the exact invariant the stock plugin violated.
- `service-a:1.0.0`, `service-b:1.0.0` and `parent-app:1.0.0` are deployed, and
  `service-b-1.0.0.pom` depends on `service-a:1.0.0` (not the SNAPSHOT).

Feature 5 — submodule rollback — is implemented too, and reuses the plugin's
existing rollback chain rather than forking the plugin: `commitInSubmodule()`
records each submodule's pre-release HEAD, and the `revertCommits()` the plugin
already calls on failure (via `TagScm`'s rollback hook) now resets each touched
submodule back to that revision and force-pushes. An injected deploy failure
([`logs/parent-release-rollback.log`](./logs/parent-release-rollback.log),
runnable via `demo/07-rollback-on-failure.sh`) shows both submodule remotes and
the parent tag restored to their pre-release state — so a failed multi-repo
release leaves no partial state behind.

Atomicity (Feature 4) and version burning (Feature 6) are also implemented, on top
of this rollback, by a separate workflow-steps jar (no plugin fork): *stage-local →
publish-last* defers all Git pushes to a final `publishScm` step (so a failure
before publish leaves zero remote state), `recoverSubmodules` rolls a
crash-interrupted publish forward, and `burnGuard` refuses to clobber an
already-deployed version. The honest residuals — the artifact deploy is **not**
deferred (deployed artifacts are immutable), and `burnGuard` guards rather than
auto-bumps — are spelled out in [`fix/README.md`](./fix/README.md) and
[`fix/ATOMICITY-DESIGN.md`](./fix/ATOMICITY-DESIGN.md).

## Summary

| Question | Answer |
|---|---|
| Can stock `unleash-maven-plugin` release a multi-repo aggregator? | No. It fails deterministically on the `setDevVersion` step. |
| What kind of failure? | A structural one: the plugin treats the reactor as one Git tree and asks JGit to commit submodule paths into the parent repo. |
| Is rollback correct? | Yes, at the parent's history level — but with the quieter L2/L3 gaps noted above. |
| Are workarounds via configuration possible? | No. The plugin has no concept of submodules; it must be added at the SCM-provider or workflow-step level. |
| Can the plugin be extended to fix it? | Yes — and Feature 1 is implemented here ([`fix/`](./fix/)), producing a green, consistent multi-repo release. |
