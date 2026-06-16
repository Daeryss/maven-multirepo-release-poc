# Releasing multi-repo Maven aggregators with `unleash-maven-plugin`

**Author:** Ilias Miftakhov

An independent, reproducible investigation into one question:

> Can [`unleash-maven-plugin`](https://github.com/shillner/unleash-maven-plugin)
> drive a release of an aggregator project whose modules are **independent Git
> repositories** mounted via `git submodule` (the
> [`invesdwin-oss`](https://github.com/subes/invesdwin) layout)?

The short answer is *not out of the box* — and the reason is a clean structural
mismatch between how Maven and Git each model an aggregator. This repository
**reproduces the failure deterministically, explains it down to the JGit call
that throws, and then implements the fix that makes the release succeed — a
~760-line change to the Git SCM *provider* (a fork of `unleash-scm-provider-git`)
plus a small separate workflow-steps jar; the `unleash-maven-plugin` itself is not
forked.**

It is organised in two parts:

| Part | Question | Result |
|---|---|---|
| [Task 1](./task-1-plugin-integration/) | Does the plugin work for a normal single-repo project, and how do you debug it? | ✅ Viable (one JVM caveat). Full release cycle + debugger guide. |
| [Task 2](./task-2-multi-repo/) | Does it work for a `git submodule` multi-repo aggregator? | ❌ Fails deterministically → 🛠️ **fixed** with a submodule-aware SCM commit. |

## Layout

```
.
├── README.md                              ← this file
├── task-1-plugin-integration/             ← single-repo viability + debugging
│   ├── README.md                          ← narrative + headline findings
│   ├── RUNBOOK.md                         ← copy-paste reproduction
│   ├── HOW-TO-DEBUG.md                    ← attaching a debugger to the plugin
│   ├── DEMO_TASK1.md                      ← guided live-demo walkthrough
│   ├── demo/                              ← demo orchestration scripts (01-… 07-…)
│   ├── logs/release-success.log           ← evidence of a successful release
│   └── unleash-poc-app/                   ← the Maven project + bootstrap.sh
├── task-2-multi-repo/                     ← multi-repo limit + the fix
│   ├── README.md                          ← overview (failure → fix → green run)
│   ├── ANALYSIS.md                        ← what breaks, where, and why
│   ├── REQUIREMENTS.md                    ← the six features real multi-repo needs
│   ├── fix/                               ← 🛠️ the submodule-aware fix (patch + build)
│   ├── RUNBOOK.md · DEMO_TASK2.md · demo/  ← reproduction + guided demo
│   ├── test/run-tests.sh                   ← self-asserting integration suite (17 assertions)
│   ├── logs/parent-release-attempt.log     ← evidence of the deterministic failure
│   ├── logs/parent-release-success.log     ← evidence of the release after the fix
│   └── skeleton/                          ← parent + 4 submodule services PoC + bootstrap.sh
└── notes/                                 ← engineering write-up: method + AI workflow
```

## Headline findings

### Task 1 — single-repo integration

`unleash-maven-plugin` 2.10.0 integrates into a standard Maven project via
`pom.xml` alone. A full release cycle (snapshot → release → tag → deploy →
next-snapshot) runs successfully against a local file-based Git remote and
Maven repository — both deliberately local to remove network/auth variables.
The one real caveat: on any modern JDK the bundled Weld 2.3.3 CDI container
needs three `--add-opens` flags via `MAVEN_OPTS` (or `.mvn/jvm.config`).
[`HOW-TO-DEBUG.md`](./task-1-plugin-integration/HOW-TO-DEBUG.md) documents
attaching IntelliJ to the plugin over JDWP, with useful breakpoint targets.

### Task 2 — multi-repo strategy, and the fix

A PoC aggregator with four Git-submodule services (`service-a` standalone;
`service-b`, `service-c` depending on `service-a`; `service-d` depending on
`service-b`) makes the problem executable. The stock plugin **fails
deterministically** at the `setDevVersion` step:

```
JGitInternalException: Entry not found by path: service-a/pom.xml
    at ScmProviderGit.commit (ScmProviderGit.java:346)
    at SetNextDevVersion.execute (SetNextDevVersion.java:69)
```

**Cause:** the plugin treats the Maven reactor as one Git tree. When the
reactor's directories are submodules, it asks JGit to commit `service-a/pom.xml`
into the **parent** repository's index — where that path exists only as a
`160000` submodule pointer, not as a tracked file. Full walkthrough in
[`ANALYSIS.md`](./task-2-multi-repo/ANALYSIS.md).

**The fix** ([`task-2-multi-repo/fix/`](./task-2-multi-repo/fix/)) makes
`ScmProviderGit.commit()` submodule-aware: changes inside a submodule are
committed in the submodule's own repository and pushed, and the parent then
records the **updated gitlink pointer** instead of a non-existent file path.
With the fork wired in, `mvn unleash:perform` reaches **BUILD SUCCESS**: both
submodules are released, the parent's `1.0.0` tag points at submodule commits
that are reachable on their remotes, and `service-b-1.0.0` correctly depends on
`service-a:1.0.0`. Evidence:
[`logs/parent-release-success.log`](./task-2-multi-repo/logs/parent-release-success.log).

The work **covers all six concerns** of the programme in
[`REQUIREMENTS.md`](./task-2-multi-repo/REQUIREMENTS.md), with an honest split of
*who* provides each:

- **Built in this fork** — submodule-aware commit (1), submodule rollback (5),
  *stage-local → publish-last* Git atomicity (4: all Git pushes deferred to a final
  `publishScm` step + `recoverSubmodules` for crash-during-publish), burned-version
  protection and auto-bump (6: `burnGuard` refuses to clobber an already-deployed
  version; `BurnAutoBumpStep` can rewrite POMs to the next free version in a
  preflight), and per-module version policy via `release-versions.yml` (19).
- **Provided by Maven/unleash, and verified here** — topological release order (2,
  Maven's reactor) and cross-module version bumping (3, unleash).

Scope kept honest: Feature 4 is atomicity for the *Git* remotes (the artifact
**deploy is not deferred** — deployed artifacts are immutable); Feature 6's
auto-bump is a two-phase preflight + release wrapper, because Maven builds the
reactor model before workflow steps run. **All without forking the plugin** — the
workflow steps are contributed from a separate jar via CDI classpath scanning.
Residuals are stated, not hidden — see [`fix/`](./task-2-multi-repo/fix/).

## Reproduction

Both PoCs run with **no external dependencies** — no GitHub, no Nexus, no
credentials. Every URL is a `file://` reference, so checking out to any path
works.

Task 1 (single-repo, ≈10 s):

```bash
cd task-1-plugin-integration
./demo/01-reset.sh && ./demo/02-setup.sh && ./demo/03-sanity-deploy.sh \
  && ./demo/04-release.sh && ./demo/05-verify.sh
```

Task 2 — the failure, then the fix:

```bash
cd task-2-multi-repo

# 1. reproduce the deterministic failure with the stock plugin
./demo/01-reset.sh && ./demo/02-bootstrap.sh && ./demo/03-show-structure.sh \
  && ./demo/04-attempt-release.sh && ./demo/05-verify-rollback.sh

# 2. build the submodule-aware fix and run a green release (one step does it all)
./demo/06-apply-fix-and-release.sh

# 3. roll back a failed release (inject a deploy failure)
./demo/07-rollback-on-failure.sh
```

Or run the whole thing as an asserting test suite (stock fails → fix releases →
fix rolls back; 17 assertions, non-zero exit on any mismatch):

```bash
./task-2-multi-repo/test/run-tests.sh
```

## A note on AI assistance

This work was produced with an AI coding agent (Claude Code) in a tight
build-test-correct loop, and that workflow is disclosed transparently in
[`notes/`](./notes/) — tooling, role split, representative prompts, and two
concrete cases where the model was wrong and the running build caught it. AI
accelerated the work; the running PoC was always the final arbiter, and every
artefact here is defensible line by line.
