---
name: devflow-code
description: >-
  Executes structured feature delivery: pre-code checklist, reality check, contract gateway,
  implementation order, quality gates, Proof Obligation closing, inline C4.5 pre-push RC5
  self-review, and C5 post-code memory recording. Operator-invoked (`/devflow-code`). Never
  auto-invoke: mode selection belongs to the operator (R-065).
compatibility: Designed for Claude Code (or similar products)
---

# DEVFLOW Coding Mode (C0–C5 + inline C4.5 RC5)

> **Mandatory order:** If `.agent/state.json` was not read in this session, invoke `/devflow` first (Bootstrap, Hard Stop, R-065). This skill reads and writes `.agent/state.json`, which is the only valid mode transition.
>
> References and scripts live at the installed skill root (`<devflow-root>/references/` and `<devflow-root>/scripts/`).

## Mode: Coding

### C0 — State Transition to Analysis

Update `.agent/state.json` immediately before C1 (verify `mtime` changed):

```json
{
  "session": {
    "mode": "coding",
    "status": "analysis",
    "goal": "<from planning or operator input>",
    "goal_type": "<feature|fix|refactor|docs|chore>"
  }
}
```

If `session.handoff` exists in `state.json`, **display it before C1** (`next_step`, each `failed` with its exact `reason`, and `not_tried`). Repeating a `failed` approach requires new evidence that the root cause changed. Never treat `not_tried` as done. If `handoff.spec` belongs to another goal, display and ignore it.

### C1 — Pre-Code Checklist

Verify before writing any code (full rationale and templates: `<devflow-root>/references/c1-preflight.md`):

- [ ] **Branch sync:** `git fetch origin` + confirm base branch is current before creating a branch or spawning sub-agents on shared packages.
- [ ] **Memory & cards:** load relevant `RULES_INDEX.md` / `ANTI_PATTERNS_INDEX.md` / `CONTRACTS_INDEX.md` entries. When `select-rules.mjs` is available, run `node <devflow-root>/scripts/select-rules.mjs --paths <target_files...> --format card --limit 15` (project-local `scripts/select-rules.mjs` takes precedence).
- [ ] **Release / versioning check** (when applicable): affected platform(s), SemVer impact, version source(s), `CHANGELOG.md [Unreleased]`, mobile store-note relevance.
- [ ] **Canonical path check:** confirm target files exist uniquely on disk (`find`), verify definitions (not just call sites), and confirm path aliases.
- [ ] **Resolved runners (mandatory before any gate or `po.proof:`):** resolve `test`, `lint`, `typecheck`, `build` in precedence order — (1) `state.json`, (2) project manifest (`package.json`, `Cargo.toml`, `pyproject.toml`, `Makefile`, `go.mod`), (3) ask the operator. Never guess a command; record the source of each runner in the transcript. In monorepos, resolve per target workspace. Unresolved = `NONE`, and dependent POs close as `[!] unavailable`.
- [ ] **Read the full spec:** extract core + peripheral deliverables (schemas, migrations, contracts, tests, config). For every new/changed field, verify **both Write Path and Read Path** (validation schema, `.select()`/query calls, detail/edit UI, migration SQL).

### C1.5 — Artifact Coverage Analysis

- **Tier 0:** skip.
- **Tier 1:** run only if C1 spots real coupling or blast radius; create `analysis.md` solely for that finding.
- **Tier 2:** **mandatory**, written to `analysis-<slice>.md` scoped to the current slice's target files (never inherit a `PASS` from a Planning skeleton or an earlier slice).

Read `<devflow-root>/references/c15-reality-check.md` for full Tier 2 rules (`1b` Obtainability, `1c` Stopping Condition & `<!-- deferred: -->`, `1d` Uncertainty, `1e` Cold Second Opinion via `second-opinion.sh`, `1f` Code Assertions, `1g` Primitive Writers & `## Plan Corrections`, `1h` Multi-Entry Path Matrix, `1i` Platform Contracts & Spikes, and Item 5 Behavioral Failure Modes table).

