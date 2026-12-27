---
name: devflow-spec
description: >-
  Converts intent into a numbered specification: short name, sequential numbering, Tier classification, spec.md with Proof Obligations, and specs index sync. Invoked by the operator (`/devflow-spec`). Do not self-invoke: choosing the mode belongs to the operator, not the agent (R-065).
compatibility: Designed for Claude Code (or similar products)
---

# DEVFLOW Specifying Mode (S0–S6)

> ⚠️ **Mandatory order.** If you have not read `.agent/state.json` in this session, **invoke `/devflow` first** — the core loads the bootstrap, HARD STOP, and R-065. This skill is a DEVFLOW mode, not an autonomous process: it **reads and writes `state.json`**, which is the only valid transition between modes (inherited context does not count).

> References and scripts live at the root of the `devflow` skill repository:
> `<devflow-root>/references/` and `<devflow-root>/scripts/` (`<devflow-root>` = directory where the `devflow` skill is installed).

## Mode: Specifying

**Purpose:** Convert product or development intent into a durable, numbered feature specification before technical planning.

### S0 — State Transition to Specifying

**⚠️ MANDATORY FIRST STEP — DO NOT SKIP**

Upon entering Specifying mode, **IMMEDIATELY** update state.json BEFORE proceeding to S1:

```json
{
  "session": {
    "mode": "specifying",
    "status": "specifying",
    "goal": "<feature description>",
    "goal_type": "feature"
  }
}
```

Checklist: Read current state.json → update mode/status/goal/goal_type → write to disk → verify write → proceed to S1.

### S1 — Short Name
```
Generate a concise short name from the feature description:
  - 2-4 words
  - kebab-case
  - action-noun when possible
  - preserve technical terms (OAuth, API, tz, PDF, etc.)
  - remove filler words

Examples:
  "Add user authentication" → user-auth
  "Fix payment processing timeout" → fix-payment-timeout
  "Create analytics dashboard" → analytics-dashboard
```

### S2 — Numbering
```
Feature specs live in `plans/specs/`.

Sequential numbering:
  1. Create `plans/specs/` if missing
  2. List directories matching `^[0-9]{3,}-`
  3. Extract numeric prefixes
  4. next = max(prefixes) + 1, or 001 if none exist
  5. Format with at least 3 digits; allow 1000+ naturally

Do NOT count legacy specs outside `plans/specs/`.
```

### S2.5 — Tier Classification (MANDATORY)
```
Classify the work using the Work Tiers table. Record session.tier in state.json.
  Tier 0 → do NOT enter Specifying. Tell the operator "Tier 0 — no spec needed;
           ready to code under C1-C5 directly." STOP.
  Tier 1 → create the dir but only spec.md (lite) + tasks.md (see S3/S4).
  Tier 2 → full dir + full bundle in ONE numbered dir. Delivery defaults to ONE slice;
           split only with a written reason from *Tier 2 slicing* in the core (deploy order,
           review size, isolation the operator asked for, different release channel).
           Each slice costs the operator a session, a smoke and quota — one defect per
           slice is NOT a reason. Never sibling NNN sub-specs.
If the tier is ambiguous, ASK the operator before creating any artifact.
```

### S3 — Directory Creation (tier-aware)
```
Tier 1:
  plans/specs/NNN-feature-name/        # spec.md + tasks.md live here

Tier 2:
  plans/specs/NNN-feature-name/
  plans/specs/NNN-feature-name/checklists/
  plans/specs/NNN-feature-name/contracts/
```

### S4 — Feature Specification
```
Write `plans/specs/NNN-feature-name/spec.md`.

Header MUST include: Feature Directory, Created, Status, **Tier**, Input.

Tier 1 (lite) — keep it to one screen:
  - Context (why, short)
  - 1–3 User Stories (prioritized) each with Acceptance Scenarios (Given/When/Then)
  - For EACH acceptance criterion, emit a `po` block (see Proof Obligations).
    The Given/When/Then is already almost a test — the PO makes it executable
    and citable. Tier 1+: an AC without a PO is INVALID.
  - Functional Requirements (FR-###)
  - Success Criteria (SC-###) — include SC: "100% of ACs have a closed PO (status [x]) by end of C-mode"
  - **`## Non-Goals`** — ≥2 items, mandatory in T1 and T2 (T0 has no spec). Each item names something
    ADJACENT that someone would reasonably expect from this spec and that it REFUSES, with the reason
    in one line. "Do not refactor the rest" is ritual, not a Non-Goal: it names nothing adjacent and
    gives no reason. The test for an item: could someone have written an FR for it? If not, it is not
    a Non-Goal.
  - **`## Invariants`** — rules that no part of the implementation may violate, numbered `INV-N`.
    Promotion caveat: an invariant that outlives delivery and starts applying to OTHER work has ceased
    to belong to this spec — promote it to `CON-NNN` in CONTRACTS_INDEX and leave only the reference
    here. An invariant that nobody outside this spec will read stays right here.
  - Assumptions / Open Questions

