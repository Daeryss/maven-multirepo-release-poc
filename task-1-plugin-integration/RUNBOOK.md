# Task 1 — Step-by-Step Runbook

A copy-paste-able walkthrough that takes you from a fresh clone to a fully
released artifact, plus an optional debug session attached to the plugin.

Every code block is self-contained and can be pasted directly into a
terminal. Each step explains **what it does** and **what to expect**.

> **Conventions used here**
>
> - All commands assume you start each step from the project directory:
>   `task-1-plugin-integration/unleash-poc-app/`
> - Where a step uses environment variables, they are scoped to that
>   single command — nothing leaks between steps.
> - Expected output excerpts are shown after the most important commands
>   so you can sanity-check.

---

## 0. Prerequisites

You need the following installed on your machine before starting.

```bash
# Verify
java  -version    # JDK 11+ (tested on 17 and 21)
mvn   --version   # Maven 3.6+ (tested on 3.9.x)
git   --version   # any modern Git (tested on 2.50)
```

For the optional debug section (Steps 7–11) you also need:
- **IntelliJ IDEA** (Community is enough)
- **mvnDebug** is *not* used here because we use a custom port; the standard
  `mvn` invocation with `MAVEN_OPTS` is enough.

---

## 1. Clone the deliverable repository

If you received this as a checkout already, skip to Step 2.

```bash
git clone https://github.com/Daeryss/maven-multirepo-release-poc.git maven-multirepo-release-poc
cd maven-multirepo-release-poc/task-1-plugin-integration/unleash-poc-app
```

What you get on disk:

| File | Purpose |
|---|---|
| `pom.xml` | Maven project + integration of `unleash-maven-plugin` 2.10.0 |
| `bootstrap.sh` | Creates the local "remote" Git repo and the local Maven repo |
| `reset.sh` | Returns the project to a pristine pre-release baseline |
| `src/` | Trivial `Greeter` class + JUnit test, just so the project has *something* to compile |
| `GIT_HISTORY.txt` | Snapshot of the inner-repo Git log from a previous successful release run |
| `GIT_TAGS.txt` | Tags created by that previous run |

`.local/`, `target/`, and the inner working `.git/` are absent — they are
recreated below.

---

## 2. Bootstrap local infrastructure

This creates the two pieces that replace GitHub and Nexus for the PoC:

- **Bare Git repo** under `.local/remote/unleash-poc-app.git` — accepts
  pushes via `file://`, plays the role of the project's Git remote.
- **File-based Maven repository** under `.local/maven-repo/{releases,snapshots}/`
  — receives `mvn deploy` output, plays the role of Nexus.

```bash
./bootstrap.sh
```

Expected last lines:

```
[bootstrap] Done. Layout:
  .../.local/
  ├── remote/unleash-poc-app.git    ← bare Git remote
  └── maven-repo/
      ├── releases/                 ← releases (immutable)
      └── snapshots/                ← snapshots (mutable)
```

---

## 3. Wire the working repository to the bare remote

`bootstrap.sh` only creates the bare repo. We still need to initialise the
working repo here, commit the source, and point it at the bare as `origin`.

```bash
git init -b main
git -c user.email="ilias@local" -c user.name="Ilias" add .
git -c user.email="ilias@local" -c user.name="Ilias" \
  commit -m "Initial POC for unleash-maven-plugin evaluation"
git remote add origin "file://$(pwd)/.local/remote/unleash-poc-app.git"
git push -u origin main
```

Expected last line:

```
branch 'main' set up to track 'origin/main'.
```

> **Shortcut.** If the project has been touched before and you just want the
> baseline back, run `./reset.sh` instead of Steps 2 and 3 — it does both
> in one shot.

---

## 4. Sanity check — `mvn deploy` with the SNAPSHOT version

This step is **non-negotiable**. If a regular `mvn deploy` cannot publish
the SNAPSHOT, then `unleash:perform` will eventually fail at the same step,
but only *after* it has rewritten the pom and created a tag — which is
expensive to roll back. Always validate first.

```bash
mvn -B clean deploy
```

Expected last lines:

```
[INFO] Uploaded to local-snapshots: file://.../1.0.0-SNAPSHOT/...jar (3.4 kB)
[INFO] BUILD SUCCESS
```

