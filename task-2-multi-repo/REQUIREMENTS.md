# Requirements for Multi-Repo Support in `unleash-maven-plugin`

This document specifies the changes needed in `unleash-maven-plugin` (or in
adjacent tooling) to enable releasing aggregator projects whose modules are
mounted via `git submodule`. It is the engineering counterpart of
[`ANALYSIS.md`](./ANALYSIS.md): that document explains *what fails*, this one
specifies *what to build*.

## Constraints

- Maintain backwards compatibility with the single-repo case — current users
  of the plugin should not be impacted.
- No silent semantic changes — multi-repo behaviour is opt-in via
  configuration.
- Stay within the existing CDI-based workflow architecture (steps + hooks)
  so the plugin's debuggability story (see `../task-1-plugin-integration/HOW-TO-DEBUG.md`)
  is preserved.

## Required features

The features below are ordered roughly by depth — each builds on the
previous. An MVP could ship features 1–3 and call multi-repo "supported";
features 4–6 are needed to make it operationally safe.

### 1. Submodule-aware SCM commit

**Problem solved:** the original failure (`Entry not found by path:
service-a/pom.xml`).

**Behaviour:**
- During `Commit*` and `TagScm` steps, when the plugin sees that a path it
  wants to commit is *inside a Git submodule*, it must:
  1. Switch the working SCM context from the parent repository to that
     submodule's repository.
  2. Stage and commit the changed file within the submodule.
  3. Optionally push the submodule's commit to its own remote.
  4. Then go back to the parent and stage the *updated submodule pointer*
     (`git add service-a`) — committing that one tracked entry in the
     parent's tree.

**Configuration sketch:**
```xml
<plugin>
  <groupId>com.itemis.maven.plugins</groupId>
  <artifactId>unleash-maven-plugin</artifactId>
  <configuration>
    <multiRepo>
      <enabled>true</enabled>
      <submoduleStrategy>release-and-update-pointer</submoduleStrategy>
    </multiRepo>
  </configuration>
</plugin>
```

**Implementation note:** A minimal version detects submodules from
`.gitmodules` and routes commits through a per-submodule SCM provider
instance. The existing `unleash-scm-provider-git` is largely reusable; the
addition is the routing layer.

### 2. Topological release order from dependency graph

**Problem solved:** if `service-b` depends on `service-a:1.0.0`, releasing
them in alphabetical or `<modules>` order can deploy `service-b` first with
a stale `service-a:1.0.0-SNAPSHOT` reference.

**Behaviour:**
- Before workflow execution, build a directed dependency graph from
  `<dependencies>` declarations among reactor modules.
- Topologically sort modules — leaves of the graph (no internal deps) first,
  roots (depended upon) last for *consumption*; for *release*, leaves first
  too, because each release exposes a fixed version that downstream releases
  may consume.
- The plugin should refuse to start if there is a dependency cycle.

**Configuration sketch:** automatic when multi-repo is enabled — no extra
flag needed. A `releaseOrder` override could exist for unusual cases.

### 3. Cross-module dependency version bumping

**Problem solved:** when `service-a` is bumped from `1.0.0-SNAPSHOT` to
`1.0.0`, every module that depends on `service-a:1.0.0-SNAPSHOT` must have
its `<dependency>` bumped to `1.0.0` *in the same release transaction*.

**Behaviour:**
- During `SetReleaseVersions`, in addition to bumping the module's own
  `<version>`, scan the rest of the reactor for `<dependency>` references
  to *this* module and update them.
- Likewise during `SetNextDevVersion`, propagate the new SNAPSHOT version.

**Trade-off:** in mature setups, internal versions are usually managed via
a `<dependencyManagement>` section in the parent pom or via
`${project.parent.version}`. Multi-repo with submodules disrupts this —
each submodule has *its own* parent (or none), so a centralised
dependency-version source-of-truth needs explicit modelling. A practical
implementation could read a `release-versions.yml` file at the parent and
distribute versions from there, or use the Maven Reactor only when the
runtime tree has unified them.

