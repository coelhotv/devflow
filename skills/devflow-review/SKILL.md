---
name: devflow-review
description: >-
  Executes formal PR and code review: R0–R5 violation scan, RC5 pre-landing checklist, cold
  independent RC6 AI review (`ai-review.sh`), verifiable-proof tie-breaker, and memory lifecycle
  sync. Operator-invoked (`/devflow-review`). Never auto-invoke: mode selection belongs to the
  operator (R-065).
compatibility: Designed for Claude Code (or similar products)
---

# DEVFLOW Reviewing Mode (R0–R5, RC5 & RC6)

> **Mandatory order:** If `.agent/state.json` was not read in this session, invoke `/devflow` first (Bootstrap, Hard Stop, R-065). This skill reads and writes `.agent/state.json`, which is the only valid mode transition.
>
> References and scripts live at the installed skill root (`<devflow-root>/references/` and `<devflow-root>/scripts/`).

## Mode: Reviewing

**Purpose:** Audit diffs and pull requests against project rules, contracts, and ADRs; run independent cold-start AI review (`RC6`); and sync triggered rules/anti-patterns back into `.agent/memory/`.

### R0 — State Transition to Reviewing

Update `.agent/state.json` immediately:

```json
{
  "session": {
    "mode": "reviewing",
    "status": "reviewing",
    "goal": "<PR # or review target>"
  }
}
```

### R1 — Load Review Context & RC5 Checklist

1. Load relevant entries from `RULES_INDEX.md`, `ANTI_PATTERNS_INDEX.md`, `CONTRACTS_INDEX.md`, and `DECISIONS_INDEX.md`.
2. **Read `<devflow-root>/references/rc5-checklist.md`** (shared single source of truth with `/devflow-code` C4.5).
3. Run **Pass 0** (PO audit, slice-scoped, `evidence_class:` check, `[!] unavailable` reported as disarmed gate).
4. Run **Pass 1** (CRITICAL diff checklist + `Pre-Report Gate` + `Verification of Claims` + `Suppressions`).
   - Quick-ref: `node <devflow-root>/scripts/select-rules.mjs --diff-file <diff> --format card --limit 10` (project-local script takes precedence if present).
5. Apply **Fix-First** protocol (auto-fix safe issues including archaeology comments; present `ASK` items to operator).
6. Update `state.json.code_review` and append `code_review_complete` to `events.jsonl`.

If any **ASK** items exist → **STOP** and await operator decision. Do not proceed to R2.

### RC6 — Independent AI Review (Cold Process)

Unlike RC5 (in-context, fix-first), **RC6 runs in a fresh headless process** with zero coding-session history and **only flags** (no auto-fix).

- **Read `<devflow-root>/references/rc6-protocol.md`** for full context assembly, polyglot coverage globs, `executive_summary`, public-repo fail-closed `receipt` mode, Extensions #6–#9, and JSON schema.
- Run: `<devflow-root>/scripts/ai-review.sh [PR#] [--json-out=PATH] [--post]` (defaults: `RC6_LANG=en`, `RC6_POLYGLOT=1`, `RC6_MAX_CHUNKS=8`).
- **Always read the JSON output file** (never parse stdout).
- **Read the last stderr `VERDICT` line:**
  - `coverage=partial`, `truncated=<N>`, `selector=FAILED`, or `reviewers_min=1` on Tier 2 must be recorded explicitly in the PR — **do not re-run RC6 on the same commit**.
- **Public repo security:** on `PUBLIC` repos (or unknown visibility in `auto` mode), `--post` enters fail-closed `receipt` mode and saves full findings privately to `.agent/reviews/pr-<N>.md` (or `$TMPDIR/rc6-reports/`).
- **Gate:**
  - `CRITICAL`/`HIGH` with `introduced: true` → **STOP** and await operator decision.
  - `pre_existing` findings (`introduced: false`): security findings in public repos trigger a **public-disclosure STOP** (`references/public-repo-security-ops.md`); functional `pre_existing` items are triaged and tracked in the private review note.
- **Verifiable-Proof Tie-Breaker:** never dismiss a `CRITICAL`/`HIGH` (`introduced: true`) finding on prose alone. Refutation requires either (a) an executed test/command with pasted output proving the case passes, or (b) a direct `file:line` citation proving the guard/symbol exists and is active. Without proof: fix or escalate to the operator.

Update `state.json.ai_review` and append `ai_review_complete` to `events.jsonl`.

### R2 — Violation Scan

For each changed file, check:
- `ANTI_PATTERNS_INDEX.md`: triggered `AP-NNN`?
- `CONTRACTS_INDEX.md`: modified `CON-NNN` interface?
- `DECISIONS_INDEX.md`: contradiction with accepted `ADR-NNN`?
- `RULES_INDEX.md`: missed applicable `R-NNN`?

### R3 — Severity Classification

- **CRITICAL:** contract violation without ADR, or contradiction with accepted ADR.
- **HIGH:** triggered `AP-NNN`.
- **MEDIUM:** rule omission without incident yet.
- **LOW:** style or verbosity concern.

### R4 — Memory Update

- Triggered `AP-NNN` → acquire `.lock`, increment `trigger_count` in `ANTI_PATTERNS_INDEX.md`, release `.lock`.
- New recurring pattern (>2× in project) → propose new `AP-NNN` (index + detail file).
- Well-applied rules → record as positive signal in journal.
- Append `{"event": "review_complete", "violations": [...], "compliant": [...]}` to `events.jsonl`.

### R5 — Review Output & State Update

Output structured review (`CRITICAL`, `HIGH`, `MEDIUM`, memory updates made, positive signals). Update `state.json`: `session.status = "reviewed"`. Write journal entry to `.agent/memory/journal/YYYY-WWW.jsonl`.

**STOP.** Await merge decision.

### Optional External Code Review Integration

See `<devflow-root>/references/combined-workflow-guide.md` for pairing DEVFLOW review (memory sync and lifecycle updates) with an external technical code-review skill.

## Quick Reference — Do / Do Not

| DO | DO NOT |
|---|---|
| Read `references/rc5-checklist.md` before auditing the diff | Rely on memory of the checklist |
| Read `RC6` output from `--json-out` file, never stdout | Re-run RC6 on the same commit after `coverage=partial` |
| Report `reviewers_min=1`, `truncated=<N>`, `selector=FAILED` honestly | Summarize a partial run as a "clean double pass" |
| Dismiss `CRITICAL`/`HIGH` only with test output or `file:line` proof | Refute RC6 findings by prose argument alone |
| Follow fail-closed `receipt` mode on public repos | Leak vault memories or raw findings onto public PRs |
| Record triggered APs and new patterns into `.agent/memory/` | Finish a review without updating state and journal |
