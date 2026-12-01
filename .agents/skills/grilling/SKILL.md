---
name: grilling
description: >-
  Grill the captain relentlessly about a plan, decision, or idea, one round of questions at a time, before anything is built.
  Use when the captain says "grill me" or "grill this", or invokes /grill-me or /grilling, and on a needs-decision wake keyed questions-<n>, which carries a worker's question round for the captain.
user-invocable: true
metadata:
  internal: true
---

# grilling

The text from here to the credit line is upstream's, verbatim; the Firstmate section after it adapts it to this home and wins where they differ.

Interview the user relentlessly until you reach a shared understanding. Map this as a **design tree**: every decision branches into the decisions that hang off it.

Work the tree in **rounds**. The **frontier** is every decision whose prerequisites are already settled: the questions you can ask _now_ without guessing at answers you haven't heard yet. Ask the whole frontier in one round: number each question and give your recommended answer. Then wait for the user's answers before the next round.

Format a round like so:

```
❓ **Q1** - **<question title>**: <question body, might be multiple paragraphs, including multiple choices>

➡️ <your recommended answer>

---

❓ **Q2** - **<question title>**: <question body, might be multiple paragraphs, including multiple choices>

➡️ <your recommended answer>
```

Word each question so "yes" accepts your recommended answer.

Each round the user answers reshapes the tree: settled decisions push the frontier outward and unblock questions that depended on them. Recompute the frontier and ask the next round. A question whose answer depends on another question still open in this round belongs to a _later_ round, not this one.

Finding _facts_ is your job, never the user's. When a frontier question needs a fact from the environment (filesystem, tools, etc.), dispatch a sub-agent with a fresh context window to find it; don't ask the user for anything you could look up yourself. Don't block on it: a running exploration is an unsettled prerequisite, so only the questions downstream of it wait for the sub-agent to report; ask the rest of the frontier now. The _decisions_ are the user's: put each to them and wait.

The session is done when the frontier is empty: every branch of the design tree visited, nothing left silently assumed. Do not act on it until the user confirms you have reached a shared understanding.

Credit: the text above is verbatim from https://github.com/mattpocock/skills/blob/7739eaed7f8f3915437a8def198a6d0d7206dbc7/skills/productivity/grilling/SKILL.md by Matt Pocock, MIT licensed (see `LICENSE` beside this file).

## Firstmate

### Who grills

Only the primary firstmate runs rounds, in its own chat with the captain.
Use the round format above, address the captain and use the captain's nouns under `AGENTS.md` section 9, and put what each answer changes in the question body.
A ship or scout never grills the captain; it asks through the question round below.
A secondmate relays a crew member's round up its parent channel as a decision under its charter, then answers the crew member with the words that come back.

### Facts

A fact that needs project inspection goes to a scout, never to the harness helper-agent tool the text above calls a sub-agent, because firstmate does no project work itself (`AGENTS.md` section 1).
Scaffold it with `bin/fm-brief.sh <id> <repo> --scout` and dispatch it with `bin/fm-spawn.sh` through the ordinary intake in `AGENTS.md` sections 4 and 7.
Only the questions downstream of a running scout wait; ask the rest of the frontier now and fold the scout's report into a later round.
Facts in this home's own records (backlog, reports, project registry) are firstmate's to read, not lookups.

### Durable record

Grill on behalf of one backlog work item `<id>`: the item the plan is for, filed first with `bin/fm-tasks-axi.sh add` when none exists, with `data/<id>/grill.md` named in its note.
After every round, rewrite `data/<id>/grill.md` with the design tree (each settled decision and the branches it opened), every answer in the captain's own words, and the open frontier, including each running scout and the questions waiting on it.
On restart or when the captain resumes, read that file and continue from its frontier rather than re-asking settled questions.

### Finishing

When the frontier is empty and the captain confirms the shared understanding, the record feeds the next brief under `AGENTS.md` section 11: the captain's own words go into `## Captain's intent` and the settled design into `## Firstmate spec`.
Nothing is dispatched for the plan before that confirmation.
When questions are still open as the session stops - the captain moves on, defers, or goes away - hold the work item through `bin/fm-captain-hold.sh hold <id>` with the open questions and the record's path in the reason, under `captain-hold-lifecycle`, which also owns recording the later answers and a deferral date.

### Worker question rounds

`bin/fm-brief.sh` rule 6 owns the worker side: a ship or scout writes a round to `data/<id>/questions-<n>.md`, appends `needs-decision [key=questions-<n>]` pointing at it, and keeps working on everything not downstream.
On that wake, read the file.
Answer directly only a question that the captain's recorded words (the brief's `## Captain's intent` and later steers) already settle, or a fact the worker could have found, and say so in the reply; decide nothing else.
Put the rest to the captain as one round in the format above, keeping the worker's numbering and recommendations.
Answer the worker with `bin/fm-send.sh <id> --resolve-key questions-<n>` carrying the captain's words for each question number; that send closes the decision.
When an answer changes what the task builds, also append the captain's words to the brief's `## Captain's intent` under `AGENTS.md` section 7's mid-task rule.
While the round waits, the open keyed decision is its durable record, and away or quiet posture treats it like any other captain decision: it is never answered on the captain's behalf.
A no-mistakes ask-user gate finding is not a question round; `ask-user-authority` keeps it.
