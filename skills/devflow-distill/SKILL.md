---
name: devflow-distill
description: >-
  Compresses the journal, recomputes lifecycle counters, reviews top-K promotion/demotion, and reconciles indexes against state.json. Invoked by the operator (`/devflow-distill`). Do not self-invoke: choosing the mode belongs to the operator, not the agent (R-065).
compatibility: Designed for Claude Code (or similar products)
---

# DEVFLOW Distillation Mode (D0–D6)

> ⚠️ **Mandatory order.** If you have not read `.agent/state.json` in this session, **invoke `/devflow` first** — the core loads bootstrap, HARD STOP, and R-065. This skill is a DEVFLOW mode, not an autonomous process: it **reads and writes `state.json`**, which is the only valid transition between modes (inherited context does not count).

> References and scripts live at the root of the `devflow` skill repository (`<devflow-root>` is the directory where the `devflow` skill is installed):
> `<devflow-root>/references/` and `<devflow-root>/scripts/`.

## Mode: Distillation

**Purpose:** Compress journal entries, refresh the lifecycle counters, and review promotion/demotion within the project. (Cross-project export was RETIRED in 2026-09-04 — see D4.)

### D0 — State Transition to Distillation

Immediately update state.json:

```json
{
  "session": {
    "mode": "distillation",
    "status": "distilling",
    "goal": "compress and distill project memory"
  }
}
```

### D1 — Journal Compression
```
Read all journal/*.jsonl entries since state.json.memory.last_distillation
For each event:
  "new_rule" event → verify R-NNN exists in RULES_INDEX.md, add if missing
  "new_ap" event  → verify AP-NNN exists in ANTI_PATTERNS_INDEX.md, add if missing
  "new_fact" event → verify in KNOWLEDGE_INDEX.md, add if missing
  "new_adr" event → verify in DECISIONS_INDEX.md, add if missing
  "po_unstable" event → a PO that looped/failed repeatedly (weak model could not prove it).
    Capture the learning: this kind of AC is hard to prove-by-transcript at the chosen tier.
    Feed back into tiering (decompose the AC, raise the tier, or rewrite the `proof:` to be
    more directly observable) for future specs.
Write compressed archive: memory/journal/archive/YYYY-WXX-WYY.json
  {"period": "...", "sessions": N, "rules_added": [...], "aps_triggered": [...], "decisions_made": [...], "po_unstable": [...]}
```

### D2 — Rule Lifecycle Review
```
FIRST, refresh the lifecycle counters — the review below is worthless if it reads a frozen field.
`incident_count`/`last_referenced` are DERIVED from the project's own traces (git log, journal,
events, measurement files), not hand-maintained:
  1. Recompute:  run `node <devflow-root>/scripts/recount-memory.mjs --report` in read-only mode
                 (project-local `scripts/recount-memory.mjs` takes precedence if present)
  2. Write back: optional project adapter (see `<devflow-root>/references/optional-adapters.md` —
                 e.g., `scripts/migrate-memory-frontmatter.mjs --lifecycle --apply` if present;
                 never assume it exists by default)
  3. Verify:     the diff touches ONLY the lifecycle lines, and the schema validator stays green
                 with those fields TYPED (field lesson: an untyped passthrough schema silently
                 accepts garbage such as literal `None` across many files and reports green;
                 typing the fields catches it immediately)
If the project has no such producer, treat both fields as ABSENT and say so in the distillation
entry — do NOT read the stale number as if it were current. A counter nobody recomputes is worse
than no counter: it looks like evidence.

Read RULES_INDEX.md — for each entry where review_due < today:
  Grep recent journal entries for references to this R-NNN
  IF referenced recently (< 4 weeks ago) → extend review_due by 12 weeks
  IF not referenced (> 12 weeks) → evaluate lifecycle:
    universal + recurring → keep `active`, consider `warm -> cold` only if bootstrap value dropped
    contextual + still plausible → keep `active`, set `layer = cold`
    historical/wave-specific/no operational value → set `status = "archived"` and `layer = cold`

Read ANTI_PATTERNS_INDEX.md — for each entry where expiry_date < today:
  IF trigger_count == 0 since creation → flag as candidate for deprecation
  IF trigger_count > 0 → extend expiry_date by 52 weeks
```