**Core gate items:**
1. **Reality Check Evidence Table:** verify every symbol/table/signature named in `spec.md`/`plan.md` against the real repo (`file:line` read in this session). Unverified rows **block** `PASS`.
2. **Cross-File Consistency:** `spec.md ↔ plan.md ↔ tasks.md ↔ analysis-<slice>.md` must agree.
3. **Data-Migration Completeness:** schema/enum/format/unit changes require a reversible migration plan.
4. **Honesty Rule:** a Tier 2 analysis finding zero gaps warrants skepticism — consider running `second-opinion.sh --artifact analysis`.
5. **Behavioral Failure Modes:** define degenerate-input cases (`NULL`, `0`, boundary, missing join, wrong case) and negative-path tests for new/changed logic.

### C2 — Contract Gateway

- **Contract check:** grep `CONTRACTS_INDEX.md` for every touched file/export. Breaking a contract without an accepted `ADR-NNN` → **STOP**, draft the ADR, and ask the operator.
- **Ceremony coverage & Divergence Trigger:**
  - *Static audit:* flag Tier 2 work with no ceremonies run, security/data surfaces without `RC-SEC`, or UI/dev-facing work without design/devex review.
  - *Dynamic Divergence Trigger (mandatory STOP):* halt and suggest a ceremony if scope upgraded Tier `1→2`, an unexpected contract break surfaced, a new security/data surface appeared, or blast radius exceeded the plan.
- **Present pre-code gate summary:** goal, tier, files to modify, resolved runners, `C1.5` verdict, contracts/ADRs, `Ceremony coverage: [ok | gaps | divergence]`, and open risks.
- **STOP and wait for explicit operator instruction:**
  - `"go"` → set `session.status = "coding"`, create `TodoWrite` list mirroring `tasks.md` (if absent, create 1 item per deliverable, AC/DoD, C4 gate, and C5 step), proceed to C3.
  - External runner handoff → set `session.status = "coding"`, resume at C5.
  - `"stop"` → set `session.status = "halted"`, preserve state and exit.

### C3 — Implementation Order

Follow dependency order across layers:
1. Schema / migrations / types
2. Core logic / services / validation
3. UI / entrypoints / wiring
4. Tests (when writing TDD tests, paste the expected `red:` failure first — must fail on assertion/missing symbol, not syntax/import)

**Execution rules:**
- Run the task's `Validate:` command after each file change.
- Run **lint before each `git commit`** (`implement → lint → fix → commit`), not only at final C4.
- Fix errors in dependency order: **imports → types → logic → style**.
- **Hygiene:** no delivery-archaeology comments (`// spec NNN`, `// RC6`, `// smoke`) and no new `eslint-disable` suppressions for hook/safety rules without explicit operator approval.

### C4 — Quality Gates

Run all resolved runners for the touched scope (`test`, `lint`, `typecheck`, `build`). Record exact outputs.
- **Release / versioning check (when applicable):** verify version sources and `CHANGELOG.md [Unreleased]` independently from lint/tests.
- **File-by-File DoD:** read every touched definition file (not just callers) and cite `file:line` confirming the required behavior is present.

**Loop abort trio (stop immediately on any trigger):**
1. **Net delta:** a fix introduces more errors than it resolves.
2. **Identical repetition:** the exact same error persists after 3 attempts.
3. **Scope reclassification:** the fix requires architectural change — return to Planning.

On abort: do **not** commit, push, or mark POs `[x]`. Record state and **STOP**.

