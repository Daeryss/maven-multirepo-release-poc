# How-To: Debugging `unleash-maven-plugin` During Execution

This document explains how to attach a Java debugger to the
`unleash-maven-plugin` while it runs, so its internal logic — workflow steps,
SCM operations, version manipulation — can be inspected at the source-line
level. The same technique works for any Maven plugin.

## Approach in one sentence

Start Maven with the JVM in **JDWP server mode** (suspended on entry), then
attach IntelliJ IDEA's "Remote JVM Debug" run configuration to the listening
port.

## Prerequisites

- Maven (3.6+; 3.9.x tested).
- IntelliJ IDEA Community or Ultimate.
- The POC project from `unleash-poc-app/` already bootstrapped (see Task 1
  README); release will not actually run successfully without it, but
  breakpoints will still be hit on early steps.

## Background — why "remote" debugging

`mvn unleash:perform` is a **separate JVM process** spawned from the shell.
IntelliJ has no direct hook into it. The portable, language-standard solution
is the JDWP (Java Debug Wire Protocol):

1. Start the target JVM with the `-agentlib:jdwp=...` flag — this opens a
   debug-server socket inside the JVM.
2. Optionally `suspend=y` — the JVM blocks at startup until a debugger
   attaches. Critical here because the plugin can finish in seconds, faster
   than a manual attach.
3. From IntelliJ, run a "Remote JVM Debug" configuration that connects to
   that socket. From this point onward, breakpoints, watches, evaluations and
   step-debugging all work as if the code were running locally.

`mvnDebug` is a thin wrapper around Maven that pre-sets these JVM flags with
sensible defaults (port `8000`, `suspend=y`).

## Step-by-step

### 1. Download the plugin sources into the local Maven repository

Without source jars, IntelliJ would only show decompiled bytecode at
breakpoints. With them, you see the real Java source.

```bash
cd unleash-poc-app

mvn dependency:get \
  -Dartifact=com.itemis.maven.plugins:unleash-maven-plugin:2.10.0:jar:sources

mvn dependency:get \
  -Dartifact=com.itemis.maven.plugins:unleash-scm-provider-git:2.3.0:jar:sources
```

These sit in `~/.m2/repository/...` alongside the regular jars and are
automatically discovered by IntelliJ when you open the project.

### 2. Open the project in IntelliJ IDEA

```
File → Open → select unleash-poc-app/pom.xml → Open as Project
```

Wait for indexing. The plugin classes are now reachable via
`Cmd+O` / `Ctrl+N` because they live in declared dependencies.

### 3. Locate the entry point and set a breakpoint

In `unleash-maven-plugin` 2.10.0 the main Mojos are:

```
com.itemis.maven.plugins.unleash.UnleashMojo         ← goal: perform
com.itemis.maven.plugins.unleash.UnleashTychoMojo    ← goal: perform-tycho
com.itemis.maven.plugins.unleash.AbstractUnleashMojo ← shared parent class
```

Open `UnleashMojo` (`Cmd+O` → type `UnleashMojo`), navigate to the inherited
`execute()` method on `AbstractUnleashMojo`, and set a breakpoint on the
first statement of the body (left-click in the gutter).

For deeper exploration, useful workflow-step classes live under
`com.itemis.maven.plugins.unleash.steps.actions.*`. Particularly informative:

| Class | Stage of release |
|---|---|
| `CheckProjectVersions` | Initial validation of `-SNAPSHOT` versions |
| `StoreScmRevision` | Recording the rollback anchor |
| `SetReleaseVersion` | Rewriting `pom.xml` from SNAPSHOT to release |
| `BuildReleaseArtifacts` | Calling `package` on the release versions |
| `TagScm` | Creating the Git tag |
| `DeployReleaseArtifacts` | Uploading to the distribution repository |
| `SetNextDevVersion` | Bumping to the next `-SNAPSHOT` |

### 4. Create the IntelliJ Remote JVM Debug configuration

```
Run → Edit Configurations → + → Remote JVM Debug
```

