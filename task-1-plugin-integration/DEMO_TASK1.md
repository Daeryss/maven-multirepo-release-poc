# Task 1 — Live Demonstration

A guided walkthrough you can run live, one script per step. Each script
is small, self-contained, and prints a coloured banner with what it is
doing and what to expect.

> Run all scripts from this directory:
> `~/Desktop/maven-multirepo-release-poc/task-1-plugin-integration/`

---

## The problem we are solving

The current release process relies on manual version bumping, manual
tagging, manual deploys, and manual coordination between developers.
Each release is a small ritual where a single typo (forgotten tag,
unreleased SNAPSHOT dependency, double-pushed version) can leave
artefacts in inconsistent state and cost engineering hours to recover.

We want a **single command** that automates the full release lifecycle
in one Maven JVM, with deterministic state transitions and a clear
rollback contract on failure.

## The solution we are demonstrating

Integrate **`unleash-maven-plugin`** (`com.itemis.maven.plugins:unleash-maven-plugin:2.10.0`)
into a sample Java/Maven project. After the integration, a single
invocation —

```
mvn -B unleash:perform
```

— performs every step of a release: version bump (SNAPSHOT → release),
build, tag, deploy to the artifact repository, version bump again
(release → next SNAPSHOT), and push of both commits and tag to the
remote. All driven by a workflow of named, individually-debuggable
CDI steps.

For this evaluation the "remote" is a local bare Git repository under
`.local/remote/` and the "Nexus" is a local file-based Maven
repository under `.local/maven-repo/`. This isolates the plugin's
behaviour from network, auth and external-service variables so the
evaluation is about the plugin and nothing else.

---

## Step-by-step

Each step below is one `./demo/NN-…sh` invocation. Run them in order.
Every script prints what it is doing and what to look for in its output.

### Step 1 — Reset to a clean baseline

Wipe any state left over from previous runs (`.local/`, inner `.git/`,
`target/`, partial unleash temp files). Restore `pom.xml` to the
canonical `1.0.0-SNAPSHOT` version stored in the outer Git repository.

```bash
./demo/01-reset.sh
```

After this step the project looks exactly like a fresh `git clone`.

### Step 2 — Bring up the local infrastructure

Create the two pieces of "infrastructure" the release needs:

- **Bare Git repository** at `.local/remote/unleash-poc-app.git` — plays
  the role of the project's GitHub remote.
- **File-based Maven repository** at `.local/maven-repo/{releases,snapshots}/`
  — plays the role of Nexus.

Then initialise the working repository, make the first commit, wire
`origin` to the bare remote, and push.

```bash
./demo/02-setup.sh
```

### Step 3 — Sanity-check that `mvn deploy` works

Before invoking unleash, verify the basic deploy path works on the
SNAPSHOT version. This catches misconfiguration cheaply — if a regular
`mvn deploy` fails, unleash will fail too, but later in the workflow,
after pom.xml has been rewritten and Git tags created.

```bash
./demo/03-sanity-deploy.sh
```

Expected: `BUILD SUCCESS` and a SNAPSHOT jar listed under
`.local/maven-repo/snapshots/...`.

### Step 4 — Run the actual release

Invoke `mvn -B unleash:perform`. The plugin walks its workflow:
`storeScmRevision` → `checkProjectVersions` → `setReleaseVersion` →
`buildReleaseArtifacts` → `tagScm` → `deployReleaseArtifacts` →
`setNextDevVersion` → `push`.

```bash
./demo/04-release.sh
```

Expected: `BUILD SUCCESS`, with timestamped log lines for each
workflow step.

### Step 5 — Verify the release outputs

Inspect the five artefacts a successful release must produce:

1. `pom.xml` bumped to `1.0.1-SNAPSHOT` (next dev cycle).
2. Git history has two new commits (release version + next-dev version).
3. Git tag `1.0.0` exists.
4. Released jar + pom + checksums are in `.local/maven-repo/releases/.../1.0.0/`.
5. Same artifact installed in `~/.m2/repository/...` for any downstream
   project on this machine.

