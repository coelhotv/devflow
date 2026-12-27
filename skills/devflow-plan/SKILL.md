---
name: devflow-plan
description: >-
  Designs the solution before coding: scope analysis, formal requirement clarification, ADR check, plan.md and tasks.md with POs linked to each task. Invoked by the operator (`/devflow-plan`). Do not self-invoke: choosing the mode belongs to the operator, not the agent (R-065).
compatibility: Designed for Claude Code (or similar products)
---

# DEVFLOW Planning Mode (P0–P4)

> ⚠️ **Mandatory order.** If you have not read `.agent/state.json` in this session, **invoke `/devflow` first** — the core loads bootstrap, HARD STOP, and R-065. This skill is a DEVFLOW mode, not an autonomous process: it **reads and writes `state.json`**, which is the only valid transition between modes (inherited context does not count).

> References and scripts live at the root of the `devflow` skill repository:
> `<devflow-root>/references/` and `<devflow-root>/scripts/` (`<devflow-root>` = directory where the `devflow` skill is installed).

## Mode: Planning

**Purpose:** Understand scope, design solution, create specs and ADRs.

### P0 — State Transition to Planning

**⚠️ MANDATORY FIRST STEP — DO NOT SKIP**

Upon entering Planning mode, **IMMEDIATELY** update state.json BEFORE proceeding to P1:

```json
{
  "session": {
    "mode": "planning",
    "status": "planning",
    "goal": "<goal title or description>",
    "goal_type": "<feature|fix|refactor|docs|chore>"
  }
}
```

Checklist: Read current state.json → update mode/status/goal/goal_type → write to disk → verify write → proceed to P1.

### P1 — Scope Analysis
```
If state.json has session.spec_dir:
  Read `spec.md` from that directory.
  Prepare to write `plan.md`, `tasks.md` and checklists there.
  `analysis.md` at Planning time is a SKELETON, not an authority: Planning has not touched the
  code yet, so it can only record what is already known and what is UNVERIFIED. Its header MUST
  say so. The binding Reality Check is the C1.5 of each coding session (`analysis-<slice>.md`).
  Writing `PASS` here is how a later slice inherits a verdict nobody computed for it.
Else:
  Read relevant legacy files in plans/ from session.spec or task context.

Read .agent/memory/DECISIONS_INDEX.md — filter for relevant ADRs (tags match goal).
Read .agent/memory/CONTRACTS_INDEX.md — identify interfaces in scope.
For relevant decisions and contracts: load their detail files.
```

### P1.5 — Formal Requirement Clarification
```
Before ADR check and technical planning, scan the active spec with this taxonomy:
  - Functional Scope & Behavior
  - Personas / User Roles
  - Domain & Data Model
  - Interaction & UX Flow
  - Non-Functional Requirements
  - Integration & External Dependencies
  - Edge Cases & Failure Handling
  - Constraints & Tradeoffs
  - Terminology & Consistency
  - Completion Signals

Ask at most 5 questions. Ask only when the answer materially changes
architecture, task breakdown, test design, UX behavior, contracts, or validation.
Do NOT ask what can be discovered from the repo.

Record each accepted answer in `plan.md` under:
  ## Clarifications
  - Q: <question> → A: <answer>

Create/update `checklists/requirements.md` in the spec directory when using the
v1.8 spec format. Checklist items are "unit tests for requirements writing":
they validate completeness, clarity, consistency, coverage, measurability, and
traceability. They do NOT test implementation behavior.
```

### P2 — ADR Check
```
For any significant architectural decision in scope:
  IF no ADR covers it → draft ADR-NNN in DECISIONS_INDEX.md (status: "proposed")
                      → create decisions/[category]/ADR-NNN.md with context and options
  IF ADR exists with status "accepted" → proceed
  IF ADR exists with status "proposed" → flag for human review before implementation
```

### P2.5 — Pattern Grounding (Tier 2 only)
```
Before writing the plan, ground it in the conventions THAT ALREADY EXIST in the repository. The failure mode
this prevents: the plan introduces a new utility next to an existing equivalent, and
no gate complains because the new code is correct — it is just duplicated and divergent.

Fill out the table. Every cell contains a REAL `file:line`, obtained with grep/find/Read in this session —
never from memory — or the literal string `NO EXISTING PATTERN`. An empty cell BLOCKS P3.

| Dimension       | Current pattern | Evidence (file:line) |
|-----------------|-----------------|----------------------|
| Naming          |                 |                      |
| Error handling  |                 |                      |
| Data access     |                 |                      |
| Tests           |                 |                      |

RULES:
  - FORBIDDEN to invent a convention. If grep found nothing, the cell is `NO EXISTING PATTERN` — and that
    is a legitimate finding, not a failure on your part.
  - FORBIDDEN to introduce a new utility/helper when the corresponding row points to an existing
    pattern. Want to diverge? Then it is an architectural decision: go back to P2 and make it an ADR.
  - `NO EXISTING PATTERN` in Data access or Error handling in a mature repo is SUSPICIOUS — almost
    always means the search was too shallow. Vary the search terms once before accepting.
  - Tier 1 does NOT fill out this table: it inherits grounding via each task's `Mirror:` field (P3).
  - FORBIDDEN to cite evidence of a current pattern in directories declared feature-frozen / under maintenance in the project's CLAUDE.md/AGENTS.md.
```