| Field | Value |
|---|---|
| Name | `Maven Debug @ 8000` |
| Debugger mode | `Attach to remote JVM` |
| Transport | `Socket` |
| Host | `localhost` |
| Port | `8000` |
| Use module classpath | `unleash-poc-app` |
| JDK 9+ command-line | (auto-populated, leave default) |

Apply, OK.

### 5. Start Maven in debug mode

In a terminal:

```bash
cd unleash-poc-app

# mvnDebug listens on port 8000 with suspend=y already set.
# We still need MAVEN_OPTS for the Java-module workaround;
# mvnDebug honours MAVEN_OPTS additively.
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvnDebug unleash:perform -DenableLogTimestamps=true
```

You should see:

```
Listening for transport dt_socket at address: 8000
```

The JVM is paused waiting for the debugger.

### 6. Attach the debugger

In IntelliJ, click the **green bug** next to the `Maven Debug @ 8000`
configuration. The Debug tool window appears with output:

```
Connected to the target VM, address: 'localhost:8000', transport: 'socket'
```

Maven now resumes and runs until the first breakpoint, where execution
suspends and IntelliJ's stack-frame, variables and watch panels become
populated.

### 7. Drive the session

| Shortcut (macOS) | Action |
|---|---|
| `F8` | Step over |
| `F7` | Step into |
| `Shift+F8` | Step out |
| `F9` | Resume to next breakpoint |
| `Cmd+F8` | Toggle breakpoint |
| `Alt+F8` | Evaluate expression in current frame |

Useful evaluations during a release run:

- `project.getVersion()` — the current pom version at any step.
- `project.getScm().getDeveloperConnection()` — the SCM URL the plugin sees.
- Any `@Inject`'ed CDI bean is visible in the **Variables** panel as a field.

## Alternative — `MAVEN_OPTS` instead of `mvnDebug`

If the project requires a non-default port or a different `suspend` policy:

```bash
export MAVEN_OPTS="-agentlib:jdwp=transport=dt_socket,server=y,suspend=y,address=*:5005 \
                   --add-opens java.base/java.lang=ALL-UNNAMED \
                   --add-opens java.base/java.util=ALL-UNNAMED \
                   --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
mvn unleash:perform
unset MAVEN_OPTS   # !! important — every subsequent mvn would otherwise also wait for a debugger
```

Match the IntelliJ run configuration's port to whatever you put after
`address=`.

## Alternative — IntelliJ's "Debug Maven Goal"

For pure interactive use without leaving the IDE:

```
Maven tool window → Plugins → unleash → perform → right click → Debug
```

IntelliJ launches Maven with the right JVM flags and auto-attaches. Easier,
but less explicit; the CLI workflow is the one this guide documents because
it is the one a CI runner can replicate.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `Address already in use` on port 8000 | Previous `mvnDebug` session still running | `lsof -i :8000` then kill |
| IntelliJ shows `Connection refused` | Maven hasn't reached `Listening for transport...` yet | Wait for the message before attaching |
| Breakpoint icon turns to a question mark / a slashed circle | Source for the class is not on the IDE classpath | Re-run the `dependency:get -Dartifact=...:sources` command and re-index |
| Step-into goes into decompiled bytecode | Same — sources jar missing | Same fix |
| Maven exits before the breakpoint hits | `suspend=n` or `mvnDebug` was not used | Use `suspend=y` or stay on `mvnDebug` |
| `WELD-001524 ... not "opens java.lang"` again | `MAVEN_OPTS` not exported in this shell | Re-export, or move flags into `.mvn/jvm.config` |

## Long-term recommendation

Move the `--add-opens` flags into a project-level
`.mvn/jvm.config`:

```
--add-opens=java.base/java.lang=ALL-UNNAMED
--add-opens=java.base/java.util=ALL-UNNAMED
--add-opens=java.base/java.lang.reflect=ALL-UNNAMED
```

Maven picks this up automatically, no `MAVEN_OPTS` export needed. CI scripts
become one-line cleaner; debugging works the same way; new developers on the
team don't have to learn this footgun before they can release anything.
