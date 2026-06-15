# Task 1 — Plugin Integration & Debugging Workflow

**Goal:** integrate `unleash-maven-plugin` into a Java project, perform a full
release cycle, and document how to attach a debugger to the plugin during execution.

## TL;DR

A minimal Java/Maven project (`unleash-poc-app/`) was created and a complete
release cycle was performed against a local file-based Git remote and Maven
repository — both deliberately local to remove network/auth variables from
the evaluation. Key findings:

| | Result |
|---|---|
| Plugin integrates cleanly via `pom.xml` only | ✅ |
| Single goal `unleash:perform` runs the full lifecycle | ✅ |
| Tag, release commit, deploy and next-dev commit all atomic in one Maven JVM | ✅ |
| Works on Java 17+ out of the box | ❌ — needs `--add-opens` JVM flags |
| Plugin can be debugged with standard `mvnDebug` + IntelliJ Remote JVM Debug | ✅ |

The plugin is **technically viable for single-repo releases**. The main
operational caveat is the `--add-opens` requirement which must be encoded into
CI scripts. Multi-repo behaviour is the subject of Task 2.

## How to reproduce

The project is fully self-contained — no GitHub, no Nexus, no credentials needed.

```bash
cd unleash-poc-app

# 1. Create the local bare Git remote and Maven repository under .local/
./bootstrap.sh

# 2. Wire the local clone to that bare remote
git init -b main 2>/dev/null || true
git add . && git commit -m "Initial commit" 2>/dev/null || true
git remote remove origin 2>/dev/null || true
git remote add origin "file://$(pwd)/.local/remote/unleash-poc-app.git"
git push -u origin main

# 3. Sanity-check that mvn deploy works *before* asking unleash to do it
mvn -B clean deploy

# 4. Run the release
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform -DenableLogTimestamps=true
```

## Project layout

```
task-1-plugin-integration/
├── README.md                          ← this file
├── HOW-TO-DEBUG.md                    ← debug guide deliverable
├── logs/
│   └── release-success.log            ← full output of a successful run
└── unleash-poc-app/                   ← the Maven project itself
    ├── pom.xml                        ← plugin integration
    ├── bootstrap.sh                   ← one-shot local infrastructure setup
    ├── .gitignore
    ├── src/
    │   ├── main/java/com/example/poc/Greeter.java
    │   └── test/java/com/example/poc/GreeterTest.java
    └── .local/                        ← created by bootstrap.sh, git-ignored
        ├── remote/unleash-poc-app.git
        └── maven-repo/{releases,snapshots}
```

## Configuration choices and reasoning

### Why a local file:// "remote" instead of GitHub?

For a plugin evaluation, network and auth concerns are noise. A bare Git
repository under `.local/remote/` accepts pushes via `file://` — no SSH keys,
no tokens, no rate limits. Switching to a real remote later is a one-line
change in `pom.xml` (`<scm>` URL).

### Why a local file:// Maven repo instead of Nexus?

Same reasoning. `<distributionManagement>` accepts `file://` URLs and writes
artifacts in the **exact same layout** Nexus would use. The plugin does not
care what is behind the URL.

### Why `${project.basedir}` interpolation?

Hard-coded absolute paths would not survive checkout to a different machine.
Maven interpolates `${project.basedir}` at build time, so the same `pom.xml`
works from any directory.

### Why Java 11 source/target on a Java 21 JDK?

The plugin (`unleash-maven-plugin 2.10.0`, released 2019) and its embedded
CDI container (Weld 2.3.3, released 2016) predate the strict module-system
restrictions tightened in Java 16+. Compiling our project at Java 11 keeps
the artifact maximally portable; the runtime quirk surfaces in Maven's JVM
itself, which is why the workaround is a `MAVEN_OPTS` flag rather than a
project property.

## What worked first time

