# Methodology — How AI Was Driven

This is the playbook that shaped the case-study work. It is a generalisable
practice, not specific to this brief; the reason to publish it here is to
make the *system that produced the deliverable* visible alongside the
deliverable itself.

## Three principles that did not move

### 1. Theory before practice

Before writing a single line of pom.xml, the work started with a
**zero-implementation phase** — six short modules covering Maven
release lifecycle, unleash internals, SCM configuration, Git submodules,
remote debugging, and the invesdwin-oss reference pattern.

The model proposed each module's content; I read each, answered self-test
questions, and corrected my own gaps before moving on. **Implementation
started only after the theory had been validated** by my own answers,
not by the model's confidence.

Why this matters: it inverts the most common AI-assisted failure mode,
where a confident model output gets pasted into a project whose author
doesn't actually understand it. The theory phase made the implementation
phase fast precisely because it removed cognitive load — every choice
during coding was already pre-validated.

### 2. The build is the arbiter

When the model was uncertain (or, worse, *confidently wrong*) about a
plugin internal, the running build resolved the dispute. Two such cases
are preserved authentically in this repo:

- The wrong goal name (`perform-release` vs `perform`) caught by Maven
  rejecting the goal at runtime.
- The truncated pom.xml caught by Maven's XML parser refusing the file.

Neither was hidden. Both became documentation in their own right —
authentic proof that the validation loop fires when needed.

### 3. The model does not decide what ships

Concretely:

- Scope decisions for REQUIREMENTS.md (six features in three phases)
  were mine, anchored in the failure I observed in PoC.
- The decision to ship Tasks 1 and 2 in one outer Git repo (rather
  than separate GitHub repos with submodule wiring) was mine, traded
  off against the time available.
- The decision to colour-code only the SHA-pointer output in
  bootstrap.sh (rather than colour the whole script) was mine — based
  on what is *informative* during a live demo, not what is pretty.

The model can propose any of those choices; I take or override.

## Phased structure of the work

The case study moved through six explicit phases. Each had a different
shape of AI engagement.

### Phase 0 — Theory check (≈60 minutes)

- Identify topics where my recall was rusty.
- Ask Claude for a structured walkthrough of each, with self-test
  questions at the end.
- Answer the questions. Where my answers were wrong (e.g. confusing
  "two phases" with "two JVM forks" in `maven-release-plugin`), absorb
  the correction explicitly.

**AI role:** sparring partner. **Decision authority:** mine — I picked
which topics to cover.

### Phase 1 — Task 1 implementation (≈90 minutes)

- Set up directory structure manually.
- Use Claude to draft initial pom.xml; review every line.
- Hit real failures, diagnose with Claude as sounding board, fix.
- Capture the failures in HOW-TO-DEBUG.md as authentic process evidence.

**AI role:** drafting accelerator + debug companion. **Decision authority:**
mine — I picked which paths to explore in debugging, what to keep in the
deliverable.

### Phase 2 — Task 1 hardening (≈45 minutes)

- Add `bootstrap.sh` and `reset.sh` for reproducibility.
- Migrate from absolute paths to `${project.basedir}` interpolation
  for portability.
- Test end-to-end multiple times.

**AI role:** drafting + sanity checks. **Decision authority:** mine —
the portability requirement was my call.

### Phase 3 — Task 2 implementation (≈60 minutes)

- Build the multi-repo skeleton manually (3 git init --bare; 3 services;
  submodule wiring).
- Run unleash on parent-app; observe the deterministic JGit failure.
- Capture the failure log as evidence.

**AI role:** drafting + analytical framing. **Decision authority:** mine —
the framing of the structural mismatch as "Maven view vs Git view" was
my synthesis, although the model contributed phrasing.

### Phase 4 — Task 2 docs (≈45 minutes)

- ANALYSIS.md and REQUIREMENTS.md drafted with model help.
- Trimmed to what I personally observed and could defend.
- Six features in three phases — the structure is mine, populated
  collaboratively.

**AI role:** drafting + structural sounding. **Decision authority:** mine.

### Phase 5 — Demo and presentation work (≈45 minutes)

- Demo scripts (`demo/01-…sh` … `demo/07-…sh`) per task.
- presentation.md per task.
- Pre-flight checklist for the debug step.

**AI role:** drafting + script generation. **Decision authority:** mine
— the choice to expose every step as an individual script (rather than
one monolith) was mine, on grounds of demo narratability.

## Decision boundaries

| Type of decision | Who decides | Why |
|---|---|---|
| Scope of deliverable | Me | I have to defend it under cross-examination. |
| Architecture and structure | Me | These are the bits a panel will probe. |
| Phrasing of explanations | Collaborative | Model drafts, I edit. |
| Choice of tooling (Bash vs Python, sed vs Edit) | Me | I want to control failure modes. |
| Routine syntax (HCL, YAML, shell flags) | Mostly model | Easy to verify against running tooling. |
| Whether to keep an authentic mistake in the deliverable | Me | That is a positioning choice, not a technical one. |

## Anti-patterns I refused to fall into

- **"Plausible-text-as-truth."** When the model produces fluent prose
  about a plugin internal, the temptation is to ship it. I treated that
  fluency as a *risk signal*, not a quality signal — fluent and wrong
  is the worst combination.

- **"Skipping the verification because the model is usually right."**
  Even when it was right 90% of the time, the 10% lived in non-obvious
  places (goal names across versions, sed footguns). The validation
  loop ran on every claim that touched the deliverable.

- **"Outsourcing analytical synthesis."** It is tempting to ask the
  model to write the REQUIREMENTS document. I refused — the model can
  draft sections, but the *programme of features* and the *honesty*
  about distributed atomicity ("true atomicity is unachievable, aim
  at predictable failure with alerting instead") had to come from me.

## What this is *not*

This is **not** a manifesto about AI-only engineering. The case study
took ~6 hours; without AI I estimate it would have taken ~12, but the
*judgement* in the deliverable is the same in both cases. AI is a
multiplier on existing competence, not a replacement.
