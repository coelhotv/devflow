# DEVFLOW Reference — Static Definitions

> Loaded on demand. Not part of normal bootstrap.

---

## File Reference Map

```text
.agent/
  DEVFLOW.md                    ← skill symlink (do not edit without meta-evolution approval)
  state.json                    ← local session state (read first, write last; git-ignored)
  constitution.md               ← optional governing project principles

  memory/
    RULES_INDEX.md              ← Rules sparse index
    ANTI_PATTERNS_INDEX.md      ← Anti-Patterns sparse index
    DECISIONS_INDEX.md          ← ADR sparse index
    CONTRACTS_INDEX.md          ← Contracts sparse index
    KNOWLEDGE_INDEX.md          ← Knowledge sparse index
    review_cards.json           ← Optional Review Cards sidecar (references/review-cards.md)
    rules/<category>/R-NNN.md
    anti-patterns/<category>/AP-NNN.md
    decisions/<category>/ADR-NNN.md
    contracts/<category>/CON-NNN.md
    knowledge/<category>/K-NNN.md
    journal/YYYY-WWW.jsonl      ← append-only sprint journal
    journal/archive/YYYY-WXX-WYY.json
    attempts.jsonl              ← append-only tried-and-reverted ledger
    process-friction.jsonl      ← append-only DEVFLOW friction ledger

  evolution/
    genes.json                  ← behavior parameters (git-ignored)
    evolution_log.jsonl         ← append-only mutation history (git-ignored)

  sessions/
    .lock                       ← optimistic write lock (git-ignored)
    events.jsonl                ← append-only session events (git-ignored)

plans/
  specs/
    NNN-feature-name/
      spec.md                   ← WHAT/WHY, user stories, FRs, SCs, POs
      plan.md                   ← technical plan and clarifications
      tasks.md                  ← durable task list mirrored into TodoWrite
      analysis-<slice>.md       ← per-slice C1.5 reality check (root analysis.md is a skeleton)
      checklists/requirements.md
      contracts/*.md
```

---

## Locking Protocol (Detailed)

Before writing to any shared `.agent/memory/*_INDEX.md` file:

1. Read `.agent/sessions/.lock`:
   - Empty or `{"writing": null}` → proceed.
   - Timestamp older than 30 minutes → override stale lock and append `{"event": "stale_lock_override"}` to `events.jsonl`.
   - Active lock (< 30 min) → wait 5 seconds, retry up to 3 times; if still locked, report to the operator.
2. Write lock:
   ```json
   {"session_id": "<id>", "started_at": "<ISO>", "writing": "<filename>"}
   ```
3. Perform the write operation.
4. Clear lock:
   ```json
   {"session_id": "<id>", "started_at": "<ISO>", "writing": null}
   ```

**Exceptions (no lock required):**
- `events.jsonl` (append-only)
- `journal/*.jsonl` (append-only)
- `attempts.jsonl` (append-only)
- `process-friction.jsonl` (append-only)
- `state.json` (read-check-write: verify `mtime` did not change between read and write)

---

## Suggested Response Format

```text
DEVFLOW [mode] — [project] — [date]

Goal
  [Current goal and type]

Assess
  [Files read: state.json, N rules loaded (R-NNN...), N APs loaded, knowledge topics]

Execute
  [Actions performed with file:line references]
  [Quality gates run and results]
  [RC5 Self-Review: clean | auto-fixed N | ASK blocked]

Record
  Rules:         [R-NNN added/updated, or "none"]
  Anti-Patterns: [AP-NNN added/triggered, or "none"]
  ADRs:          [ADR-NNN created/referenced, or "none"]
  Contracts:     [CON-NNN checked/updated, or "none"]
  Journal:       [entry written to YYYY-WWW.jsonl]

Next Session
  [What the next session should know]
  Distillation needed: yes/no (<N> entries since last)
  Pending human approvals: [list or "none"]
```

---

## Gene Reference

Default values in `templates/genes.json`:

| Gene | Default | Description |
|---|---|---|
| `memory_distillation_threshold` | `15` | Journal entries before distillation becomes due |
| `auto_promote_rule_after_incidents` | `2` | Incident count to flag promotion candidate |
| `require_adr_for_schema_changes` | `true` | Gate on schema modifications |
| `require_adr_for_api_breaking_changes` | `true` | Gate on breaking API changes |
| `enforce_contract_checks` | `true` | Enforce contract gateway in coding mode |
| `rule_review_cadence_weeks` | `12` | Weeks before a rule is flagged for review |
| `anti_pattern_expiry_weeks` | `52` | Weeks before an untriggered AP is flagged |

---

## Session State Machine (8 Skills)

```text
/devflow              → Phase 0 Bootstrap → STOP
/devflow-ideation     → I0–I5 (diagnostic draft) → STOP
/devflow-spec         → S0–S6 (spec.md + POs) → STOP
/devflow-ceremony     → RC1–RC4 / RC-SEC / RC-AUTO → STOP
/devflow-plan         → P0–P4 (plan.md + tasks.md) → STOP
/devflow-code         → C0–C1.5–C2 (STOP for "go") → C3 → C4 → C4.5 (inline RC5) → C5 → STOP
/devflow-review       → R0–R1 (RC5) → RC6 (ai-review.sh) → R2–R5 (memory sync) → STOP
/devflow-distill      → D0–D6 (compress, recount, lifecycle, D5.5 cards) → STOP
```