Verify the artifact landed:

```bash
ls .local/maven-repo/snapshots/com/example/poc/unleash-poc-app/1.0.0-SNAPSHOT/
```

You should see the SNAPSHOT jar, pom and `maven-metadata.xml`.

---

## 5. Run the full release

`unleash:perform` does everything — version bump, tag, build, deploy,
next-dev-version bump, push — in a single Maven JVM. The two `MAVEN_OPTS`
flags below are required because the plugin's bundled Weld 2.3.3 needs
reflective access that Java 17+ blocks by default.

```bash
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true
```

The interesting lines in the output, in order, are:

```
Stored SCM revision before project release: <SHA>      ← rollback anchor
Updating project modules with release versions         ← pom: SNAPSHOT → release
Adding artifact-spy-plugin to the build configuration  ← internal helper
Starting release build.                                ← mvn package on the release version
Tagging local and remote SCM repositories.             ← Git tag created
Deploying the release artifacts ...                    ← upload to local Maven repo
Preparing project modules for next development cycle.  ← pom: release → next-SNAPSHOT
Push finished successfully.                            ← origin gets the new branch + tag
BUILD SUCCESS
```

---

## 6. Verify the release artefacts

Five things must now be true. Run these in order — each on its own line so
you can spot which one is wrong if anything is.

```bash
echo "=== pom version (should be next dev: 1.0.1-SNAPSHOT) ===" \
  && grep -m1 '<version>' pom.xml

echo "=== Git log (should have at least 3 commits) ==="          \
  && git log --oneline

echo "=== Git tags (should include 1.0.0) ==="                    \
  && git tag -l

echo "=== Released artefacts ==="                                  \
  && ls .local/maven-repo/releases/com/example/poc/unleash-poc-app/1.0.0/

echo "=== Local install in ~/.m2 ==="                              \
  && ls ~/.m2/repository/com/example/poc/unleash-poc-app/1.0.0/
```

If all five blocks show what their headers promise, the release succeeded.

---

## 7. Reset before the debug walkthrough

The release in Step 5 left the project at `1.0.1-SNAPSHOT`. If you want a
debug session to start from `1.0.0-SNAPSHOT` again, reset.

```bash
./reset.sh
```

Expected last lines:

```
[reset] Done. Final state:
  pom version : 1.0.0-SNAPSHOT
  inner git   : <SHA> Initial POC for unleash debug/release session
  ...
```

---

## 8. Pre-debug — download plugin sources

Without sources, IntelliJ would only show decompiled bytecode at
breakpoints. With them, you see the original Java code.

```bash
mvn dependency:get \
  -Dartifact=com.itemis.maven.plugins:unleash-maven-plugin:2.10.0:jar:sources

mvn dependency:get \
  -Dartifact=com.itemis.maven.plugins:unleash-scm-provider-git:2.3.0:jar:sources

mvn dependency:get \
  -Dartifact=com.itemis.maven.plugins:cdi-plugin-utils:3.4.0:jar:sources
```

Each command should end with `BUILD SUCCESS`.

---

## 9. Pre-debug — set a method breakpoint in IntelliJ

This avoids having to add the plugin to project `<dependencies>` (a hack
that pollutes the pom). Method breakpoints fire on a fully-qualified class
+ method match, regardless of whether the source is open in the IDE.

In IntelliJ:

1. **Open the project**: `File → Open` → choose `pom.xml` from
   `task-1-plugin-integration/unleash-poc-app/` → **Open as Project**.
   Wait for indexing.

2. **Open the breakpoints panel**: `Cmd+Shift+F8` (macOS) or
   `Ctrl+Shift+F8` (Linux/Windows).

3. Click **+** → **Java Method Breakpoint** and fill in:
   - **Class pattern**: `com.itemis.maven.plugins.unleash.steps.actions.SetReleaseVersions`
   - **Method name**: `execute`
   - **Method entry** ✓ (default), Method exit ☐

4. **Apply → Done**.

Optional: add a second method breakpoint on
`com.itemis.maven.plugins.unleash.steps.actions.TagScm` / `execute` so you
also break right when the Git tag is created.

