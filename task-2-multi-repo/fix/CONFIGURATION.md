# Configuration reference (multi-repo release)

Every behaviour the fork and the workflow-steps jar add is driven by **system
properties** (`-D…`) and by **which workflow you select** (`-Dworkflow=…`). This
is the deliberate shape of the project: the `unleash-maven-plugin` itself is
**not** forked, so there is no new `<configuration>` element to read — the SCM
provider and the steps read `System.getProperty(...)` instead. The honest
trade-off is spelled out in [Boundaries](#boundaries) below.

## Flags

| Flag | Default | Effect | Scope |
|---|---|---|---|
| `-Dunleash.atomicPublish=true` | off | *Stage-local → publish-last*: the provider defers **all** pushes; the `publishScm` step pushes everything in one final phase. A failure before publish leaves zero remote state. | #4 (atomicity) |
| `-Dunleash.scmSafety=refuse\|warn\|off` | `refuse` | How to react when a submodule's remote branch has diverged (the release push would be non-fast-forward): `refuse` fails fast before any mutation, `warn` logs and proceeds, `off` skips the check. | #14/#15 |
| `-Dunleash.tagSubmodules=true\|false` | `true` | Tag each released submodule in its own repo as `<submodule>-<version>` (e.g. `service-a-1.0.0`). `false` tags the parent only. | #4/#16 |
| `-Dunleash.rollbackStrategy=reset-force\|revert\|manual` | `reset-force` | How to undo a submodule's pushed release commits on failure: `reset-force` hard-resets + force-pushes (strictest), `revert` adds revert commits and pushes **without force** (protected-branch safe), `manual` touches no remote and reports what to undo. | #9/#17 |
| `-Dunleash.statusVersion=<v>` | — | Forensic override for the `releaseStatus` diagnostic when neither `release-metadata.json` nor the on-disk POM is authoritative (e.g. inspecting a half-failed release). | #10/#13 |

Unleash's own flags still apply — notably `-DreleaseVersion=…` /
`-DdevelopmentVersion=…` for a **manual** version policy (see #19 below).

## Workflows (`-Dworkflow=<path>`)

The fork ships several ready-made workflow descriptors under `fix/`:

| Workflow | Purpose |
|---|---|
| `fix/atomic-workflow` | Full atomic release: `recoverSubmodules` + `burnGuard` preflight, the standard release steps, then `publishScm` and `recordReleaseMetadata` last. |
| `fix/plan-workflow` | **Dry-run** — `planRelease` prints the release plan and changes nothing. |
| `fix/validate-workflow` | **Validate** — `validateRelease` checks readiness (branch state, remote sync, dependency cycle) and changes nothing. |
| `fix/status-workflow` | **Status** — `releaseStatus` diffs expected vs actual (remotes + artifact repo) and reports per-module PUBLISHED/MISSING. |
| `fix/version-policy-workflow` | **Per-module versions (#19)** — `applyVersionPolicy` rewrites POMs from `release-versions.yml` (preflight; no release). |
| `fix/autobump-workflow` | **Auto-bump (#8)** — `burnAutoBump` rewrites POMs to the next free version if the target is burned (preflight; no release). |

### Two-phase wrappers (one command)

Per-module versions and auto-bump must rewrite POMs in a preflight and then release
in a fresh invocation (unleash reads versions from the reactor model built at JVM
start). These wrappers chain both phases:

| Wrapper | Does |
|---|---|
| `fix/release-with-policy.sh [parent-app]` | apply `release-versions.yml` → atomic release at the per-module versions. |
| `fix/release-with-autobump.sh [parent-app]` | bump past any burned version → atomic release. |

`release-versions.yml` (at the parent) is a minimal `module: version` map, e.g.:

```yaml
service-a: 1.1.0
service-b: 2.0.0
service-c: 1.5.0
service-d: 3.0.0
```

Example:

```bash
mvn unleash:perform -Dworkflow=fix/plan-workflow        # dry-run
mvn unleash:perform -Dworkflow=fix/validate-workflow    # readiness check
mvn unleash:perform -Dunleash.atomicPublish=true -Dworkflow=fix/atomic-workflow   # atomic release
mvn unleash:perform -Dworkflow=fix/status-workflow      # post-release / post-failure status
```

## Boundaries

These are stated, not hidden:

- **No `<configuration><multiRepo>` element (#18).** A structured XML config block
  (`multiRepo.enabled`, `submoduleStrategy`, `rollbackStrategy`, `burnPolicy`,
  `releaseOrder`, …) is read by the **plugin**, not the SCM provider or the steps.
  Providing it would mean forking `unleash-maven-plugin`, which this project
  deliberately avoids — so the equivalent knobs are exposed as the `-D` flags
  above. The mapping is one-to-one (`submoduleStrategy`↔`tagSubmodules`,
  rollback policy↔the rollback work in the scope doc, etc.).
- **Version policy is the default "strip-SNAPSHOT / bump-patch" (#19).** Per-module
  `patch/minor/manual/custom` policies need the plugin's version computation
  (`ReleaseMetadata`), which a step cannot change after Maven has built the reactor
  from the on-disk POMs. The available policies today are the default (automatic
  patch) and **manual** via unleash's own `-DreleaseVersion`/`-DdevelopmentVersion`.
  Anything richer is the same plugin-fork boundary as #18 and the auto-bump item
  (#8) in [`../RELEASE-DOMAIN-SCOPE.md`](../RELEASE-DOMAIN-SCOPE.md).
