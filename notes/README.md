# Notes — How This Investigation Was Built

This work was produced with an AI coding agent, and this directory is a
transparent account of the approach — not a chat log, but an engineering
write-up of **how AI
was used**, **how its output was validated**, and **what tooling I would
build** if I were doing this kind of work at production scale.

The intent is to demonstrate that AI augmentation in my workflow is a
**methodology**, not a chat session. Every artefact in this repo can be
defended line-by-line; the notes below explain the system that produced
them.

## Files in this directory

| File | What it covers |
|---|---|
| [`ai-collaboration.md`](./ai-collaboration.md) | Overall collaboration narrative — tool used, role split (model as sparring partner vs drafter), representative prompts, what was deliberately *not* delegated. |
| [`methodology.md`](./methodology.md) | The structured workflow: theory-first phases, validation loops, decision boundaries between AI suggestion and engineer judgment. |
| [`validation.md`](./validation.md) | Concrete validation practices applied during this case study, including documented cases where AI output was wrong and how the build caught it. |
| [`future-tooling.md`](./future-tooling.md) | Productionisation vision — agents, hooks, skills, and MCP integrations that would be built if this approach scaled to a real team. Anchored in the actual gaps surfaced today. |

## Headline summary in three bullets

- **Strategy.** Claude served two distinct roles — *subject-matter sparring
  partner* and *drafting accelerator*. I drove decision boundaries; the
  model never decided what to ship.
- **Validation.** Every model claim was crash-tested against running code.
  Two specific instances where the model was wrong (plugin goal name,
  sed-driven cleanup truncating XML) were caught by the build itself and
  preserved in the deliverable as authentic debugging artefacts.
- **Tooling.** Beyond the conversation, the workflow used Claude Code's
  Bash, Edit/Write, TodoWrite, ToolSearch, and sub-agent (general-purpose)
  tools. `future-tooling.md` outlines what would be built next.
