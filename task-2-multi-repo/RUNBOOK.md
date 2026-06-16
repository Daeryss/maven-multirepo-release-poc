# Task 2 — Step-by-Step Runbook

A copy-paste-able walkthrough that reproduces the multi-repo release
**failure** documented in `ANALYSIS.md`. Unlike Task 1 where a green build
is the goal, here the deliverable is a **deterministic red build** showing
the exact integration boundary at which `unleash-maven-plugin` 2.10.0 stops
working when applied to a `git submodule`-based aggregator.

> **Conventions**: each code block is a copy-paste step. Commands assume
> you are in `task-2-multi-repo/skeleton/` unless stated otherwise.

---

## 0. Prerequisites

Same as Task 1 — see `task-1-plugin-integration/RUNBOOK.md` Step 0.

```bash
java -version    # JDK 11+
mvn  --version   # Maven 3.6+
git  --version
```

---

## 1. Clone the deliverable repository

```bash
git clone https://github.com/Daeryss/maven-multirepo-release-poc.git maven-multirepo-release-poc
cd maven-multirepo-release-poc/task-2-multi-repo/skeleton
```

What ships in `skeleton/`:

| Path | Purpose |
|---|---|
| `parent-app/pom.xml` | Aggregator pom listing `service-a`..`service-d` as `<modules>` |
| `parent-app/.gitmodules` | Submodule declarations pointing at the local bare repos |
| `service-a/pom.xml` | Standalone module — released independently in real life |
| `service-b/pom.xml` | Depends on `service-a:1.0.0-SNAPSHOT` — a cross-repo dependency |
| `service-c/pom.xml` | Also depends on `service-a` — a second consumer (a fork in the graph) |
| `service-d/pom.xml` | Depends on `service-b` — a transitive chain `d → b → a` |
| `bootstrap.sh` | Re-creates the local bare remotes and re-wires every working copy on demand |

`.local/`, the inner `.git/` directories of each working copy, and any Maven
build output are absent — they are recreated below by `bootstrap.sh`.

---

## 2. Bootstrap the multi-repo skeleton

`bootstrap.sh` does, in order:

1. Creates five bare Git repositories under `.local/remote/`:
   `parent-app.git`, `service-a.git`..`service-d.git`.
2. Initialises a working copy in `service-a/`..`service-d/`, commits
   their files, and pushes to their bare remotes.
3. Initialises the working copy in `parent-app/`, commits the parent pom,
   removes the placeholder `service-a/`..`service-d/` directories shipped
   in this repo, and **re-adds them as real Git submodules** pointing at
   the bare remotes from step 1.

```bash
./bootstrap.sh
```

Expected last lines:

```
[bootstrap] parent-app submodule status:
 <SHA>  service-a (heads/main)
 <SHA>  service-b (heads/main)
 <SHA>  service-c (heads/main)
 <SHA>  service-d (heads/main)
```

Verify the working trees and the .local/ structure:

```bash
ls -la .local/remote/
git -C parent-app submodule status
```

You should see five bare repos in `.local/remote/` and four
`heads/main`-tracked submodule pointers in `parent-app`.

---

## 3. Attempt the release on the parent aggregator

We now ask `unleash-maven-plugin` to release the whole multi-repo. The
expectation, documented in `ANALYSIS.md`, is that it **fails** at the
`setDevVersion` workflow step.

```bash
cd parent-app
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true \
  2>&1 | tee ../../logs/parent-release-attempt.local.log
```

Note the `2>&1 | tee ...` — this captures the entire output to a log file
side-by-side with the canonical `logs/parent-release-attempt.log` shipped
in the repo. Compare the two later if you wish.

---

## 4. Read the failure carefully

Maven gets impressively far before it breaks. The interesting log lines,
in order, are:

