# Future Tooling — What I Would Build at Production Scale

Evaluating `unleash-maven-plugin` and analysing multi-repo support made
visible a set of *meta-tooling opportunities* — agents, hooks,
skills, scripts that, if built, would make a team's interaction with
release plumbing dramatically smoother.

What follows is the list of those opportunities, anchored in the
actual gaps observed during this case study and grouped by where each
piece of tooling lives in the development lifecycle.

The intent is to demonstrate that AI-augmented engineering is not just
"chat with a model" — it has a meaningful productisation surface.

## 1. Maven plugin compatibility validator (pre-commit hook)

### Problem this solves

The case study burned non-trivial time on issues that a static check
could have caught instantly:

- The plugin goal name `perform-release` (drafted from 3.x recall) was
  not present in 2.10.0.
- The Weld 2.3.3 reflection issue would surface only at runtime on
  Java 17+.
- Sed-based pom edits silently produced invalid XML.

### What the tool does

A Git pre-commit hook (and equivalent CI step) that:

1. For every `<plugin>` declared in pom.xml, queries the local Maven
   metadata to verify all `<goal>`s in `<executions>` actually exist
   in the resolved version.
2. Re-parses pom.xml after any commit to fail fast on truncation or
   malformed XML.
3. Inspects plugin dependencies against a known-incompatibility list
   (e.g. "Weld 2.3.3 requires `--add-opens` on Java 17+") and prints
   the workaround.

### Implementation sketch

Bash + Maven Effective POM (`mvn help:effective-pom -o`) for the
fast path; small Python validator for richer rules. AI side: a Claude
Code skill could ingest the team's commonly-seen errors and propose
new rules over time.

## 2. Release coordinator agent (multi-repo orchestrator)

### Problem this solves

The whole of Task 2 — releasing a multi-repo aggregator — has no
plugin-native support today. REQUIREMENTS.md outlines six features
across three phases. While those land in the plugin itself, an
orchestrating agent can deliver Phase 1 / Phase 2 *behaviour* much
sooner without forking the plugin.

### What the agent does

A standalone Claude Code agent (or human-driven script) that:

1. Reads `parent-app/.gitmodules` plus each submodule's pom.xml.
2. Builds a topological release order from Maven `<dependency>`
   declarations between submodules.
3. For each module in order:
   - Bumps version (in submodule's working tree, in submodule's Git).
   - Updates cross-references in downstream submodules (Feature 3).
   - Runs `mvn -B unleash:perform` in single-repo mode (works today).
   - Updates parent's submodule pointer.
4. Writes a `release-state.yml` capturing burned versions for retry.
5. On any failure: prints precisely "X is in Nexus, Y is not, recovery
   instruction is Z".

Effectively: a coordinator that uses unleash as the per-repo executor,
turning today's "broken on multi-repo" into "works with caveats" while
the proper plugin-side fix is being built.

### Implementation sketch

Python or Go orchestrator; uses `mvn` and `git` as primitives. AI side:
the orchestrator's planning step (build topological order, decide
release sequence, draft commit messages) is the natural spot for an
LLM agent. The execution step is plain shell.

## 3. Demo runner agent (live walkthrough automation)

### Problem this solves

The demo can be run by hand (`./demo/01-…sh`, `./demo/02-…sh`, …), but
during a high-pressure live walkthrough it is easy to skip a step or
forget a flag. A demo runner removes mistakes-under-pressure.

### What the agent does

- Detects which task you want to demo (Task 1 success vs Task 2
  failure).
- Runs the steps in order, narrating to stdout exactly what is
  happening.