Tier 2 (full) — also:
  - Edge Cases
  - Key Entities (when data is involved)
  - Explicit data-migration scenarios when a schema/enum/format changes (see Reality note below)
  - PO blocks are formal; regulated work adds `audit`/`evidence` fields (see Proof Obligations).
  - **Slice table** — always present in Tier 2, usually with ONE row (see *Tier 2 slicing* in
    the core). Every row beyond the first carries a `why split` cell citing one of the core's
    reasons; a row without it is merged back. One row
    per slice: `scope` (FR + task ranges) · `tier` (never above the epic's) · `depends on` ·
    `POs owned` · `PR #` (filled at merge). The TABLE is the authority on order, not the slice's
    letter. Put the epic-level SC here too, distinct from each slice's.
  - Each `po` block declares `slice:` — the slice that owns it. Without it, a later gate cannot
    tell which POs this slice had to close, and ends up demanding all of them.
  - Tier 2 requires `boundary:` in the block — what is NOT allowed in order to satisfy the AC. Without
    this, the PO can be satisfied by deleting the test.
  - `evidence_class:` is NOT written here: it is declared in C4, upon closing, because it is a property
    of the obtained proof rather than the promised one. Writing it at emission time would be the agent
    grading its own homework.
  - A legacy block without the new fields is NOT invalid: opportunistic backfill, only on the POs that
    the session touches (same rule as the pre-v2.1 backfill).

Specifying focuses on WHAT and WHY. Do NOT choose stack, files, APIs,
database tables, or implementation details here (those go in plan.md / C2).
The `proof:` command names the CHECK (e.g. "the auth test passes"), not the
implementation — naming a test file an AC must satisfy is WHAT, not HOW.

Use `[NEEDS CLARIFICATION: ...]` for any ambiguity that changes scope, UX,
security/privacy, ARCHITECTURE, DATA MODEL, or validation. Limit to 3 markers.
⚠️ A decision with architectural impact MUST be a [NEEDS CLARIFICATION] marker
resolved by the operator — NEVER a plausible guess. Guessing an architectural
default and discovering it wrong later is the most expensive failure mode (e.g.
the "derive liquid from concentration unit vs. is_liquid boolean + required data
migration" call must be a marker, not an assumption).
```

### S5 — State Update
```
Update .agent/state.json:
  session.status = "specified"
  session.spec_dir = "plans/specs/NNN-feature-name"
  session.spec = "plans/specs/NNN-feature-name/spec.md"
```

### S6 — Record & Completion
```
Append to .agent/sessions/events.jsonl:
  {"timestamp": "...", "event": "specifying_complete", "spec_dir": "...", "spec": "..."}

Write journal entry to .agent/memory/journal/YYYY-WWW.jsonl.
```

**SPECS INDEX SYNC (MANDATORY — do not skip):** if the specs directory has an index/README
(e.g. `plans/specs/README.md`), **register the new spec as a row there** (number, short name,
status, one-line note) in the same step that creates the spec. Any change under the specs
directory — **a new spec dir, or a status transition** — MUST be reflected in that index in the
SAME action that caused it; the index is the canonical status source and silently drifts when
creation/status updates skip it. (No index file → skip; this is conditional, not project-specific.)

STOP. Awaiting Planning mode invocation.

---

## Quick Reference — Do / Do Not

> Excerpt **for this mode**. The full DEVFLOW table is distributed across the 8 skills — the core (`/devflow`) holds the cross-cutting rows.

| DO | DO NOT |
|----|--------|
| Register/update the spec row in the specs index/README on creation AND every status change | Create a spec dir or change its status without updating the specs index (silent drift) |
| Write ≥2 Non-Goals that name a refused adjacent FR | Write "do not refactor the rest" and call it a Non-Goal |
| Promote to CON-NNN any invariant that applies outside this spec | Let a local `INV-N` become an implicit project contract |
| Tier 2 with 1 slice; each extra slice with a written reason (deploy, size, requested isolation, channel) | Slice 1 defect per slice — each slice costs the operator a session, a smoke test, and quota |
