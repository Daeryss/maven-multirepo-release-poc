# Task 2 — Multi-Repo Release: the limit, and a fix

**Goal:** determine whether `unleash-maven-plugin` can release an
`invesdwin-oss`-style application — a parent project that aggregates multiple
Maven modules which are themselves independent Git repositories included via
`git submodule` — and, if not, build what it takes to make it work.

## TL;DR

Out of the box, `unleash-maven-plugin` 2.10.0 **cannot** release a multi-repo
aggregator. The PoC in [`skeleton/`](./skeleton/) reproduces the failure
deterministically: the release dies at the `setDevVersion` step with
`Entry not found by path: service-a/pom.xml`, and the plugin's rollback reverts
the partial tag.

The cause is structural — a mismatch between Maven's mental model (one tree of
modules) and Git's (each submodule is a separate repository with its own commit
pointers). It is **not** fixable by configuration.

So this task also ships the fix. A backwards-compatible change to the Git SCM
*provider* ([`fix/`](./fix/), ~600 lines in one file — the plugin itself is not
forked) makes commits **submodule-aware**, and with it `mvn unleash:perform` on
the aggregator reaches **BUILD SUCCESS** — a
coordinated release across the parent and both submodules, verified consistent.

| Path | Content |
|---|---|
| [`ANALYSIS.md`](./ANALYSIS.md) | What the plugin does, where it breaks, and why — with the live rollback evidence |
| [`REQUIREMENTS.md`](./REQUIREMENTS.md) | The six features full multi-repo support needs, in three phases |
| [`fix/`](./fix/) | 🛠️ The submodule-aware fix: patch, build script, and design notes |
| [`logs/parent-release-attempt.log`](./logs/parent-release-attempt.log) | Maven log of the deterministic failure (stock plugin) |
| [`logs/parent-release-success.log`](./logs/parent-release-success.log) | Maven log of the green release (with the fix) |
| [`skeleton/`](./skeleton/) | The PoC: parent-app + service-a..d, wired as Git submodules |

## The PoC

```
skeleton/
├── service-a/         ← independent Git repo (standalone)
├── service-b/         ← independent Git repo (depends on service-a)
├── service-c/         ← independent Git repo (depends on service-a)
├── service-d/         ← independent Git repo (depends on service-b)
├── parent-app/        ← aggregator: <modules> = service-a..d; .gitmodules
└── .local/remote/{parent-app,service-a,service-b,service-c,service-d}.git
```

The cross-repo dependencies form a small but real graph — `a` standalone;
`b → a` and `c → a` (a fork: two consumers of the same submodule); `d → b`
(a transitive chain `d → b → a`). This forces a genuine topological release
order (`a` before `b`/`c`, `b` before `d`) and is exactly where multi-repo
version coordination gets hard.

`bootstrap.sh` builds the entire layout from scratch on any machine — it creates
the bare remotes, initialises each working copy, and wires the submodules using
the current absolute path — so a fresh `git clone` plus `./bootstrap.sh`
reproduces everything. No GitHub, no Nexus, no credentials.

## Reproduce the failure (stock plugin)

```bash
cd skeleton
./bootstrap.sh
cd parent-app
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true
```

Expected outcome (recorded in
[`logs/parent-release-attempt.log`](./logs/parent-release-attempt.log)):

```
[ERROR] An exception was caught while processing the workflow step with id 'setDevVersion'.
org.eclipse.jgit.api.errors.JGitInternalException: Entry not found by path: service-a/pom.xml
    at org.eclipse.jgit.api.CommitCommand.createTemporaryIndex (CommitCommand.java:467)
    ...
[INFO] Rolling back after execution errors ...
[INFO] Git - Deleting Git tag
```

Read [`ANALYSIS.md`](./ANALYSIS.md) for the full walkthrough.

## Apply the fix and run a green release

The skeleton ships pointing at the **stock** provider (so the demo above
reproduces the failure). One demo step builds the fork, switches parent-app onto
it, and runs the release:

```bash
./demo/06-apply-fix-and-release.sh
```

Or do it by hand:

```bash
cd fix && ./build-fork.sh        # builds unleash-scm-provider-git:2.3.0-submodule-aware into ~/.m2
cd ../skeleton && ./bootstrap.sh
# portable in-place edit (works with both BSD/macOS and GNU sed)
sed -i.bak 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' parent-app/pom.xml && rm -f parent-app/pom.xml.bak
cd parent-app
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform
```

Outcome (recorded in
[`logs/parent-release-success.log`](./logs/parent-release-success.log)):
**BUILD SUCCESS.** Both submodules get a release commit pushed to their own
remote; the parent's `1.0.0` tag records gitlink pointers that are reachable on
those remotes; `service-a:1.0.0`, `service-b:1.0.0` and `parent-app:1.0.0` are
deployed; and `service-b-1.0.0.pom` correctly depends on `service-a:1.0.0`.

## Roll back a failed release

A release that pushes into submodules and then fails must not strand those
commits. The fix also implements **submodule rollback** (Feature 5): it records
each submodule's pre-release revision and, on failure, resets and force-pushes
each one back — reusing the plugin's existing rollback chain, no plugin fork.

```bash
./demo/07-rollback-on-failure.sh   # injects a deploy failure, then verifies the rollback
```

This injects a deploy failure *after* the submodule pushes and confirms that both
submodule remotes and the parent tag are restored to their pre-release state
(evidence: [`logs/parent-release-rollback.log`](./logs/parent-release-rollback.log)).

