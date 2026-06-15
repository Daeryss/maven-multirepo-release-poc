# AI Collaboration

This investigation was built with an AI coding agent, and this document is a
transparent account of that workflow — written for a fellow engineer, with the
technical detail a reviewer would actually want.

## Tool used

**Claude (Anthropic), Sonnet model**, accessed via **Claude Code** — the
agentic CLI that ships with the Anthropic Agent SDK. This is *not* a chat
window; it is a command-line agent with direct access to the host
environment.

The tools the agent had at its disposal during this case study, and how
each was used:

| Capability | Concrete usage in this case study |
|---|---|
| **Bash** | All `mvn`, `git`, `chmod`, `find`, `grep` invocations during the build-validate-debug loop. Output piped back into the conversation. |
| **Read / Edit / Write** | Direct file manipulation in the working tree — pom.xml edits, script writing, README drafts. No cut-and-paste round-trips through clipboard. |
| **TodoWrite** | Tracked progress across the multi-step deliverable; updated in real time so I could pick up the work after interruptions. |
| **ToolSearch** | Loaded specialised tool schemas on demand (TodoWrite was deferred and fetched mid-session). |
| **Sub-agent (general-purpose)** | Spawned once to verify whether a separate raw-text file was already merged into the gaps document — saved a context-heavy file read in the parent session. |

The parent agent acted as the orchestrator. Subordinate tools, sub-agents
and the human (me) were treated as a small distributed system with the
parent as the sole decision authority on what to ship.

## Role split

I assigned Claude two roles. Both were narrow — neither role decided what
the deliverable should look like.

### 1. Subject-matter sparring partner

Used to compress reading time on areas where my recall was rusty:
internal mechanics of `unleash-maven-plugin`, the CDI workflow
architecture, the difference between a Maven multi-module project and
a `git submodule`-based aggregator, JDWP transport semantics, JGit
internals.

The contract: model proposes the explanation; I either confirm against
prior knowledge or ask for the reference, and verify it once we run code.

### 2. Drafting accelerator

Used to produce first drafts of large structured artefacts: `pom.xml`,
shell scripts, `HOW-TO-DEBUG.md`, the analysis and requirements
documents. Each draft was reviewed in full, often modified, and *always*
the running PoC was the final arbiter — if Maven didn't accept it, the
draft was wrong regardless of how plausible the model made it look.

## What I deliberately did not delegate

- **Decisions about scope.** What goes into Task 2's REQUIREMENTS, what
  is omitted, what is "good MVP vs nice-to-have" — those calls were
  mine. Claude proposed; I trimmed.

- **The analytical framing of failures.** When the multi-repo PoC
  failed, the model would happily generate "what this means" prose —
  but the framing of the three rollback layers (L1 history clean / L2
  staging mismatch / L3 submodule arch-unreachable) only crystallised
  after I personally re-read the diff output line-by-line.

- **Anything the model could not currently verify.** Where Claude's
  recall of plugin internals was uncertain, I refused to copy its
  output verbatim into a deliverable until the build reproduced it.

## Concrete cases where the model was wrong (and what I did)

These are preserved authentically in the deliverable rather than
sanitised. They are evidence that the validation loop actually fired.

### Case 1 — Wrong Maven goal name

**What the model said.** Initial drafts referred to the goal
`unleash:perform-release`. This is the goal name in the **3.x** line
of the plugin.

**What reality showed.** The latest version on Maven Central is **2.10.0**
(the 3.x line is not published). The actual goal is `perform`. The
build crashed:

```
[ERROR] Could not find goal 'perform-release' in plugin
        com.itemis.maven.plugins:unleash-maven-plugin:2.10.0
        among available goals perform, perform-tycho
```

**What I did.** Corrected the model in conversation; updated all
documents (`README.md`, `HOW-TO-DEBUG.md`, runbook) to use `perform`;
explicitly called out the version-vs-goal-name drift in the Task 1
"issues encountered" section, because future readers will hit the same
trap if they read 3.x documentation.

### Case 2 — sed-based pom cleanup truncated XML

**What the model proposed.** During an exploratory cleanup session I
asked Claude for a one-shot `sed` to remove the `artifact-spy-plugin`
block from a pom that had been left mid-release. The proposed sed
deleted the matching line and the rest of the line containing the
closing `</plugins>` and `</build>`, because the plugin block and the
container's closing tags were on the same physical line.

**What reality showed.** `mvn` refused to parse the resulting pom:

```
[FATAL] Non-readable POM ... no more data available
        - expected end tags </plugins></build></project>
```

**What I did.** Realised the sed approach was structurally fragile;
restored the pom from outer Git via `git checkout`; introduced
`reset.sh` scripts that *never* attempt structural XML edits with
text tools — instead they restore from a tracked canonical baseline.
Documented the failure mode in the commit history (`6d40f13: Restore
complete pom.xml`).

## Representative prompts

These are the kinds of requests that shaped the deliverable. The full
session is available on demand; a sampling here shows the *style* of
collaboration.

- *"Walk me through unleash-maven-plugin's default workflow steps and
  what each one is responsible for. Where does it differ from
  maven-release-plugin? Be specific about goal names — I want to verify
  on Maven Central before I trust this."*

- *"Critique my plan for Task 1 and tell me where it's likely to break
  before I start implementing. I want a list of failure modes ranked
  by probability."*

- *"This Weld 001524 stack trace — explain what's happening in plain
  language and tell me the minimum set of `--add-opens` flags I need.
  Reference the Java module name and class name."*

- *"My Task 2 PoC produced this exact JGit failure (paste). What's the
  cleanest way to argue that this is a structural issue rather than
  a configuration mistake? I want REQUIREMENTS.md to read as a
  feature programme, not a workaround list."*

- *"Re-read the rollback evidence after my second Task 2 run — I see
  `MM` on git status but `git diff HEAD` is empty. Walk me through
  what's actually in the staging area."*

The pattern is consistent: I bring the question with the relevant
context (logs, code, prior decisions), ask for a structured response,
and verify against running code.

## What I'd emphasise to a technical reviewer

1. **The collaboration is a methodology, not a chat.** The Claude Code
   environment let me run a tight build-test-correct loop with the
   model in the room; that is qualitatively different from "asking a
   chatbot for code" and a fair description should reflect that.

2. **Speed gain is real, quality gain is uneven.** AI accelerated the
   parts of the work I broadly knew (Maven internals, CDI, JDWP). On
   the parts where the model lacked accurate information, the build
   caught the mistake within minutes — and the mistakes are useful
   data about *where* AI assistance is currently weak.

3. **I can defend everything line-by-line.** If a live pairing session
   is useful, I am happy to pair-debug, change a script on the fly, or
   walk through any decision in this repo.