### 4. Atomic-or-nothing transaction semantics — ✅ implemented (core)

> Implemented as *stage-local → publish-last*: with `-Dunleash.atomicPublish=true`
> the provider defers all pushes and the `publishScm` step ([`fix/publish-steps`](./fix/))
> pushes everything in one final phase, so a failure before publish leaves zero
> remote state; a crash *during* publish is recovered by the `recoverSubmodules`
> preflight step (rolls the journaled publish forward). Verified by
> [`test/run-atomic-publish.sh`](./test/run-atomic-publish.sh) and
> [`test/run-crash-recovery.sh`](./test/run-crash-recovery.sh). See
> [`fix/ATOMICITY-DESIGN.md`](./fix/ATOMICITY-DESIGN.md). The unavoidable residual
> (immutable already-deployed artifacts) is handled by Feature 6.
>
> **Implemented subset vs the "Behaviour" spec below:** all **Git** pushes
> (submodule + parent commits and tags — steps 1, 2, 4) are deferred to the final
> `publishScm` phase. The artifact **deploy** (step 3) is **not** deferred: it runs
> before the publish phase and deployed artifacts are immutable. So the guarantee
> is *zero Git-remote state on a failure before publish*; the artifact deploy is
> the irreversible boundary, which Feature 6's guard handles. The block below is
> the full target design, not all of it is built.

**Problem solved:** partial release of a 3-module aggregator leaves Nexus
with one or two immutable releases and the parent in an inconsistent
state.

**Behaviour:**
- All commits, tags and pushes across all submodules and parent are
  prepared *locally* without push-side effects.
- Maven artefacts are built locally but not deployed.
- Once **all** modules have passed every workflow step except deploy/push,
  a final phase performs:
  1. Push of submodule branches in dependency order.
  2. Push of submodule tags.
  3. Deploy of artefacts to Nexus, in dependency order.
  4. Push of parent's submodule pointer commit + parent tag.
- If any step in (1)–(4) fails, the plugin attempts compensating actions:
  - Local reverts on what hasn't been pushed yet.
  - For pushed-but-unsuccessful chains: the plugin must fail loudly with
    a precise list of "X is now in Nexus, Y is not, recovery instruction
    is Z".

**Caveat:** *true* distributed atomicity over N Git remotes plus a Nexus is
not achievable without a coordinator (think `etcd` / two-phase commit), and
that is overkill for release pipelines. The realistic bar is "no partial
state survives without operator-visible alerting."

### 5. Submodule-pointer rollback hooks — ✅ implemented

> Implemented in [`fix/`](./fix/) and demonstrated by
> [`demo/07-rollback-on-failure.sh`](./demo/07-rollback-on-failure.sh). Rather
> than adding a new workflow step, the fix records each submodule's pre-release
> HEAD in the provider and extends `revertCommits()` — which the plugin's
> existing `TagScm` rollback hook already calls — to reset and force-push each
> submodule back. No plugin change required.

**Problem solved:** during rollback (when a release fails partway), the
parent's submodule pointers may already have been updated locally to
reflect a partly-completed child release.

**Behaviour:**
- Add a workflow step `RollbackSubmodulePointers` that runs as part of the
  rollback chain, restoring the parent's submodule pointers to the
  pre-release SHAs that were captured by `StoreScmRevision` (extended for
  multi-repo).

**Implementation note:** `StoreScmRevision` becomes
`StoreScmRevisions` (plural) — it now records one SHA per submodule plus
parent. That structure is what rollback needs.

### 6. Release-version "burning" mechanism — ✅ implemented (guard)