```bash
./demo/05-verify.sh
```

This is the read-only "did it really work?" step. Use this output as
evidence in a release-notes ticket or a PR.

### Step 6 — *(optional)* Prepare a debug session

Download the `*-sources.jar` artefacts for the plugin so IntelliJ can
show real source code at breakpoints, then walk through how to set up
a Method Breakpoint and a Remote JVM Debug run configuration.

```bash
./demo/06-debug-prepare.sh
```

The script does the Maven side and prints exact instructions for the
IntelliJ side (open project, set breakpoint, configure attach).

> **🛑 Manual IntelliJ work between Step 6 and Step 7 — not skippable.**
>
> Step 7 will start Maven in JDWP mode and wait for an attach. Before
> running it, you **must** complete the IntelliJ side:
>
> 1. **Open the project** — `File → Open` → `unleash-poc-app/pom.xml`.
> 2. **Set a Java Method Breakpoint** — `Cmd+Shift+F8` → `+` →
>    `Java Method Breakpoint`:
>    - Class pattern: `com.itemis.maven.plugins.unleash.steps.actions.SetReleaseVersions`
>    - Method name: `execute`
> 3. **Create the Remote JVM Debug run configuration** — `Run → Edit
>    Configurations → +` → `Remote JVM Debug`:
>    - Name: `Maven Debug @ 5005`
>    - Host: `localhost`, Port: `5005`
>    - Use module classpath: `unleash-poc-app`
>
> Without the breakpoint, Maven runs end-to-end and the attach gives
> you nothing useful to inspect — the debug demonstration becomes
> a regular release. Step 7 reminds you of this with a 5-second
> Ctrl+C window.

### Step 7 — *(optional)* Run the release with debugger attached

Start `mvn -B unleash:perform` with the JVM in JDWP server mode on port
5005, suspended until IntelliJ attaches.

```bash
./demo/07-debug-run.sh
```

The script prints a pre-flight checklist (the same three items as the
note above) and pauses 5 seconds before launching Maven, giving you
time to abort if the breakpoint or the run config isn't ready.

When the script prints `Listening for transport dt_socket at address: 5005`,
switch to IntelliJ and click the green Debug bug for the
`Maven Debug @ 5005` configuration. The breakpoint set in step 6 will
fire when the workflow reaches `SetReleaseVersions.execute()`.

> **Caveat — child JVM gotcha.** The plugin's `BuildProject` step forks
> a child Maven JVM to run `mvn package` on the release-version pom.
> The child inherits `MAVEN_OPTS` and tries to bind to port 5005 as
> well, deadlocking. Hit your breakpoint, inspect what you need, then
> kill the process or `F9`-resume quickly. For a clean BUILD SUCCESS,
> use `./demo/04-release.sh` (no debugger).

---

## How to give this demo in 5 minutes

Open a terminal in this directory and chain the four core steps:

```bash
./demo/01-reset.sh && \
./demo/02-setup.sh && \
./demo/03-sanity-deploy.sh && \
./demo/04-release.sh && \
./demo/05-verify.sh
```

Pause between scripts to narrate. Each script's banner tells the
audience exactly what is about to happen.

For the optional debug section, start over with steps 1, 2, 6, 7 and
have IntelliJ open before you begin.

---

## Reference documents

- **`README.md`** — narrative, headline findings, configuration choices.
- **`HOW-TO-DEBUG.md`** — full debugging guide with troubleshooting table.
- **`RUNBOOK.md`** — a copy-paste-friendly version of this demo for
  reviewers who want to run it without needing the demo wrappers.
- **`logs/release-success.log`** — captured output of a successful run.
- **`unleash-poc-app/`** — the actual Maven project, with its own
  `bootstrap.sh` and `reset.sh`.