### D2.5 — Memory Lifecycle Heuristics
```
Promotion to `hot`:
  - rule/AP prevents recurring regressions across multiple domains
  - guidance is operational without extra context
  - evidence exists in repeated incidents, reviews, or journal references

Demotion to `cold`:
  - guidance is still valid but only matters in narrow scopes
  - item depends on specific feature families, incidents, or historical architectures
  - bootstrap cost is higher than day-to-day value

Archival:
  - item is already `cold`
  - recurrence is near-zero and usefulness is mostly historical
  - content is tied to a retired wave, persona, experiment, or component lineage

Deflation of automated rules (deterministic):
  - any R-NNN or AP-NNN whose frontmatter declares `automated_by` pointing to an active `error`
    linter rule or CI gate MUST migrate to `status: "superseded"` and `layer: "cold"` (removing
    `hot_reason` when demoted from `hot`)
  - removes redundant prose from Bootstrap and RC6 index preambles while keeping the ID and
    detail file on disk for historical traceability

Guardrails:
  - prefer `warm -> cold` before archiving
  - do not archive items that still protect active contracts, production incidents, or ongoing architectural risks
  - preserve IDs and detail files when archiving for traceability
```

### D3 — Promotion Assessment (top-K, in-project)
```
Promotion has a HARD CEILING, not a floor. Rank the memories by the refreshed `incident_count`
(D2) and take the top-K; the memory that leaves the list is DEMOTED BY THE SAME EVENT that
promotes the one entering. An absolute threshold is the wrong instrument (field lesson: in large
corpora, even a small floor such as `incident_count >= 3` can qualify roughly half the memories,
causing the very inflation this step exists to prevent).

Note: project-local `scripts/recount-memory.mjs` takes precedence if present; otherwise run `<devflow-root>/scripts/recount-memory.mjs`.

  1. Rank + cut:   `node <devflow-root>/scripts/recount-memory.mjs --skills-layer --k 12`
  2. Diff:         against the always-loaded file:
                   `node <devflow-root>/scripts/recount-memory.mjs --skills-layer --k 12 --diff-against CLAUDE.md` — PROMOTE/DEMOTE in one report
  3. Budget check: the ceiling is the reviewer's MEASURED chunk budget, not a number from a paper
                   (e.g., `--estimate-bytes --pr N` when supported, executing the reviewer in measure mode)
  4. Second door:  severity (`--severity-candidates` when supported) — for the bug that happened ONCE and
                   still has to be known. Objective criteria only, each backed by a quotable line
                   from the record itself; "this feels serious" is not a criterion.

The implied threshold at the cut is an OBSERVATION (record it with HEAD + date), never an
acceptance criterion: it MOVES on its own, because every session that cites rules changes the
counts (field observation: the cutoff value can shift within a single day as sessions cite rules).

Editing the always-loaded file is a HUMAN decision — this step produces the report, not the edit.
```

### D3.5 — Process Friction Assessment (promote the SKILL, not the memory)

```
D2/D3 refresh what the CODE taught. This step reads what the PROCESS taught:
`.agent/memory/process-friction.jsonl`, written one line at a time by C5/`1c`.

  1. Read the ledger; drop lines already `promoted`.
  2. Group by (skill, section). The `kind` field is a closed vocabulary precisely so this
     grouping is mechanical — never re-interpret free text into a category.
  3. BAR (from DEVFLOW-META.md): a group promotes at 3+ independent observations FROM ≥2 DISTINCT
     specs. Three lines from one spec is one problem seen three times, not a pattern — hold them.
  4. For a group that clears the bar, emit into evolution/evolution_log.jsonl:
       {"type":"devflow_mutation_proposal","section":"<skill · section>",
        "rationale":"<the 3+ lines, cited verbatim, with spec + date>",
        "draft":"<proposed text — REQUIRED; a proposal without a draft is a complaint>",
        "status":"pending"}
     Respect the META guardrail: at most 2 pending proposals at any time. Over the cap, keep the
     group with the most distinct specs and say the others are held.
  5. Mark the consumed lines `promoted: "<proposal id>"` — never delete them. The ledger is the
     evidence the bar was actually met.

⚠️ This step PROPOSES. It never edits the skill: applying a mutation needs the operator's command
and human approval (R-065), and that door stays exactly where DEVFLOW-META.md put it.

📅 FALSIFICATION (same clause as C5/`1c`): if the ledger holds fewer than 3 lines after 10 coding
sessions, detection is not fitting the flow — REMOVE the step instead of enforcing it. That is the
verdict D4 earned below, and this step is built to earn it too if the signal is not real.
```

