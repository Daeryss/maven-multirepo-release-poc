# Atomicity (Feature 4) — design + status

> **Status: IMPLEMENTED and tested.** *stage-local → publish-last* is built
> (provider atomic-mode + the separate [`publish-steps/`](./publish-steps/) jar +
> the [`atomic-workflow`](./atomic-workflow) descriptor), with three steps:
> `burnGuard` (refuse to clobber an already-deployed version), `recoverSubmodules`
> (roll a crash-interrupted publish forward), and `publishScm` (push everything in
> one final phase). Verified by `run-atomic-publish.sh`, `run-crash-recovery.sh`,
> `run-version-burning.sh`, and `run-autobump.sh`. The only unavoidable residual
> is artifact-repository immutability: `burnGuard` prevents reuse inside the
> release workflow, and `BurnAutoBumpStep` can rewrite POMs to the next free version
> in a separate preflight before a fresh release JVM starts.

This is the design for *stage-local → publish-last* atomicity, validated
empirically (the mechanism was spiked end-to-end before implementation).

## Goal (realistic bar)

> Nothing reaches any git remote until the whole release is ready to publish;
> a graceful failure before the publish phase leaves **zero** remote state; a
> crash during publish is recoverable.

True 2-phase commit over *N git remotes + a Maven repository* is unreachable
without a coordinator, and a deployed Maven artifact is immutable — so artifact
"burning" (Feature 6) stays separate. The bar above is the achievable one.

## What was validated (spike)

A throwaway `@ProcessingStep` was added and run to de-risk the framework
integration. Confirmed:

1. **Custom workflow ordering works** — `unleash:perform -DworkflowDescriptor=<file>`
   overrides the default step order (`META-INF/workflows/perform`).
2. **External steps are discovered** — a `@ProcessingStep` outside the plugin is
   picked up by the CDI (Weld) container's classpath scan.
3. **…but NOT from the SCM-provider jar.** The framework loads the provider's
   classes into a *synthetic* Weld bean archive
   (`WeldDeployment.synthetic`); adding a `beans.xml` to the provider jar makes
   it a *second* archive for the same classes →
   `WELD-ENV-002008: ... found in multiple bean archives` →
   `The processing step id '…' is not unique!`.

   **Therefore the new steps must live in a *separate* jar** (a normal bean
   archive), not in `unleash-scm-provider-git`.

## Architecture (no plugin fork)

```
unleash-scm-provider-git (fork)        unleash-multirepo-publish-steps (NEW jar)
  + atomic-mode: defer all pushes         META-INF/beans.xml
    when -Dunleash.atomicPublish=true      RecoverSubmodulesStep  (@ProcessingStep, runs FIRST)
  (no beans.xml — stays a provider)        PublishScmStep         (@ProcessingStep, runs LAST)
                         \                 /
                          custom workflow (PoC): recover → … (all local) … → deploy → publish
```

### 1. Provider — atomic-mode (defer pushes)

In `ScmProviderGit.initialize()` read `System.getProperty("unleash.atomicPublish")`
into a `boolean deferPublish`. When true, **skip the push** (commit/tag locally,
return `getLocalRevision()`) at the three release-path push sites:

- `commit()` push block (the `if (request.push())` that calls `push(pr)`).
- `tag()` push block (`commitBeforeTagging` → `push(pr)`).
- `commitInSubmodule()` submodule push.

Leave the rollback/`revertCommits`/`deleteTag`/`push()` paths alone — in atomic
mode nothing was pushed, so a pre-publish rollback is purely local. (Guard
`rollbackSubmodules`' force-push to a no-op when `deferPublish`, since the
remote is already at the pre-release revision.)

### 2. New jar `unleash-multirepo-publish-steps`

A minimal Maven module with `META-INF/beans.xml` (`bean-discovery-mode="all"`)
and `provided`-scope deps on `cdi-plugin-utils:3.4.0`, `cdi-api:1.2`,
`maven-core` (for `@Inject MavenProject`). Two self-contained steps (plain JGit
on the parent basedir + `.gitmodules`; they do **not** touch the plugin's
`ScmProviderRegistry`, avoiding a dependency cycle):

- **`PublishScmStep`** (`@ProcessingStep(id="publishScm")`, ordered last): write a
  durable journal (the planned pushes), then push — submodule branches in
  dependency order, then the parent branch + tags. Clear the journal on success;
  on partial failure compensate and keep the journal.
- **`RecoverSubmodulesStep`** (`@ProcessingStep(id="recoverSubmodules")`, ordered
  **first**, before `setReleaseVersions`): if a journal from a crashed publish
  exists, complete-or-compensate it. Running before any POM edit is what makes
  recovery safe (the bug that killed the provider-only attempt — see
  [`README.md`](./README.md) "Negative result").

### 3. PoC wiring

- Add `unleash-multirepo-publish-steps` as a plugin `<dependency>` next to the
  provider.
- Pass `-Dunleash.atomicPublish=true`.
- `-DworkflowDescriptor=<custom>` with: `recoverSubmodules` first, the normal
  steps in the middle (which now push nothing), `publishScm` after
  `deployArtifacts`.

## Test plan

- **Green atomic release** — same coherent result as today.
- **Graceful failure before publish** (inject a deploy failure): assert **zero**
  state on every remote (the big win — pushes never happened).
- **Crash during publish** (`kill -9` mid-publish): next run's
  `recoverSubmodules` compensates the partial publish.

## Known hard edge (state honestly)

Crash recovery on a **same-checkout retry** still meets a dirty parent working
tree (leftover POM edits, possibly a local tag) from the crashed run. The
`recoverSubmodules` step cleans the submodule *remotes* (the durable orphans),
but reconciling the parent working tree is a separate concern (operator
`git reset`/re-clone). A full re-clone also loses the working-tree journal.
These are the residual limits of doing this without deeper plugin lifecycle
integration.

## Why this is captured as a design

The architecture is de-risked and the steps are mechanical, but the full build
(gating 3+ push sites without breaking unleash's revision bookkeeping, a new
module, two CDI steps, the journal, a custom workflow, and re-running every test
suite) is a milestone in its own right. Shipping it half-done would put a broken
release path into an otherwise green repository — so it is specified here rather
than rushed.