- Pauses at user-defined points (e.g. "after step 3, wait for me to
  explain what we just saw").
- Captures key outputs as PNGs for after-the-fact reference.

### Implementation sketch

Pure shell with optional `expect`-style pausing. The narration could
come from a Claude Code skill that has the demo's narrative pre-loaded.

## 4. Knowledge skill — "Maven Release Plumbing"

### Problem this solves

The case-study theory phase (~60 minutes of structured walkthroughs)
will be needed by *every* team member who later touches release
infra. Re-running it manually each time wastes person-hours.

### What the skill provides

A Claude Code skill that pre-loads:

- The goal-by-goal map of `unleash-maven-plugin` 2.10.0 (with
  authoritative source links).
- The differences between 2.x and 3.x lines (so future readers
  don't repeat the goal-name mistake).
- The Java module-system workarounds for old CDI containers.
- Common Nexus and SCM configuration patterns.
- A self-test bank of ~20 questions for new team members.

### Implementation sketch

A Markdown skill bundle in `.claude/skills/maven-release/` with a
front-matter manifest. Skills are first-class in Claude Code and can
be invoked with a slash command.

## 5. MCP server — live Maven Central / Nexus query

### Problem this solves

Several decisions in this case study would have been faster if the
agent had **live data** rather than training-time recall:

- "Does `unleash-maven-plugin` 3.x exist on Maven Central?" — live
  query would have settled this in milliseconds.
- "What's the latest version of `unleash-scm-provider-git`?" — same.
- "Is `1.0.0` of our artifact already in Nexus?" — useful before any
  release attempt.

### What the MCP server provides

Tools exposed to the agent:

- `maven_central_search(group, artifact)` — list available versions.
- `nexus_query_artifact(coordinates)` — check existence in internal
  Nexus.
- `nexus_storage_usage()` — for Nexus admin queries (the cleanup
  policies discussion in the prep doc).

### Implementation sketch

Small Node.js or Python MCP server (the protocol is stable and
documented). Auth via `~/.m2/settings.xml` mirrors. The agent
configures the server in its MCP config and tools become available
to it like any other.

## 6. Hook — pre-release safety gate

### Problem this solves

The case study showed that an interrupted release leaves working-tree
state in surprising places (parent's staging area, submodule format
diffs). A pre-release hook could detect "you are about to release
from a non-clean state" and refuse.

### What the hook does

Before `mvn unleash:perform`:

- Verify pom.xml is at a `-SNAPSHOT` version (catches Case 2 retry
  loops).
- Verify `git status` is fully clean across parent and every
  submodule (catches L2/L3 leftovers).
- Verify the local clone is in sync with `origin/main` (no
  unpushed commits, no unreviewed local changes).

If any check fails, abort with a precise reason and a suggested
recovery command (typically `./reset.sh`).

### Implementation sketch

A simple shell script invoked from `mvn`'s `extension`s mechanism
or via a Claude Code hook on a custom slash command.

## 7. AI Code Reviewer integration for plugin upgrades

### Problem this solves

Upgrading from `unleash-maven-plugin` 2.10.0 to a future 3.x will be
a non-trivial migration:

- Goal names change.
- Workflow steps may rename or merge.
- Configuration parameters change.

A reviewer agent that already sees these patterns from the case
study can flag the migration risks on the upgrade PR.

### What the reviewer does

On a PR that touches `unleash-maven-plugin` version:

- Diffs the announced goal list between old and new versions.
- Checks every CI script and pom.xml in the codebase for references
  to renamed goals.
- Comments on the PR with the migration risks and the patches needed.

### Implementation sketch

This is exactly what my **AI Code Reviewer** project at dxFeed does
for general code review. Extending it with a Maven-plugin-aware
ruleset is a small incremental change — the framework already
exists.

## 8. Scheduled tasks — release health monitoring

### Problem this solves

Once the team adopts a release plugin, partial-failure scenarios
will happen in production. Rather than wait for a developer to notice,
a scheduled agent can probe.

### What the agent does

Runs every hour:

- Checks for orphaned `release-state.yml` files (sign of partial
  release).
- Cross-references local-repo SHAs with Nexus artefacts to detect
  divergence.
- Pings the team's chat channel if anything is suspicious.

### Implementation sketch

Cron + small bash script, or a Claude Code scheduled task. The
detection logic is straightforward; the value is in *running the
detection regularly*.

---

## Why this section exists in this document

A typical case-study answer ends at "here is the analysis and here are
the requirements for the plugin". This section pushes one layer
further: **here is the meta-tooling around the engineering work itself**
— the place where AI-augmented teams can build durable advantage.

If hired, my expectation is that this kind of tooling becomes part of
how the team works, not a side project. Most of the items listed here
take days, not weeks, and each one closes a specific gap that this
case study made visible.

The last item — AI Code Reviewer — is **already running in production**
at dxFeed. The others are realistic next steps for the same kind of
agentic-workflow approach applied to release plumbing instead of code
review.