### D4 — Global Export — **RETIRED (2026-09-04)**
```
The cross-project export step no longer runs, and `synthesis/pending_export.json` is no longer
produced. Field evidence that retired it (2026-09-04):
  - legacy global export directory (retired) accumulated write-only files for months without
    ever being read back
  - ZERO read paths: no script in this skill ever reads it; the only references were prose in
    SKILL.md and README.md
A step that writes something nobody reads is not knowledge management — it is a dead-write gate
reporting success for an operation with no consumer. D3 now promotes WITHIN the project,
where the always-loaded file is the actual consumer.

The legacy directory is LEFT ON DISK for traceability; nothing is deleted. Reviving it requires
the thing it never had: a reader — plus a decision about how a rule from project A is validated
in project B.
```

### D5 — Autonomous Self-Cleaning (Index Regenerator) — MANDATORY DEEP SCAN
```
D5 is MANDATORY in every distillation — NOT optional. State.json counters
drift silently across sessions when sessions add R-NNN/AP-NNN/ADR-NNN
without bumping state.json counters. Trust the INDEX.md files as the
single source of truth; reconcile state.json against them.

Steps (in order):

1. SCAN detail files vs index entries (per class):
   For each class in {rules, anti-patterns, decisions, contracts, knowledge}:
     a. List all files matching memory/<class>/<category>/<ID>.md
     b. List all entries in [CLASS]_INDEX.md (regex match on [R-NNN], [AP-NNN], etc.)
     c. Compute symmetric diff:
        - files_without_index_entry → ADD entry to index (one-liner with
          title from H1 of the detail file)
        - index_entries_without_file → MARK as archived (do NOT delete;
          preserve traceability) OR flag for human review if status was active

2. RECONCILE state.json counters against indexes:
   For each counter in state.json.memory:
     a. count = grep -cE '^- \*\*\[<PREFIX>-' [CLASS]_INDEX.md
     b. If state.json count != grep count → UPDATE state.json with grep count
     c. LOG the delta in the distillation journal entry (before/after/delta).
        Example: "rules_count: 182→183 (+1 reconciled from index)"

3. AUDIT contract drops (specific to D5 deep scan):
   If contracts_count decreased since last_distillation:
     a. Identify which CON-NNN files no longer exist (compare git log on
        memory/contracts/ vs current state)
     b. Document the removed CON-NNN in the distillation journal entry
     c. If removal was unintentional, flag for human review

4. SPEC STATUS RECONCILIATION (optional project adapter — see `<devflow-root>/references/optional-adapters.md`;
   only run if the project implements `scripts/specs-board.mjs`, never assume it exists by default):
   a. Run `node scripts/specs-board.mjs --check`. Exit 1 = drift: spec.md header `Status` ≠ index
      row in plans/specs/README.md, Missing/Blocker outside the closed vocabulary, or a `superseded`
      spec cited as a candidate in strategy docs without its successor.
   b. Fix each ERROR at the source (index wins; header mirrors it), re-run until 0 errors.
      Warnings (spec without spec.md) are informational.
   c. Run `node scripts/specs-board.mjs --write` to regenerate plans/specs/STATUS_BOARD.md.
   d. If `plans/` symlinks into a separate spec/planning store, commit the reconciliation there as well.
   LOG in the journal: specs_check: {errors_before, errors_after}.

5. EMIT reconciliation block in journal entry:
   {
     "type": "distillation",
     "reconciliation": {
       "before": {...counters from state.json read at D0...},
       "after":  {...counters from grep at end of D5...},
       "delta":  {...per-class delta with sign...},
       "interpretation": "...one-line per non-zero delta..."
     }
   }

DO NOT skip steps 2 and 4 to save time — silent counter drift is a
recurring bug detected in prior distills (PR #559 / AP-161).
```

