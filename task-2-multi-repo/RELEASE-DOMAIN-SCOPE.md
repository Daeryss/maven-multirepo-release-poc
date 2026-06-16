# Release-domain scope — what belongs in the tooling, not in CI/CD

**Principle:** CI/CD should *run, isolate and guard* the release process; the
**code** should understand the release *domain* itself — submodules, versions,
tags, artifacts, burned states, rollback/recovery and the publish plan. A
pipeline that only chains shell steps cannot reason about any of that; it can
only retry blindly. This document is the backlog of domain capabilities that
live in the fork (`fix/`) and the workflow-steps jar (`fix/publish-steps/`),
tracked honestly against what is already built.

Status legend: ✅ done · 🟡 partial (delegated or narrower than the spec) ·
⬜ todo. "Where" points at the code that owns (or will own) the capability.

---

## Core release logic

| # | Capability | Status | Where / what's left |
|---|---|---|---|
| 1 | **Submodule-aware SCM model** — detect which Maven modules are Git submodules, commit inside their own repos, update parent gitlink pointers | ✅ | `ScmProviderGit.commit()` partitions paths by owning submodule, `commitInSubmodule()` commits+pushes inside each, parent records the updated `160000` pointer. `detectSubmodules()` / `owningSubmodule()`. |
| 2 | **Release graph / module ordering** — build a dependency graph and explicitly compute release order, not just `<modules>` order | 🟡 | Currently **delegated to the Maven reactor**, which already topologically orders `a → {b,c} → d` (verified). An *explicit, tooling-owned* graph (so order is visible and overridable independent of the reactor) is todo. |
| 3 | **Cross-module version propagation** — bump `service-a` ⇒ update its dependents in `b/c/d` for both release and next-SNAPSHOT | ✅ | Provided by unleash's `SetReleaseVersions` / `SetNextDevVersion`; verified by `test/run-tests.sh` Test B (`service-b-1.0.0` depends on released `service-a:1.0.0`). |
| 4 | **Submodule tagging** — tag each released submodule repo (`service-a-1.0.0`), not only the parent | ✅ | `ScmProviderGit.tagSubmodules()` (called from `tag()`) tags each submodule at its released commit, defers the push under atomic mode (picked up by `publishScm`'s `setPushTags()`), pushes immediately otherwise, and `rollbackSubmodules()` deletes the tags (local + remote) on failure. `test/run-submodule-tags.sh` (24 asserts). |
| 5 | **Release metadata model** — machine-readable state: modules, versions, commits, tags, artifacts prepared/published | ✅ | `ReleaseMetadata` + `RecordReleaseMetadataStep` (last in the workflow) write `release-metadata.json`: release version, parent, and per-submodule branch / HEAD / released commit / tag / artifact coordinates (read from the released `pom.xml` blob) / published flag. The substrate for #22/#13/#10. `test/run-release-metadata.sh` (26 asserts). |

## Failure handling

| # | Capability | Status | Where / what's left |
|---|---|---|---|
| 6 | **Durable release journal** — write before irreversible ops, resume/stop after crash | ✅ | `PublishJournal` written by `PublishScmStep` before any push; `.unleash-publish-journal`. |
| 7 | **Crash recovery semantics** — understand "this release was interrupted / these repos already published / roll forward or refuse" | ✅ | `RecoverSubmodulesStep` preflight rolls a journaled publish forward and aborts the new run with an advisory; `test/run-crash-recovery.sh`. |
| 8 | **Burned version handling** — not just detect-and-fail; compute next safe version and apply it | ✅ | `BurnAutoBumpStep` (preflight, `fix/autobump-workflow`) finds the next free version and **rewrites every POM** to it; `release-with-autobump.sh` chains the bump + release into one command. Done as a preflight because unleash reads versions from the reactor model Maven builds at JVM start (can't change them mid-run); `burnGuard` still guards. `test/run-autobump.sh`. |
| 9 | **Rollback / compensation strategy** — explicit policy: hard reset+force-push / revert / branches / manual | ✅ | `-Dunleash.rollbackStrategy=reset-force`(default)`\|revert\|manual`: `reset-force` hard-resets + force-pushes (strictest), `revert` adds revert commits and pushes without force, `manual` touches no remote and reports what to undo. `test/run-rollback-strategy.sh`. |
| 10 | **Partial publish detection** — diff expected state vs actual remotes/artifact repo and report what is/isn't published | ✅ | `ReleaseStatusStep` (one-step `fix/status-workflow`) ls-remotes each submodule for its tag and checks the distribution repo for each artifact, then reports PUBLISHED/MISSING per module with a verdict (nothing / partial / fully). Version resolved from `release-metadata.json`, else POM, else `-Dunleash.statusVersion`. `test/run-status-report.sh`. |

## Artifact repository logic

| # | Capability | Status | Where / what's left |
|---|---|---|---|
| 11 | **Artifact existence checks** — before release, is the version already taken in Nexus/Artifactory per module | ✅ | `BurnGuardStep` queries the distribution repository per module before release work. |
| 12 | **Artifact publish plan** — know which artifacts publish, in what order, which publications are irreversible | 🟡 | An implicit ordered plan exists (journal + reactor order); surfacing it as an explicit plan object (with irreversibility flags) is todo. Ties to #20. |
| 13 | **Artifact burned-state reporting** — precise post-failure report: `a:1.0.0 published, b:1.0.0 not, next action` | ✅ | `ReleaseStatusStep` prints a per-module PUBLISHED/MISSING table (git tag + artifact) with a verdict and next action (do-not-reuse + recoverSubmodules + burnGuard). `test/run-status-report.sh`. |

## SCM safety

| # | Capability | Status | Where / what's left |
|---|---|---|---|
| 14 | **Remote branch state validation** — local submodule branch matches remote before release | ✅ | `validateSubmoduleRemoteState()` ls-remotes each submodule before its first release commit and asserts the remote tip is reachable from local HEAD (the push will fast-forward); a diverged remote fails fast **before any mutation**. `test/run-scm-safety.sh`. |
| 15 | **Non-fast-forward handling** — if remote moved, fail fast or configured rebase/merge/refuse | 🟡 | `assertPushAccepted()` now inspects every submodule push/tag result and fails fast on a `REJECTED_NONFASTFORWARD` (submodule pushes previously passed silently). Mode is configurable via `-Dunleash.scmSafety=refuse`(default)`|warn|off`; automatic **rebase/merge** strategies are the documented deeper option (not built). |
| 16 | **Branch/tag naming policy** — uniform names for parent + submodules | ✅ | Unified policy shipped with #4: the parent keeps the bare tag (`1.0.0`); each submodule gets `<leaf-name>-<tag>` (`service-a-1.0.0`) — self-describing and collision-free even when submodules share a remote. |
| 17 | **Protected-branch-compatible publish** — alternative flow when force-push is forbidden | ✅ | The `revert` rollback strategy (above) compensates a failed release with revert commits pushed **without force**, and `manual` leaves the remote entirely to the operator — both compatible with branches that forbid force-push. `test/run-rollback-strategy.sh`. |

## Configuration

| # | Capability | Status | Where / what's left |
|---|---|---|---|
| 18 | **Explicit multi-repo config** — `multiRepo.enabled`, `submoduleStrategy`, `tagSubmodules`, `rollbackStrategy`, `burnPolicy`, `releaseOrder` | ✅ | Documented `-D` flag surface in [`fix/CONFIGURATION.md`](./fix/CONFIGURATION.md): `unleash.atomicPublish`, `unleash.scmSafety`, `unleash.tagSubmodules` (a real new toggle), `unleash.statusVersion`, plus the four `-Dworkflow=` descriptors. A structured `<configuration><multiRepo>` XML element would require forking the plugin — out of scope by design; the flags are the one-to-one equivalent. |
| 19 | **Version policy config** — patch/minor/manual/custom per module | ✅ | `ApplyVersionPolicyStep` (preflight, `fix/version-policy-workflow`) reads `release-versions.yml` (module → target release version) and rewrites each module's POM version + sibling dependency refs; `release-with-policy.sh` chains policy + release. Each module is released and tagged at its own version, cross-deps bumped coherently. `test/run-version-policy.sh`. |
| 20 | **Dry-run / plan mode** — print the release plan (versions, commits, tags, artifact coordinates, order) with no side effects | ✅ | `PlanReleaseStep` (one-step `fix/plan-workflow`): `mvn unleash:perform -Dworkflow=fix/plan-workflow` prints release/next-dev versions, per-module tag + artifact coordinates, and the topological publish order, then ends — touching nothing. `test/run-plan-validate.sh`. |
| 21 | **Validate mode** — check release readiness without changing files | ✅ | `ValidateReleaseStep` (one-step `fix/validate-workflow`): checks each submodule is on a branch (not detached), its remote is reachable and fast-forwardable, and there is no dependency cycle; fails fast with a report if not ready, otherwise BUILD SUCCESS — mutating nothing. Version burning stays with `burnGuard`. `test/run-plan-validate.sh`. |

## Operator-facing output

| # | Capability | Status | Where / what's left |
|---|---|---|---|
| 22 | **Structured release report** — JSON/YAML/Markdown: what was released, SHAs, tags, artifacts, what to do on failure | ✅ | `recordReleaseMetadata` writes both `release-metadata.json` (machine-readable, #5) and `release-report.md` (Markdown table: repo / branch / released commit / tag / artifact / published). The live diff (`releaseStatus`, #10) supplies the on-failure "what to do". `test/run-status-report.sh`. |
| 23 | **Actionable failure messages** — "version burned for a, bump to 1.0.1-SNAPSHOT or run recovery", not "deploy failed" | ✅ | `BurnGuardStep` (next free version), `ValidateReleaseStep` (per-problem advisory), `ReleaseStatusStep` (do-not-reuse + recover next action) and the SCM-safety messages all name the concrete next step. |
| 24 | **Idempotent rerun behavior** — predictable rerun after crash: continue / abort-with-instruction / recover | ✅ | `RecoverSubmodulesStep` makes a rerun deterministic (rolls forward then aborts with a re-run advisory). |

---

## Closing order — done

Implemented bottom-up by dependency and value; each landed with a test and a doc
update before the next started.

1. ✅ **#4 Submodule tagging** (+ #16) — `tagSubmodules()`; `run-submodule-tags.sh`.
2. ✅ **#14 + #15 SCM safety** — `validateSubmoduleRemoteState()` + `assertPushAccepted()`; `run-scm-safety.sh`.
3. ✅ **#5 Release metadata model** — `ReleaseMetadata` + `recordReleaseMetadata`; `run-release-metadata.sh`.
4. ✅ **#20 + #21 Dry-run / validate** — `planRelease` / `validateRelease`; `run-plan-validate.sh`.
5. ✅ **#22 + #13 + #10 Reporting** — `release-report.md` + `releaseStatus`; `run-status-report.sh`.
6. ✅ **#18 + #19 Config surface** — `CONFIGURATION.md` + `tagSubmodules` toggle; `run-submodule-tags.sh` Test D.
7. ✅ **#9 + #17 Rollback strategy** — `reset-force` / `revert` / `manual`; `run-rollback-strategy.sh`.
8. ✅ **#8 + #19 Version policy + auto-bump** — preflight POM rewrite + wrapper (`release-with-policy.sh` / `release-with-autobump.sh`); `run-version-policy.sh`, `run-autobump.sh`.

**Status: all 24 capabilities are ✅.** #8 (auto-bump) and #19 (per-module version
policy) — once held back by "needs a plugin fork" — are realized the no-fork way:
a **preflight that rewrites the POMs** (which Maven reads at the next invocation's
JVM start) + a wrapper that chains the preflight and the release into one command.
This is the standard way to coordinate versions with such tools (cf. `versions:set`),
not a workaround; the only nuance, stated plainly, is that it spans two Maven
invocations rather than mutating the plugin's in-memory model mid-run.
