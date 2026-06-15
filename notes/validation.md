# Validation Practices

What follows are the validation patterns actually applied during this
case study, written so a reviewer can see the system that prevented
hallucinated content from reaching the deliverable.

The header phrase to remember is *"the build is the arbiter"* — every
claim that touches code is verified by execution, not by the model's
confidence.

## Pattern 1 — Self-test questions before implementation

After each theory module, the model posed five concrete questions and
graded my answers. Where my answers diverged from the model's
expectation, I either:

- accepted the correction (e.g. for the `<scm>` `<connection>` vs
  `<developerConnection>` distinction);
- pushed back and resolved the disagreement (e.g. when the model's
  framing of "two phases" in `maven-release-plugin` was less precise
  than "two JVM forks").

The model and I disagreed in 3 out of ~25 self-test answers across the
session. Each disagreement was resolved by reference to documentation
or running code — not by either side capitulating.

Why this matters: the self-test forced *both* of us to be specific. A
fluent monologue from the model is a poor learning signal; a
question-and-answer is much more rigorous.

## Pattern 2 — Sanity checks before committing to a path

Before invoking `unleash:perform`, I always ran `mvn -B clean deploy`
first. Reason: unleash internally calls deploy, so if the basic deploy
path is broken, unleash will fail later in the workflow with the pom
already rewritten and a Git tag created — much harder to recover from
than a clean failure of `mvn deploy` alone.

This is captured in the deliverable as Step 3 of the demo
(`demo/03-sanity-deploy.sh`). The principle generalises: when
combining a complex tool with a simple one, validate the simple one
first — your partial-failure recovery cost is much lower.

## Pattern 3 — Reproducibility tests

Before the GitHub push, every demo flow was run **end-to-end at least
4 times from a guaranteed-clean state**:

- Task 1 from `./demo/01-reset.sh` to `./demo/05-verify.sh` — green
  BUILD SUCCESS.
- Task 2 from `./demo/01-reset.sh` to `./demo/05-verify-rollback.sh`
  — deterministic BUILD FAILURE with rollback evidence.

The runs produced byte-identical sequences modulo timestamps and SHA
values, proving the failure (and the success) is not flaky.

Reproducibility is the foundation for trusting any AI-generated artefact
— if it works once because something on disk happened to be in the
right state, it doesn't work.

## Pattern 4 — Cross-validation between documents

The same observation appears in multiple documents at different levels
of detail:

- The 3-layer rollback finding shows up in the **demo step 5
  output**, in **ANALYSIS.md**, and is referenced by **REQUIREMENTS.md
  Feature 5**.
- The Java module-system workaround (`--add-opens`) appears in
  **README.md headline findings**, in **HOW-TO-DEBUG.md
  troubleshooting**, in **RUNBOOK.md step instructions**, and in
  **demo scripts as MAVEN_OPTS**.

If the model had hallucinated any of these, the contradiction between
documents would surface during the cross-document review pass. None
did, because every claim was anchored in a real run with a real log
file.

## Pattern 5 — Caught-and-preserved-honestly

Two AI mistakes are preserved in the deliverable as authentic process
evidence rather than hidden:

### The plugin goal name

Initial drafts referred to `unleash:perform-release` — the goal name
in the 3.x line. Maven Central only ships up to **2.10.0**, where the
goal is `perform`. The build crashed; I corrected the model and
updated all documents. The mistake is now part of the Task 1
"issues encountered" section because future readers will hit the
same trap if they read 3.x docs.

### The sed pom-cleanup footgun

When asked for a one-shot text edit to remove `artifact-spy-plugin`
from a pom, the proposed sed deleted closing `</plugins></build>`
tags as well. The build refused to parse the resulting pom. I
restored from outer Git via `git checkout` and **stopped using sed
for structural XML edits in this codebase** — `reset.sh` now restores
from a tracked canonical baseline instead. The commit
`6d40f13: Restore complete pom.xml` captures the recovery.

Why preserve these. A reviewer looking at a "perfect" deliverable
correctly wonders whether they're seeing the work or the polish. A
deliverable that shows two real failures and how they were caught
gives them more, not less, confidence.

## Pattern 6 — Honest scope narrowing

The model proposed many features for `REQUIREMENTS.md`. I trimmed to
**six** because:

- I could justify each one against an observed failure in the PoC
  (no speculation).
- Each fits naturally into one of three implementation phases
  (the phases are mine; they map to "MVP", "mature", "operational
  hardening").
- The set is small enough to remember and defend on a whiteboard
  without notes.

This is a validation pattern in itself: **if you cannot defend it from
memory, you do not understand it well enough to ship it**. Trimming on
this criterion eliminates AI-induced scope creep where the model
helpfully adds "and we could also…".

## Pattern 7 — Decision logging via Git history

Every meaningful decision left a trail in commit history. Examples:

| Commit | Decision documented |
|---|---|
| `6d40f13: Restore complete pom.xml (closing tags were truncated by sed-cleanup)` | I admitted the sed approach failed; I switched approach. |
| `091dc83: Fix Mojo class names in HOW-TO-DEBUG.md` | I caught the model's wrong class name and corrected the docs. |
| `bebec6b: Highlight submodule status in bootstrap.sh for live demo` | I made a UX choice (cyan output) for a reason (live demo readability). |
| `9e2420e: ANALYSIS.md: document three layers of rollback incompleteness` | I added analysis after re-running the PoC and noticing more than the original draft showed. |

A reviewer can `git log` and see the same story this document tells.

## Verification checklist a reviewer can run themselves

```bash
# 1. Both demos run end-to-end without manual intervention
cd task-1-plugin-integration && ./demo/01-reset.sh && ./demo/02-setup.sh && \
  ./demo/03-sanity-deploy.sh && ./demo/04-release.sh && ./demo/05-verify.sh

cd ../task-2-multi-repo && ./demo/01-reset.sh && ./demo/02-bootstrap.sh && \
  ./demo/03-show-structure.sh && ./demo/04-attempt-release.sh && \
  ./demo/05-verify-rollback.sh

# 2. Cross-document references hold
grep -r "Entry not found by path" ../  # appears in logs + ANALYSIS + RUNBOOK + presentation
grep -r "add-opens java.base/java.lang" ../  # appears in 5+ files, all consistent

# 3. Scripts are idempotent
cd ../task-1-plugin-integration && ./demo/01-reset.sh && ./demo/01-reset.sh   # second call is a no-op
cd ../task-2-multi-repo && ./demo/01-reset.sh && ./demo/01-reset.sh           # idem
```

If any step fails, the deliverable does not pass its own validation —
and the bug is mine, not "AI's".