```
[INFO] Building Service A 1.0.0   [1/5]
[INFO] Building Service B 1.0.0   [2/5]
[INFO] Service A .................. SUCCESS
[INFO] Service B .................. SUCCESS
[INFO] Tagging local and remote SCM repositories.
[INFO] Git - Tagging local repository with '1.0.0'
[INFO] Git - Committing local changes.        ← release-version commit on parent-app
[INFO] Git - Tag creation finished successfully.

[ERROR] An exception was caught while processing the workflow step
        with id 'setDevVersion'.
org.eclipse.jgit.api.errors.JGitInternalException: Entry not found by path: service-a/pom.xml
    at org.eclipse.jgit.api.CommitCommand.createTemporaryIndex (CommitCommand.java:467)
    at com.itemis.maven.plugins.unleash.scm.providers.ScmProviderGit.commit (ScmProviderGit.java:346)
    at com.itemis.maven.plugins.unleash.util.DevVersionUtil.commitChanges (DevVersionUtil.java:108)
    at com.itemis.maven.plugins.unleash.steps.actions.SetNextDevVersion.execute (SetNextDevVersion.java:69)

[INFO] Rolling back after execution errors ...
[INFO] Git - Searching for Git tag '1.0.0'
[INFO] Git - Deleting Git tag
```

The **mechanical** read: unleash bumped the submodule poms to their next
SNAPSHOT versions on disk, and then asked JGit to commit those file paths
**into the parent-app repository's index**. JGit refuses — because in
parent-app's tree, `service-a/pom.xml` is not a tracked file, it is a
submodule pointer (`160000` mode).

The **conceptual** read: `unleash-maven-plugin` treats the Maven reactor
as a single Git tree. Once the reactor's directories are submodules with
their own Git repositories, this assumption breaks.

`ANALYSIS.md` has the full explanation; this RUNBOOK is for reproducing
the evidence.

---

## 5. Verify rollback was clean

The plugin's rollback machinery should have undone what was committed
locally. Check:

```bash
cd ~/Desktop/maven-multirepo-release-poc/task-2-multi-repo/skeleton/parent-app

echo "=== pom version (should still be 1.0.0-SNAPSHOT) ==="
grep -m1 '<version>' pom.xml

echo "=== Git log (no '[unleash-maven-plugin]' commits should remain) ==="
git log --oneline

echo "=== Git tags (should be empty — 1.0.0 tag must have been deleted) ==="
git tag -l
```

If `1.0.0` tag is still there or the pom shows `1.0.0` (no `-SNAPSHOT`),
rollback was incomplete. In our recorded run rollback succeeded, but with
a different failure shape it might not — that is part of the discussion in
`REQUIREMENTS.md` Section 5 ("Submodule-pointer rollback hooks").

---

## 6. Cleanup

To redo the experiment from scratch, just remove the working state and
re-bootstrap:

```bash
cd ~/Desktop/maven-multirepo-release-poc/task-2-multi-repo/skeleton

rm -rf .local
rm -rf parent-app/.git parent-app/.gitmodules
rm -rf service-a/.git service-b/.git service-c/.git service-d/.git
for s in a b c d; do
  git -C parent-app/service-$s checkout -- . 2>/dev/null || true
done

./bootstrap.sh
```

`bootstrap.sh` is idempotent — it skips parts that are already in the
right state.

---

## 7. What this run produces (recorded evidence)

The repository ships a captured log at
`logs/parent-release-attempt.log`. After running the steps above your
`logs/parent-release-attempt.local.log` should match it almost line-for-line
modulo timestamps and SHAs.

The evidence supports the case made in:

- **`ANALYSIS.md`** — what the plugin does, where it breaks, and why.
- **`REQUIREMENTS.md`** — the six features (in three phases) that close
  the gap, and the suggested implementation order.
- The top-level **`README.md`** for context and discussion topics.

---

## 8. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `bootstrap.sh` fails at `git submodule add ... protocol.file.allow` | Newer Git versions disallow `file://` submodule URLs by default | Already mitigated — script uses `git -c protocol.file.allow=always` |
| `mvn unleash:perform` fails at a different step than `setDevVersion` | Likely `WELD-001524` from missing `--add-opens` flags | Add the three flags in `MAVEN_OPTS` |
| `mvn unleash:perform` fails at `checkAether` saying `1.0.0` already deployed | A previous run of this RUNBOOK left releases in `.local/maven-repo/releases/` | `rm -rf .local && ./bootstrap.sh` |
| `Failed to get reachable remotes` from JGit | The `file://` URL in `.gitmodules` is from a different machine | Remove `parent-app/.git` and re-run `./bootstrap.sh` — it rewrites the URL using the local `$PWD` |