### P3 — Spec Creation (tier-aware)
```
Tier 1 (Standard): plan.md is OPTIONAL. If the approach is obvious from spec.md,
  skip plan.md and capture the design directly in the C2 gate (files, order, gates).
  Write plan.md only when a non-obvious design choice deserves a durable record.
  Do NOT create analysis.md / checklists/ for Tier 1 unless C1.5 surfaces a real risk.

Tier 2 (Epic): write the full technical plan to `plans/specs/NNN-feature-name/plan.md`:
  - Summary + Technical Context (cite REAL schema/code evidence: table cols, fn signatures,
    enum values — verified via find/grep/MCP, with file:line, NOT assumed)
  - Constitution Check
  - Architecture / Approach (incl. data-migration plan when a format/enum/schema changes)
  - Target Files table (canonical paths verified with find/grep; mark UNVERIFIED if not)
  - Contracts and ADRs
  - Risks + Quality Gates

For legacy workflows, write execution spec to plans/EXEC_SPEC_<GOAL>.md (scope, target files
verified, acceptance criteria, risk flags, gate commands).

Write `tasks.md` (both tiers). For a SLICED Tier 2 epic, group tasks under one heading per
slice, in the slice table's execution order, and state at the top of each group: the slice's
tier, the POs it closes, and what it depends on. A task belongs to exactly one slice.

Each task MUST:
  - Start with `- [ ] TNNN`
  - Use `[P]` only for independent parallel work
  - Use `[US1]`, `[US2]`, etc. when tied to a user story
  - Use `[C4]` for validation tasks
  - Use `[C5]` for record/memory/state tasks
  - Link the PO(s) it closes via `[PO-N]` (Tier 1+). A task with no linked PO has no
    end criterion — it is undone work. Plan the ORDER in which POs are demonstrated:
    which POs are checkpoints and when.
  - Declare the three grounding fields, one per line, right below the task title:
      * **Target**: `path/to/file` (`[NEW]` | `[MODIFY]` | `[DELETE]`) — the file that DEFINES the
        symbol, never a caller (same rule as C1). Multiple targets ⇒ multiple Target lines.
      * **Mirror**: `file:line` of the exemplar to imitate, or `NONE` — what grounds the task in the
        repo's real pattern (this is how Tier 1 inherits P2.5 without filling the table). FORBIDDEN to point
        Mirror: to directories declared feature-frozen / under maintenance in the project's CLAUDE.md/AGENTS.md.
      * **Validate**: ONE isolated, executable command that proves THIS task — resolved in C1
        (runners), never guessed. This is the command C3 runs after each file.
    `Validate` is per-task; `guard:` remains part of the `po` block and closes at C4. Do not confuse them:
    `Validate` answers "did this file hold up?", `guard:` answers "did anything regress?".
    ⚠️ If every task's `Validate` is IDENTICAL to the global C4 gate, granularity does not exist —
    that is the signal this field is being falsified, not a style detail.
    A C5 task (record/memory) may declare `Validate: NONE (absent)` — honest and visible.
  - Cover every deliverable, acceptance criterion, quality gate, and C5 step
```

### P4 — State Update & Completion
```
Update .agent/state.json:
  session.goal = <goal title>
  session.goal_type = feature | fix | refactor | docs | chore
  session.status = "planned"
  session.plan = "plans/specs/NNN-feature-name/plan.md"       # if using v1.8 specs
  session.tasks = "plans/specs/NNN-feature-name/tasks.md"     # if using v1.8 specs

Append to .agent/sessions/events.jsonl:
  {"timestamp": "...", "event": "planning_complete", "spec": "plans/EXEC_SPEC_X.md"}

Write journal entry to .agent/memory/journal/YYYY-WWW.jsonl

Specs index sync: if a specs index/README exists, update the spec's status row
to `planned` in the SAME step (see S6 SPECS INDEX SYNC). Status transition without
index update = drift.
```

STOP. Awaiting Coding mode invocation.
