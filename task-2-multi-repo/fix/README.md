# Fix — submodule-aware commit for `unleash-maven-plugin`

This directory turns the multi-repo investigation from "here is why it breaks"
into "here is the change that makes it work". It is a minimal fork of
`unleash-scm-provider-git` 2.3.0 that lets `unleash:perform` release an
aggregator whose modules are `git submodule`s.

- [`submodule-aware-commit.patch`](./submodule-aware-commit.patch) — the fix
  (+183 / −2 in one file, plus a 2-line POM change).
- [`build-fork.sh`](./build-fork.sh) — clones upstream @ `2.3.0`, applies the
  patch, installs `unleash-scm-provider-git:2.3.0-submodule-aware` to `~/.m2`.

## The bug, in one sentence

`ScmProviderGit.commit()` stages every changed `pom.xml` — including
`service-a/pom.xml` — into the **parent** repository's index. The parent tracks
`service-a` only as a `160000` gitlink pointer, not as a directory of files, so
JGit throws `Entry not found by path: service-a/pom.xml` and the release rolls
back. (Full walkthrough in [`../ANALYSIS.md`](../ANALYSIS.md).)

## The fix

`commit()` now detects, from `.gitmodules`, which of the paths it was asked to
commit live inside a submodule, and routes them correctly:

1. **Partition** the requested paths into *parent-owned* paths and
   *submodule-owned* paths (grouped by submodule).
2. For each touched submodule: open the submodule's **own** repository (resolving
   the `.git` gitlink file via `FileRepositoryBuilder.findGitDir`), commit the
   change *there*, and push the submodule branch so the commit is reachable on
   its remote.
3. Back in the parent, stage the **updated gitlink pointer** (`git add service-a`)
   instead of the non-existent file path, and commit that alongside the parent's
   own changes.

This covers both commit call sites in the plugin's workflow — the pre-tag
release-version commit (inside `tag()`) and the next-development-version commit
(`SetNextDevVersion`) — because both funnel through `commit()`.

**Backwards compatible by construction:** when `.gitmodules` is absent the
submodule set is empty, every new branch is skipped, and the method behaves
exactly as upstream. Single-repo releases are unaffected.

## Verified result

With the fork wired into the PoC's `parent-app/pom.xml`, `mvn unleash:perform`
on the aggregator reaches **BUILD SUCCESS**. Observed end state:

- `service-a` and `service-b` each get a release commit in their own repo,
  pushed to their own remote.
- The parent's tag `1.0.0` records gitlink pointers that **are reachable on the
  submodule remotes** (the exact invariant the original plugin violated).
- Released artifacts `service-a:1.0.0`, `service-b:1.0.0`, `parent-app:1.0.0`
  are deployed; `service-b-1.0.0.pom` correctly depends on `service-a:1.0.0`
  (not the SNAPSHOT).
- Working trees advance to `1.0.1-SNAPSHOT` for the next cycle.

## Honest boundaries (what this fix does *not* do)

This is Feature 1 of the programme in [`../REQUIREMENTS.md`](../REQUIREMENTS.md).
Deliberately out of scope here:

- **Atomicity (Feature 4).** Submodule branches are pushed eagerly. A failure
  *between* a submodule push and the parent tag push would leave submodule
  commits on their remotes with no parent tag referencing them. Production use
  needs the prepare-all-then-push-all ordering described in REQUIREMENTS.
- **Submodule rollback (Feature 5).** The plugin's rollback still only reverts
  the parent. Submodule commits/pushes are not compensated.
- **Submodule tagging.** Only the parent is tagged `1.0.0`; the submodules are
  released as commits, not tags.

These are the next features, not regressions — they are spelled out so a
reviewer can see exactly where the demonstrated capability ends.

## How to run

The skeleton ships pointing at the **stock** provider (`2.3.0`) so the default
demo reproduces the failure. The simplest way to run a green release with this
fork is the demo step that builds it, switches the provider, and releases:

```bash
../demo/06-apply-fix-and-release.sh
```

Manual equivalent:

```bash
./build-fork.sh                 # build + install the fork to ~/.m2
cd ../skeleton && ./bootstrap.sh
sed -i '' 's#<version>2.3.0</version>#<version>2.3.0-submodule-aware</version>#' parent-app/pom.xml
cd parent-app
MAVEN_OPTS="--add-opens java.base/java.lang=ALL-UNNAMED \
            --add-opens java.base/java.util=ALL-UNNAMED \
            --add-opens java.base/java.lang.reflect=ALL-UNNAMED" \
  mvn -B unleash:perform
```