> Implemented as the `burnGuard` preflight step ([`fix/publish-steps`](./fix/)):
> before any release work it asks the distribution repository whether the target
> version is already deployed and, if so, **fails fast** with the next free version
> rather than letting the release clobber a burned one. An empirical test
> ([`test/run-version-burning.sh`](./test/run-version-burning.sh)) first showed
> unleash *will* re-release a burned version without this guard. Note: it guards
> (fails loudly) rather than auto-bumps — auto-bumping would mean editing the
> plugin's `ReleaseMetadata` after `prepareVersions` (Maven has already built the
> reactor from the on-disk POMs by the time a step runs, so editing POM files is
> too late). That deeper integration is the documented next step.
>
> **Implemented subset vs the "Behaviour" spec below:** the guard *detects* the
> burned version and *reports* the next free one, then fails fast. It does **not**
> write a `release-state.yml` or auto-compute/apply the next version (steps below) —
> that is the auto-bump layer left for `ReleaseMetadata` integration.

**Problem solved:** if `service-a:1.0.0` is published to Nexus and the
overall release later fails, retrying needs `service-a:1.0.1` — but the
plugin doesn't know that `1.0.0` is "burned".

**Behaviour:**
- After a partial failure where some modules have already been deployed,
  the plugin writes a `release-state.yml` capturing which versions are
  immutably consumed.
- On the next `unleash:perform`, the plugin reads this file, marks the
  burned versions as "do not reuse", and computes the next safe version
  for those modules.
- An admin command to manually mark a version as burned: useful when the
  state file was lost or the burn happened outside the plugin.

## Out-of-scope ideas worth noting

These are reasonable extensions but not strictly required for a working
multi-repo release.

- **Per-submodule version policies.** Some submodules may want SemVer-major
  bumps on every release, others patch-only. Configurable today only
  through manual `-DreleaseVersion=...` per submodule; could be a config
  file.
- **Parallel release of independent submodules.** When two submodules don't
  depend on each other, their builds and pushes could run in parallel.
  Useful at scale (invesdwin-oss has dozens of submodules) but complicates
  the rollback logic noticeably.
- **Release notes aggregation.** Walk all submodules' commit ranges
  between previous and new tags and produce a combined CHANGELOG.md at
  the parent level. Nice-to-have, not core.

## Suggested implementation order

For a team that wants to deliver real value quickly:

1. **Phase 1 (MVP, ~weeks):** Features 1 + 5. The plugin no longer crashes
   on submodules and rolls back cleanly. Manual coordination of versions is
   left to the user. This is enough for many teams whose submodules are
   loose collections of utility libraries.

2. **Phase 2 (~months):** Features 2 + 3. The plugin understands
   inter-module dependencies and performs coordinated version bumps. This
   is what makes the tool usable on a tight `invesdwin-oss`-style structure.

3. **Phase 3 (operational hardening):** Features 4 + 6. The plugin starts
   to look like a real release-coordinator, with transaction-style
   semantics and recovery from partial failures.

## Why fork vs contribute upstream

The plugin's source is open and the architecture (CDI workflow steps + a
swappable SCM provider) is genuinely well suited to these extensions —
they fit naturally as new steps and a richer provider. The realistic path
is:

- A long-lived fork on the adopting team's side to ship features 1 + 5 quickly
  and unblock production use.
- Upstream contributions of the cleaned-up versions, especially for
  features 1, 5 and 6 which are clearly generic and useful to anyone with
  a multi-repo Maven project.
- Heavier features (2, 3, 4) may live in the fork longer because their
  shape is opinionated about how internal version coordination should
  work, and upstream may prefer a less-prescriptive approach.

## Summary

The ask "make `unleash-maven-plugin` release a `git submodule`-style
aggregator" is **not** a configuration change. It is a feature programme
that needs roughly six discrete capabilities, of which two are core
(submodule-aware commits and dependency-aware ordering) and four are
operational (atomicity, rollback hooks, version burning, version
propagation). All are buildable inside the existing plugin architecture —
the plugin's design is sound, multi-repo support was simply outside its
original scope.