---

## 10. Pre-debug — create a Remote JVM Debug run configuration

In IntelliJ:

1. `Run → Edit Configurations → + → Remote JVM Debug`
2. Set:
   - **Name**: `Maven Debug @ 5005`
   - **Debugger mode**: `Attach to remote JVM`
   - **Transport**: `Socket`
   - **Host**: `localhost`
   - **Port**: `5005`
   - **Use module classpath**: `unleash-poc-app`
3. **Apply → OK**.

> Why port 5005 and not the conventional 8000? On many machines port 8000
> is occupied by Prometheus or a local web server. 5005 is the
> Eclipse-historical alternative and is rarely taken. Adjust freely.

---

## 11. Run with debug attach

In a **terminal**:

```bash
MAVEN_OPTS="-agentlib:jdwp=transport=dt_socket,server=y,suspend=y,address=*:5005 \
            --add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true
```

Maven prints:

```
Listening for transport dt_socket at address: 5005
```

… and **freezes**. The JVM is paused waiting for the debugger to attach.

In IntelliJ, click the **green bug** next to `Maven Debug @ 5005`. The
Debug tool window opens and shows:

```
Connected to target VM, address: 'localhost:5005', transport: 'socket'
```

Maven now resumes. When `SetReleaseVersions.execute` is reached, IntelliJ
suspends and brings itself to the front, the breakpointed line is
highlighted, and the Variables / Stack frames panels populate.

### Useful interactions while paused

| Shortcut | Action |
|---|---|
| **F8** | Step over current line |
| **F7** | Step into method call |
| **Shift+F8** | Step out of current method |
| **F9** | Resume — run to next breakpoint or until BUILD SUCCESS |
| **Alt+F8** | Evaluate Expression — try `project.getVersion()`, `project.getArtifactId()` |

---

## 12. Caveat — child Maven JVMs

`unleash:perform`'s `BuildProject` workflow step **forks a child Maven**
to run `mvn package` on the release-version pom. That child JVM **inherits
`MAVEN_OPTS`** including the JDWP agent, so it tries to bind to port 5005
too — which is already taken by the parent — and the build deadlocks.

Two ways to avoid this:

1. **Don't drive a full release through the debugger.** Hit the breakpoint
   on the steps you want to inspect (`SetReleaseVersions`, `TagScm`,
   `DeployArtifacts`, etc.), confirm you can read state, then **F9** —
   *or kill the process* — once you have what you need. Re-run with the
   non-debug `MAVEN_OPTS` (Step 5) for a clean BUILD SUCCESS.

2. **Move JVM flags into `.mvn/jvm.config`** in the project root and tag
   them as parent-only. This is finer control but more involved. For a
   one-off case study evaluation, option 1 is enough.

---

## 13. Cleanup / reset between attempts

Whenever the project has been left in a partial-release state — pom at
`1.0.0` (no `-SNAPSHOT`), an `artifact-spy-plugin` block stuck in the
build, etc. — return to the baseline with:

```bash
./reset.sh
```

This is idempotent and safe to call any number of times.

---

## 14. Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Address already in use` on port 5005 | Previous Maven session still holding the port | `lsof -i :5005` then `kill <pid>` |
| `Listening for transport ...` does not appear | `MAVEN_OPTS` not exported into this shell | Re-paste the command exactly; the `\` at end of line is required |
| Maven exits before the breakpoint hits | `suspend=n` was used | Switch back to `suspend=y` (the default in this runbook) |
| Breakpoint never fires | Class pattern in IntelliJ contains a typo, or wrong project module is selected in the run config | Check **Class pattern** is exactly `com.itemis.maven.plugins.unleash.steps.actions.SetReleaseVersions` and run config's module is `unleash-poc-app` |
| `WELD-001524` reflection error | `--add-opens` flags are missing | Re-add all three — they are not optional on Java 17+ |
| `There are no snapshot projects that could be released!` | Pom is at a release version (e.g. `1.0.0`) instead of `-SNAPSHOT` | `./reset.sh` |
| `Non-readable POM ... no more data available` | Pom got truncated by an earlier text-edit experiment | `./reset.sh` (restores from outer Git) |