### D5.5 — Review Cards Sync (when `.agent/memory/review_cards.json` exists)
```
ONLY run when `.agent/memory/review_cards.json` exists in the project (opt-in sidecar; see
`<devflow-root>/references/review-cards.md`). Covers all 4 normative classes: R, AP, CON, ADR.

1. Check drift:
     node <devflow-root>/scripts/review-cards.mjs --check --json
   - If `unhashed` is non-empty (legacy v1 sidecar without `source_hashes`):
     run `node <devflow-root>/scripts/review-cards.mjs --stamp-hashes` (0 LLM calls).

2. If `missing`, `stale`, or `orphan` is non-empty:
     node <devflow-root>/scripts/review-cards.mjs --prune --sync
   - Exit 0: all cards synced (Ollama local `gemma4:12b-mlx`, incremental delta only).
   - Exit 3 (Ollama offline):
     - If `len(missing) + len(stale) <= 5`: generate the cards following the JSON schema in
       `<devflow-root>/references/review-cards.md` and apply deterministically via:
         node <devflow-root>/scripts/review-cards.mjs --apply-json -
     - If `len(missing) + len(stale) > 5`: do NOT fail silently — record
       `pending_review_cards: [<IDs>]` in the distillation journal entry AND surface it in
       the closing report (D6).
   - Exit 1: report every failed ID + validation error verbatim; keep already-saved cards.

3. Recompile project memory index (optional project adapter — see `<devflow-root>/references/optional-adapters.md`;
   only run if `scripts/compile-memory-index.mjs` exists in the project, never assume it exists by default):
     node scripts/compile-memory-index.mjs && node scripts/compile-memory-index.mjs --check

4. Record in the distillation journal entry:
     "review_cards": {"generated": N, "updated": N, "pruned": N, "pending": [...], "backend": "ollama|apply-json|pending"}
```

### D6 — Distillation Complete & State Update
```
After D5 reconciliation, acquire lock → update state.json:
  memory.last_distillation = now (ISO timestamp)
  memory.journal_entries_since_distillation = 0
  memory.rules_count = count of active entries in RULES_INDEX.md (POST D5)
  memory.anti_patterns_count = count of active entries in ANTI_PATTERNS_INDEX.md (POST D5)
  memory.decisions_count = count entries in DECISIONS_INDEX.md (POST D5)
  memory.contracts_count = count entries in CONTRACTS_INDEX.md (POST D5)
  session.status = "distilled"
Release lock

Append to evolution/evolution_log.jsonl:
  {"timestamp": "...", "event": "distillation_complete", "rules_promoted": N, "aps_triggered": N,
   "friction_lines": N, "mutation_proposals": N}

Write journal entry to memory/journal/YYYY-WWW.jsonl with distillation summary
```

**SURFACE THE PROPOSALS (AND `pending_review_cards`) IN THE CLOSING REPORT — this is the reader, and it is a person.**
Any `devflow_mutation_proposal` emitted at D3.5 MUST appear in the text the operator reads when
this mode ends: the section it affects, the 3+ citations, and the draft. Likewise, if D5.5 left
any `pending_review_cards` (e.g., Ollama offline with delta `> 5`), list those IDs and the exact
`--sync` command to run later. Appending to `evolution_log.jsonl` or journal and saying nothing
does NOT count as surfacing.

> This requirement is not bureaucracy — it is what D4 died for. A step that writes something
> nobody reads is a dead-write gate reporting success for an operation with no consumer, and
> `evolution_log.jsonl` easily drifts into that state if its entries are never read back. The
> operator, at the end of a distill, is a reader who actually acts. Land it there or do not build it.

STOP. Memory distilled, counters reset.