- Plugin discovery from Maven Central (`com.itemis.maven.plugins:unleash-maven-plugin:2.10.0`).
- The split between the plugin and its `unleash-scm-provider-git` SCM provider
  — the provider is wired as a `<dependency>` of the plugin itself, not as a
  project dependency.
- File-based SCM and Maven distribution. No tweaks needed.
- Tag creation, commit ordering, push, install, deploy — all sequential within
  a single Maven JVM (no fork-and-relaunch as in `maven-release-plugin`).

## Issues encountered (and what they teach)

### Issue 1 — Wrong goal name

**Symptom:**
```
[ERROR] Could not find goal 'perform-release' in plugin
        com.itemis.maven.plugins:unleash-maven-plugin:2.10.0
        among available goals perform, perform-tycho
```

**Cause:** I had assumed the goal was `perform-release` (which is the name in
the 3.x line of the plugin). In **2.10.0**, the goals are `perform` and
`perform-tycho` (the latter for OSGi/Tycho builds).

**Fix:** `mvn unleash:perform`.

**Takeaway:** plugin goal names are part of the public API but they are not
always stable across major versions. Always check available goals via
`mvn help:describe -Dplugin=...`.

### Issue 2 — Java module access denied for Weld

**Symptom:**
```
WELD-001524: Unable to load proxy class for bean ... :
ExceptionInInitializerError: Unable to make protected final
java.lang.Class java.lang.ClassLoader.defineClass(...) accessible:
module java.base does not "opens java.lang" to unnamed module
```

**Cause:** Weld 2.3.3 (which the plugin embeds) generates proxies via a
classpath path that requires reflective access to private members of
`java.lang.ClassLoader`. JDK 16 made these `private` by default; JDK 17 LTS
has the same restriction.

**Fix:** open the required modules from Maven's runtime JVM:
```bash
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED"
```

**Takeaway:** unleash on a modern JDK requires CI/Maven wrapper changes.
Fixed by setting `MAVEN_OPTS` either in the script that calls Maven, in
`.mvn/jvm.config` (preferred for project-level fix), or via Maven Wrapper.

A long-term improvement would be to upgrade the Weld dependency in the
plugin itself; that is forking territory, not configuration.

## Evidence — what the run produced

After a successful `unleash:perform`:

| Artefact | Location |
|---|---|
| Release tag `1.0.0` | local + bare remote |
| Release commit and "next dev cycle" commit | local + bare remote |
| `pom.xml` rewritten to `1.0.1-SNAPSHOT` | working tree |
| `unleash-poc-app-1.0.0.jar` | `.local/maven-repo/releases/com/example/poc/unleash-poc-app/1.0.0/` |
| `unleash-poc-app-1.0.0.pom` | same |
| `maven-metadata.xml` | same |
| Local install (`~/.m2/repository/...`) | mirrored locally too |

Excerpt from `logs/release-success.log`:

```
17:34:40,716  Git - Committing local changes.
17:34:40,722  Git - Pushing local changes to remote repository.
17:34:40,746  Git - Push finished successfully. New remote revision is: 6a6f0e2...
17:34:40,750  Installing the release artifacts into the local repository.
17:34:40,755  Deploying the release artifacts into the distribution repository
[INFO] Uploaded to local-releases: file://.../1.0.0/unleash-poc-app-1.0.0.jar (3.6 kB)
[INFO] BUILD SUCCESS
```

## Recommendation

For the single-repo case the plugin is suitable as a replacement for
`maven-release-plugin`. To adopt it as the team standard:

1. Pin to a known version (`2.10.0` here).
2. Encode the `--add-opens` flags in `.mvn/jvm.config` so every developer and
   CI runner gets them automatically.
3. Replace `file://` SCM/distribution with the production GitHub/Nexus URLs.
4. Wire the credentials in `~/.m2/settings.xml` (or via Maven's
   `--settings` flag in CI).

Multi-repo behaviour is examined in [`../task-2-multi-repo/`](../task-2-multi-repo/).