**Close every Proof Obligation (Tier 1+):**
1. Run `proof:` (or perform `MANUAL —` action) and paste actual output into the transcript.
2. Confirm output satisfies `expect:` and run tier-appropriate `guard:`.
3. Declare `evidence_class:` (`reconciliation` | `execution` | `static-read` | `inference`) and verify it matches what `proof:` promised. Recording blind spots in `uncertainty:` on an `execution`-closed PO does **not** downgrade `evidence_class:` or reopen the PO.
4. Flip `[ ] open` → `[x] done` **only** with pasted evidence. If a check genuinely could not run, close as `[!] unavailable — <reason>` (visible debt; never counts as `[x]`).

For device-matrix batch smoke and mechanical pre-flight before `awaiting_smoke`, read `<devflow-root>/references/platform-smoke.md`.

### C4.5 — Pre-Push Self-Review (RC5, Tier 1+; Tier 0 skip)

Runs **inline inside Coding mode** (`session.mode` stays `"coding"` — no mode switch and no extra operator command required):

1. **Read `<devflow-root>/references/rc5-checklist.md`** before inspecting the diff.
2. **Pass 0 (PO audit, slice-scoped):** verify every PO owned by this slice has pasted evidence, matching `evidence_class:`, and no silent `[x]` over unrunnable checks (flag `[!]` as disarmed gates).
3. **Pass 1 (CRITICAL diff check) + Fix-First:** run the checklist over `git diff` (optionally run `node <devflow-root>/scripts/select-rules.mjs --diff-file <diff> --format card --limit 10`). Auto-fix safe issues (including archaeology comments); if code changed, **re-run C4 gates**.
4. **Gate:** if any **ASK** item remains → **STOP** and wait for operator decision before C5.
5. **Required verdict line in C5 closing report:** `RC5 Self-Review: clean | auto-fixed N | ASK blocked`.

*(For formal post-push / PR review, cold independent `RC6`, and memory sync, the operator invokes `/devflow-review`.)*

### C5 — Post-Code Protocol (mandatory — do not skip)

Full rationale and edge-case rules: `<devflow-root>/references/c5-memory-protocol.md`. Execute in order:

- [ ] **0. Linter/Test-First, Prose-Last:**
  - Repeatable AST/syntax pattern → encode as a linter `error` rule (not new prose). Mark superseded memory `status: "superseded"`, `layer: "cold"`, `automated_by`.
  - Pure calculation or state-transition bug → encode as a unit or property test.
  - Only cross-layer, DB/RLS, migration, or native-platform contracts become `R-NNN` / `AP-NNN`.
- [ ] **1. Bug fixed?**
  - Search existing classes FIRST: `node <devflow-root>/scripts/recount-memory.mjs --find-similar "<bug>"` (project-local script takes precedence) or `grep` over `ANTI_PATTERNS_INDEX.md`.
  - Vary the search terms at least once (term matching is not semantic).
  - Match → increment/amend the existing AP; do not coin a sibling ID.
  - No match → coin new `AP-NNN` after checking the index on disk.
  - Record the exact search terms and outcome (`matched <ID>` / `no match`) in the journal.
  - If an optional compiled memory index exists (`references/optional-adapters.md`), check freshness first.
- [ ] **1b. Tried, measured, and reverted?**
  - Append one entry to `.agent/memory/attempts.jsonl` (number measured, baseline, failure cause, SHA/trace, `terms`, `verdict`).
  - Commit the entry in a **separate commit** from the reverted intervention so `git revert` does not erase the memory.
- [ ] **1c. Did DEVFLOW itself get in the way?**
  - Append one line to `.agent/memory/process-friction.jsonl`:
    `{"ts":"<ISO>","skill":"devflow-code","section":"<section>","kind":"unsatisfiable|no-slot|reinvented|contradiction|stale","what":"<one line>","workaround":"<payload>","spec":"<NNN|task>","promoted":null}`
  - Silence is expected when no friction occurred; never fabricate an entry.
