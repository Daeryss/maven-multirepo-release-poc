# Task 2 — Live Demonstration

A guided walkthrough you can run live, one script per step. Each script
is small, self-contained, and prints a coloured banner with what it is
doing and what to expect.

> Run all scripts from this directory:
> `~/Desktop/maven-multirepo-release-poc/task-2-multi-repo/`

---

## The problem we are exploring

Many large multi-module projects (and notably the open-source
`invesdwin-oss`) are **collections of independent Git repositories**
glued together via `git submodule`.
A parent repo lists each module as a submodule pointer; the modules
themselves live in their own Git repositories with their own histories,
tags, and life cycles.

We want to release such an aggregator with one command. The tool we
already validated for the single-repo case is `unleash-maven-plugin`.
The question is: does it scale to this layout, or do we need to develop
custom extensions?

## The solution we are demonstrating

The honest answer is: **the plugin in its current form (2.10.0) cannot
release a multi-repo aggregator**, and the gap is structural — not a
configuration problem, not a missing flag.

The proof of this is a deterministic, reproducible failure on a minimal
PoC that mirrors the `invesdwin-oss` shape (parent + four submodule
services with a real cross-module dependency graph). The failure has a precise location
in the plugin's workflow and a precise cause, both of which point at
the same architectural assumption: **the plugin treats the Maven
reactor as one Git tree**, and that assumption breaks the moment the
reactor's directories become Git submodules.

The demo:

1. Sets up the multi-repo skeleton from scratch.
2. Visualises the structural mismatch between Maven's view and Git's
   view *before* the failure happens, so the error message in step 4
   reads as inevitable rather than mysterious.
3. Reproduces the failure with `mvn unleash:perform`.
4. Examines what the rollback actually undid — and didn't undo —
   across three distinct layers.

The plan to close the gap (six features in three implementation phases)
is in `REQUIREMENTS.md`.

---

## Step-by-step

### Step 1 — Reset to a clean baseline

Wipe any state left over from previous runs: `.local/` (bare remotes +
Maven repo), inner `.git/` directories, transient submodule clones
under `parent-app/`. Restore tracked source from outer Git so the
skeleton looks like a fresh clone.

```bash
./demo/01-reset.sh
```

### Step 2 — Bootstrap the multi-repo skeleton

Create five bare Git repositories (`parent-app.git`, `service-a.git`..
`service-d.git`) plus the file-based Maven repository, then wire
working copies and re-add `service-a`..`service-d` as **real Git
submodules** of `parent-app`.

```bash
./demo/02-bootstrap.sh
```

After this step:

- `parent-app/` is a Git repo with `.gitmodules` and four submodule
  pointers.
- `service-a/`..`service-d/` are independent Git repos pushed to
  their own bare remotes.
- The cross-module dependencies form a small graph: `b → a`, `c → a`
  (two consumers of `service-a`) and `d → b` (a transitive chain
  `d → b → a`) — exactly what makes topological ordering matter.

### Step 3 — Visualise "Maven view vs. Git view"

Before triggering the failure, look at the skeleton from both angles
side by side:

- **Maven sees**: `<modules>` lists `service-a`..`service-d` — to Maven
  these are ordinary nested modules in one reactor.
- **Git sees**: `parent-app`'s Git tree contains four entries with
  mode `160000` for `service-a`..`service-d` — these are submodule
  pointers, not directories of files.

```bash
./demo/03-show-structure.sh
```

This step is the most important for the audience. Once the structural
mismatch is concrete on screen, the failure in step 4 is obvious.

### Step 4 — Run the release on the aggregator (expect FAILURE)

Invoke `mvn -B unleash:perform` on `parent-app/`. The plugin gets
impressively far: Maven reactor builds all four modules, Git tag
`1.0.0` is created, the release-version commit lands in parent-app.
Then the workflow tries to commit the bumped pom.xml of the submodules
into parent-app's index — and JGit refuses with:

```
JGitInternalException: Entry not found by path: service-a/pom.xml
```

Because in parent-app's tree, `service-a/pom.xml` is not a tracked
file — there is only a submodule pointer.

```bash
./demo/04-attempt-release.sh
```

Expected: `BUILD FAILURE`, plus rollback output: tag deleted,
release-version commit reverted on parent-app.

### Step 5 — Inspect the rollback at three layers

The rollback claims to undo the release. A careful look reveals it
succeeds at one layer and fails at two others — yet another piece of
evidence that submodule support requires architectural changes, not
incremental tweaks.

```bash
./demo/05-verify-rollback.sh
```

The three layers the script walks through:

| Layer | What rollback did | Status |
|---|---|---|
| **L1 — Parent commits + tags** | Tag deleted, release commit reverted | ✅ Clean |
| **L2 — Parent staging area** | Working tree restored, but `git add` was never undone | ⚠ `MM`-state pom; trap for `git commit -am` |
| **L3 — Submodule working trees** | Versions reverted, but XML format permanently changed by parser cycle, and parent has no SCM context inside submodules to reach further | 🔴 Architecturally unreachable |

After step 5 you have everything you need to argue that **the right
fix is feature work in the plugin, not configuration tweaks**, and to
walk into `REQUIREMENTS.md`.

---

## How to give this demo in 5 minutes

Open a terminal in this directory:

```bash
./demo/01-reset.sh && \
./demo/02-bootstrap.sh && \
./demo/03-show-structure.sh && \
./demo/04-attempt-release.sh && \
./demo/05-verify-rollback.sh
```

Pause between scripts to narrate.

The single most impactful moment is step 3 → step 4: the audience sees
the submodule pointer, then a few seconds later sees JGit complain
about exactly that path. The failure is not a bug — it is the
architectural model speaking.

After step 5, segue into `REQUIREMENTS.md`:

> "So how do we close the gap? Six features in three phases.
> The MVP — Features 1 and 5 — would already make the plugin not
> crash on submodules and roll back cleanly. Features 2 and 3 are
> what makes it understand `invesdwin-oss`-style cross-module
> dependencies. Features 4 and 6 are operational hardening for
> partial-failure scenarios."

---

## Reference documents

- **`README.md`** — short overview, links the rest together.
- **`ANALYSIS.md`** — full technical breakdown of the failure, including
  the recently-added "three layers of rollback incompleteness" section
  that demo step 5 mirrors.
- **`REQUIREMENTS.md`** — the six features, three phases, with config
  sketches and an explanation of why true distributed atomicity is
  unachievable and what realistic bar to aim at instead.
- **`RUNBOOK.md`** — a copy-paste-friendly version of this demo for
  reviewers who want to run it without the demo wrappers.
- **`logs/parent-release-attempt.log`** — captured output of the
  failure run, byte-identical (modulo timestamps and SHAs) to what
  step 4 produces.
- **`skeleton/`** — the actual multi-repo PoC, with its own
  `bootstrap.sh` and `reset.sh`.