See [`fix/README.md`](./fix/README.md) for how the fix works and exactly where
its guarantees end — boundaries are spelled out, not silently assumed. The full
release-domain backlog (24 capabilities, with honest done/partial/todo status)
lives in [`RELEASE-DOMAIN-SCOPE.md`](./RELEASE-DOMAIN-SCOPE.md).

## Tests

[`test/run-tests.sh`](./test/run-tests.sh) is a self-asserting integration suite
that drives the real Maven + unleash + JGit + submodule stack and exits non-zero
on any mismatch — three tests: **(A)** the stock plugin fails with the JGit
submodule-path error, **(B)** the fix produces a green, coherent release (tag
pointers reachable on submodule remotes; `service-b` depends on the released
`service-a`), **(C)** an injected deploy failure rolls every submodule and the
parent tag back to their pre-release state.

```bash
./test/run-tests.sh      # 17 assertions; the committed logs/ are produced by these runs
```

[`test/run-rollback-stages.sh`](./test/run-rollback-stages.sh) goes further on
the 4-service graph: for each of `service-a..d` it injects a deploy failure on
**that** service and asserts that **all four** submodule remotes and the parent
tag are restored — proving the rollback is correct no matter which stage fails.
It also reports which artifacts were already deployed (immutable, not rolled
back — the Feature 4/6 boundary).

```bash
./test/run-rollback-stages.sh    # 4 stages × full rollback verification
```

[`test/run-detached-head.sh`](./test/run-detached-head.sh) detaches every
submodule HEAD (as `git clone --recurse-submodules` leaves them) and asserts the
release still succeeds coherently — the `ensureOnBranch` robustness fix.

```bash
./test/run-detached-head.sh
```

[`test/run-atomic-publish.sh`](./test/run-atomic-publish.sh) exercises the
*stage-local → publish-last* atomicity (Feature 4 core): a green run publishes
everything in one final phase, and a deploy failure **before** that phase leaves
**zero** state on any remote (nothing to roll back). See
[`fix/ATOMICITY-DESIGN.md`](./fix/ATOMICITY-DESIGN.md).

```bash
./test/run-atomic-publish.sh
```

[`test/run-crash-recovery.sh`](./test/run-crash-recovery.sh) constructs a publish
interrupted mid-way (journal + a partially-pushed submodule) and asserts the
`recoverSubmodules` step rolls it forward on the next run.
[`test/run-version-burning.sh`](./test/run-version-burning.sh) deploys a 1.0.0
artifact then fails, and asserts the `burnGuard` step refuses to clobber the
burned version on retry (then a bumped release at 1.0.1 succeeds).

```bash
./test/run-crash-recovery.sh
./test/run-version-burning.sh
```

[`test/run-submodule-tags.sh`](./test/run-submodule-tags.sh) asserts that a
release tags each submodule in its own repo (`service-a-1.0.0`, anchored at the
released commit) — in normal mode, deferred-then-published in atomic mode, and
rolled back on a failed release (scope #4 + naming policy #16).

```bash
./test/run-submodule-tags.sh    # 27 assertions
```

[`test/run-scm-safety.sh`](./test/run-scm-safety.sh) diverges a submodule's
remote and asserts the release **fails fast before any mutation** with a clear
non-fast-forward message (scope #14/#15), leaving zero remote state — and that
`-Dunleash.scmSafety=off` bypasses the guard.

```bash
./test/run-scm-safety.sh    # 12 assertions
```

[`test/run-release-metadata.sh`](./test/run-release-metadata.sh) runs an atomic
release and validates the machine-readable `release-metadata.json` the
`recordReleaseMetadata` step writes (release version, parent, and per-submodule
branch / released commit / tag / artifact coordinates / published flag — scope #5).

```bash
./test/run-release-metadata.sh    # 26 assertions
```

[`test/run-plan-validate.sh`](./test/run-plan-validate.sh) exercises the read-only
**dry-run** (`-Dworkflow=fix/plan-workflow` — prints the release plan: versions,
tags, artifact coordinates, topological publish order) and **validate**
(`-Dworkflow=fix/validate-workflow` — branch state, remote sync, dependency cycle)
modes, asserting they make zero changes and that validate fails on a diverged or
detached submodule (scope #20/#21).

```bash
./test/run-plan-validate.sh    # 19 assertions
```

[`test/run-status-report.sh`](./test/run-status-report.sh) checks the operator
output: a green release writes a Markdown `release-report.md` (scope #22), and
the read-only `releaseStatus` diagnostic (`-Dworkflow=fix/status-workflow`)
diffs expected-vs-actual and reports FULLY / PARTIAL / NOTHING published per
module with a next action (scope #10/#13).

```bash
./test/run-status-report.sh    # 13 assertions
```

[`test/run-rollback-strategy.sh`](./test/run-rollback-strategy.sh) injects a
deploy failure under each `-Dunleash.rollbackStrategy`: `reset-force` (default,
rewrites the remote back), `revert` (revert commits pushed **without force** —
history preserved, protected-branch safe, scope #17) and `manual` (remote left
untouched with an advisory) — scope #9.

```bash
./test/run-rollback-strategy.sh    # 15 assertions
```

[`test/run-version-policy.sh`](./test/run-version-policy.sh) gives the four
services four distinct versions via `release-versions.yml` and asserts each is
released and tagged at its own version with the cross-dependency bumped
coherently (scope #19). [`test/run-autobump.sh`](./test/run-autobump.sh) burns
`1.0.0`, then `release-with-autobump.sh` auto-bumps to and releases `1.0.1`
without clobbering the burned version (scope #8).

```bash
./test/run-version-policy.sh    # 13 assertions
./test/run-autobump.sh          # 12 assertions
```