- [ ] **2. New pattern discovered** (not enforceable by lint/test per step 0)? → Add `R-NNN` to `RULES_INDEX.md` + `rules/<cat>/R-NNN.md`.
- [ ] **3. Contract updated?** → Update `CONTRACTS_INDEX.md` (`CON-NNN`) + `contracts/<cat>/CON-NNN.md`.
- [ ] **4. Architectural decision made?** → Record accepted `ADR-NNN` in `DECISIONS_INDEX.md` + detail file.
- [ ] **4b. Artifact Truth Reconciliation (Tier 1+):**
  - Rewrite any refuted premise in the **body** of `spec.md` / `plan.md` / `tasks.md` in the same commit (never park corrections in an appendix while leaving the body contradicting it).
  - Annotate refuted ceremony findings in place with date.
  - Uncheck invalidated items in `checklists/requirements.md` and state why.
- [ ] **5. Lock → update `*_INDEX.md` → unlock** (see `<devflow-root>/references/DEVFLOW-REFERENCE.md`).
- [ ] **6. Append event** to `.agent/sessions/events.jsonl`: `{"timestamp":"<ISO>","event":"coding_complete","files":[...],"rules_applied":[...],"aps_triggered":[...]}`.
- [ ] **7. Write journal entry** to `.agent/memory/journal/YYYY-WWW.jsonl`: include release/versioning summary (when applicable) and the `RC5 Self-Review:` verdict.
- [ ] **7b. HANDOFF (mandatory):** overwrite `session.handoff` in `.agent/state.json` (in the same write as step 8) so the next session sees it automatically at C0:
  ```json
  {
    "written_at": "<ISO>",
    "spec": "<NNN or null>",
    "next_step": "<concrete next action, one line>",
    "failed": [{"what": "<approach>", "reason": "<EXACT error/output/file:line>", "attempt": "<attempts.jsonl id/terms or null>"}],
    "worked": [{"what": "...", "evidence": "<command+output or file:line from THIS session>"}],
    "not_tried": ["<unverified idea or deferred item>"]
  }
  ```
  - `reason` must be the literal error/output (vague strings like "did not work" are forbidden).
  - Put items in `worked` **only** with evidence from THIS session; otherwise demote them to `not_tried`.
  - Link reverted interventions via `attempt`. Nothing failed → `"failed": []`.
  - Without `state.json`, write the same block in the spec's next-step section (or end of final reply).
- [ ] **8. Update `.agent/state.json`:**
  - Set `session.status = "completed"`.
  - Increment `memory.journal_entries_since_distillation`.
  - Set `quality_gates.index_loaded_at = now`.
  - Write to disk and verify `mtime`.
- [ ] **9. Distillation check:** if `journal_entries_since_distillation >= genes.memory_distillation_threshold`, tell the operator `/devflow-distill` is due and **STOP** (never start Distillation automatically).

STOP. Await next task or operator instruction.

### Optional External Integrations

Optional external workflow or review skills may wrap DEVFLOW (see `<devflow-root>/references/combined-workflow-guide.md`):
- Before external execution: run DEVFLOW Bootstrap + C1/C1.5 + C2 Contract Gateway.
- During execution: enforce C3 + C4 constraints and run C4.5 RC5 before push (Tier 1+).
- After execution: run DEVFLOW C5 (Post-Code Protocol — memory update).

## Quick Reference — Do / Do Not

| DO | DO NOT |
|---|---|
| Resolve `test`/`lint`/`typecheck`/`build` in C1 with source | Guess commands inside `po.proof:` |
| Check both Write Path and Read Path in Target Files | Mark deliverables done by checking only call sites |
| Run C4.5 reading `references/rc5-checklist.md` before C5 | Skip pre-push RC5 on Tier 1+ work |
| Abort on net delta, 3× identical error, or scope shift | Retry blindly or commit with failing gates |
| Record exact `reason` and session evidence in `session.handoff` (7b) | Write vague failures or claim unverified `worked` items |
| Fix refuted premises in the artifact body, same commit (4b) | Park corrections in an appendix while body contradicts it |
| Emit `RC5 Self-Review:` line in the C5 closing report | End Coding mode without reporting self-review outcome |
