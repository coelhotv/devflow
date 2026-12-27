# C1.5 — Artifact Coverage Analysis & Reality Check

Run BEFORE C2 and BEFORE writing code.
- **Tier 2:** always mandatory.
- **Tier 1:** only when C1.5 spots a real risk (then write a focused `analysis.md` for it).
- **Tier 0:** skip.

**Hard-won lesson:** An `analysis.md` that validates the spec's *narrative* instead of the *real repo* is worse than no analysis — it stamps "PASS / 100%" on top of critical bugs (an enum that did not exist, a cap in the wrong file, an insert that bypassed the canonical RPC). The format is not the safety; **running it against the code is**. An analysis without code evidence is a self-fulfilling rubber stamp.

## Inputs & Output Location

- **Inputs:** `spec.md`, `plan.md`, `tasks.md`, `checklists/requirements.md`, `contracts/` (if any), `.agent/constitution.md`, `CONTRACTS_INDEX.md`, `DECISIONS_INDEX.md`, rules/APs from bootstrap, AND **THE REAL REPOSITORY** (`find` / `grep` / MCP / Read — not memory, not the spec's own claims).
- **Output:** `plans/specs/NNN-feature-name/analysis.md` — or, when the epic is SLICED, `analysis-<slice>.md`, scoped to THIS slice's target files. A root `analysis.md` from Planning is a skeleton: re-verify against the repo, never inherit its PASS (an earlier slice probably moved what it validated).

---

## Reality Check Items

### 1. Evidence Table

Required, populated, no PASS without it. For every target file/symbol:

| Spec claim | Real repo (`file:line`) | Verified? | Note |
|---|---|---|---|

- `Verified?` = `✅` only after `find`/`grep`/Read confirmed it ON DISK. `❌` or `UNVERIFIED` blocks.
- The file that DEFINES a symbol is the target, not a caller (re-confirm at C4).
- Examples of claims that MUST be verified against the repo, not assumed:
  - an enum/CHECK includes a value the spec depends on (e.g., `dosage_unit` includes `mg/ml`)
  - a cap/limit lives in the file the spec names (grep the actual `.max(...)`)
  - an RPC/function has the signature the plan calls (read its definition)
  - a column exists with the type/precision the plan assumes (`information_schema`/MCP)
  - a "new" helper/contract isn't already defined elsewhere (no duplication)

### 1b. Obtainability of the Promised Output

Item 1 proves a symbol EXISTS; it does NOT prove the deliverable can be PRODUCED. A plan can be 100% `✅` on every symbol it names and still promise an output the data cannot yield, because the gap is a capability nobody wrote down.

For every FR / SC / PO of THIS slice that reads, joins, aggregates, or reports data, answer:

| Promise | Granularity/field it needs | Does the real schema yield it? | Evidence |
|---|---|---|---|

Check:
- Is the promised output obtainable from the real schema AT THE GRANULARITY PROMISED? (e.g., a per-occurrence alert needs a per-occurrence key: if the table only has a parent id, or one row covers N occurrences, the promise is not implementable as written.)
- Does the join the promise needs actually exist — FK, or a column to join ON?
- Does absence of a row mean what the promise assumes? (Early returns, swallowed inserts, and deliberate skips all produce "no row" without meaning "did not happen".)

A promise that fails here is NOT a task to code: it is a DECISION to take back to the operator (approximate, or migrate the schema) and the FR/PO must be rewritten to promise what the chosen option delivers. Shipping the query anyway ships a number that answers a different question.

### 1c. Stopping Condition & `<!-- deferred: -->`

The Evidence Table says what to verify, not when to stop. Without a stopping condition, the agent under-reads (PASS becomes a rubber stamp) or spirals. STOP searching when ONE of these triggers, and DECLARE which one in `analysis.md`:

- **(i) BOUNDARY** — the call chain reached an external boundary (SDK, network, DB, binary).
- **(ii) SATURATION** — 3 consecutive expanded files with zero new behavioral assertions.
- **(iii) CEILING** — 15 files read for this capability (3 high-relevance files beat 10 mediocre ones).

If unread files remain, RECORD at the end of `analysis.md`:

```markdown
<!-- deferred: path/a.ts, path/b.sql — reason: ceiling reached; resume here -->
```

The `deferred:` marker is the resumption point for the next session — not silent debt.

Stopping does NOT relax the gate: PASS still requires a populated Evidence Table (item 1). Stopping with an `❌`/`UNVERIFIED` row in the table is a BLOCK, not a valid stop.

### 1d. Record Ignorance Instead of Filling It (`uncertainty:`)

`1c` says when to STOP; `1d` says what to do with what remained unknown.

- Every row of the Evidence Table that did not close `✅`, and every promise from `1b` whose obtainability you could not decide, goes to `uncertainty:` — in the corresponding AC's `po` block when one exists, or in a `## Uncertainty` list at the end of `analysis.md` when not.
- Format: one line per item: `what you do not know · what you would do to find out · what you assumed meanwhile`.
- **HARD RULE:** It is FORBIDDEN to turn ignorance into plausible content.
- A populated `uncertainty:` NEVER blocks PASS; an `❌`/`UNVERIFIED` row in the Evidence Table still blocks (item 1).
- Do not confuse the two: `UNVERIFIED` is a spec claim you did not check (verification debt); `uncertainty` is something you checked and still have no answer for (knowledge debt).
- An empty `uncertainty:` means "nothing to declare", NEVER "I verified everything".
- **WARNING:** This is NOT a new channel to ask the operator questions: S4's limit of 3 `[NEEDS CLARIFICATION]` markers remains intact and remains the only path for ambiguity that changes scope, UX, security, architecture, or data model. `uncertainty:` is a log, not a question — if an item NEEDS an operator decision, it is an S4 marker, not a line here.

### 1e. Independent Second Opinion (`second-opinion.sh`)

Tier 2, optional; Tier 0/1: DO NOT call.

With `analysis.md` written and BEFORE declaring PASS, you may request an independent reader:

```bash
<devflow-root>/scripts/second-opinion.sh --artifact analysis \
  --spec-dir plans/specs/NNN-feature --file plans/specs/NNN-feature/analysis[-<slice>].md
```

Cold process: the engine sees only the analysis, spec, and plan — nothing from this session. Recommended when the analysis found ZERO gaps on a Tier 2 epic (the honesty rule below already flags that as suspect).

Each returned finding becomes ONE line in `analysis.md`, with only one of two dispositions:
- `accepted` — with the evidence (`file:line`) you verified because of it; or
- `rejected` — with the reason, citing the passage that contradicts it.

The opinion is INPUT, not a verdict: it does not alter severity or the gate on its own. An accepted `HIGH` blocks because YOU accepted it with evidence, not because the script emitted it.

Output `"unavailable"` (no engine available) is fail-open: note it in `analysis.md` and proceed — absence of a second opinion never blocks C1.5.

### 1f. Code Assertions

The Evidence Table checks what the spec NAMES; it does not check assertions in the analysis/plan itself such as "X reads/writes/calls Y".

- Every such assertion MUST cite `file:line` READ in this session.
- Without reading it, it goes to `uncertainty:` (1d) — inference does not close `✅`.
- Unread carried-over premises are what C3 disproves (e.g., assuming an export reads the live list across all periods when only one shortcut read it and the others already used the view).

### 1g. Primitive Writers & `## Plan Corrections`

For every RPC/table/channel the slice touches, inventory ALL writers by grepping the WRITE primitive (e.g., the upsert name), not just the consumer the spec cites.

| Primitive | Writer (`file:line`) | Covered by slice? |
|---|---|---|

Out-of-scope writers become an operator decision or a declared item, never a smoke surprise (e.g., a second push channel discovered only during smoke testing).

Any finding that corrects the PLAN before coding goes into its own dedicated section `## Plan Corrections` in `analysis-<slice>.md` — `finding · measured evidence · correction to apply to plan.md/tasks.md` — referenced by C5/4b. Do not improvise a subsection inside another section.

### 1h. Multi-Entry Path Matrix

When the SAME user action enters through more than one surface (notification button, widget/Live Activity, full screen, open app, server job, another platform), list ALL of them in a table before C2:

| Action | Entry | Platform | App (`closed · background · open`) | Network (`on · off`) | Executor | Available data | Expected result |
|---|---|---|---|---|---|---|---|

- The same action must end in a SINGLE POINT (one function); a side effect written in only one path is a bug beacon (e.g., hiding the surface existed only on Android; offline "Snooze" dropped the action).
- Each cell becomes a MANUAL/smoke PO case (C4). An `"unknown"` cell = spike, not an assumption.

### 1i. Platform Contracts & Device Spikes

Every native SDK/OS behavior the design ASSUMES (background lifecycle, wire date format, who receives token/event, when UI redraws, what runs without opening the app) must cite a VERIFIED source (project contracts doc, `file:line` of a device test, or a spike from this session).

- Without a source → becomes a device spike TASK BEFORE C2, and the result enters the project contracts doc.
- `"The OS should..."` without a source goes to `uncertainty:` (1d).

---

### 2. Cross-File Consistency

`spec.md` ↔ `plan.md` ↔ `tasks.md` ↔ `analysis.md` must AGREE.
- Flag any contradiction (e.g., plan says "insert direct" while analysis says "via RPC").
- Contradiction between artifacts = `HIGH` at minimum.

### 3. Data-Migration Completeness

If a schema/enum/format/unit changes, there MUST be an explicit migration deliverable for existing rows (and a verification query). A format change without a data migration is a `CRITICAL` gap (legacy rows silently orphaned).

### 4. Coverage & Honesty Rules

**Coverage:** Every FR→task; every SC→C4 check; every P1/P2 story→independent test; every deliverable→task; every touched interface→`CON-NNN` (or new ADR if breaking).

**Honesty rules (anti-rubber-stamp):**
- NEVER write `"PASS / 100% / perfect / no gaps"` unless the Evidence Table is fully `✅` AND cross-file consistency holds. A confident PASS over unverified claims is a CRITICAL PROCESS FAILURE, not a pass.
- Prefer finding gaps. A first-pass analysis that finds zero gaps on a Tier 2 epic is suspect — re-run against the repo before declaring PASS.
- Record resolved gaps with IDs + the evidence that resolved them (do not delete history).

### 5. Behavioral Failure Modes

Required table for every NEW or CHANGED function/RPC/handler. Structure verification (items 1–4) proves a symbol EXISTS and matches the repo; it does NOT prove the symbol is ROBUST. Enumerate degenerate inputs and expected behavior BEFORE coding:

| Input / condition | Degenerate value | Expected behavior | Covered (test)? |
|---|---|---|---|

Degenerate-input catalog:
- every nullable arg → `NULL`
- every divisor / denominator → `0` and `NULL`
- quantities/amounts that round or truncate → `0` (silent no-op risk)
- every optional JOIN/FK/lookup → missing row (e.g. parent id `NULL`)
- every finite-domain field → out-of-set / wrong-case value (needs CHECK/enum guard)
- boundaries → min / max / empty / negative
- every monetary/ratio split (`total / n`) → cent-limit where rounding-up exceeds the total → truncate (floor), make the last slice absorb a non-negative residue (never a negative price)
- every optional numeric form field with coercion (`z.coerce.number`) → empty string `''` (cleared field) → preprocess `'' => null`; coercion must NOT turn `''` into `0` and fail `.positive()`
- every localized numeric string → decimal comma (`'1,0'`) → normalize `,`→`.` before `Number()` (else `NaN` breaks comparisons/plural)
- language footguns → e.g. SQL 3-valued logic (`col != x` excludes `NULL`), float rounding, off-by-one. (Stack-specific checklists live in project rules.)

Rules for this table:
- A NEW function with an empty failure-mode table is suspect — re-derive it.
- Each row's `Covered (test)?` MUST map to a negative-path test at C4 (not just happy-path).
- **Use the project's own failure-mode management if it has one:** if the project maintains an internal catalog of failure modes / degenerate inputs / change-preflight (a dedicated rule, an AP catalog, a preflight template, a checklist), LOAD IT and treat it as the authoritative source for this table — extend the rows above with the project's documented modes rather than only the generic ones. This generic list is the floor when the project has no such catalog; the project's catalog is the ceiling when it does. (Same principle RC-SEC applies to security.)

---

## Severity & Gate Rules

### Severity Levels
- **CRITICAL:** constitution conflict; breaking contract without accepted ADR; missing task for a baseline FR; format/enum/schema change without data migration; target path unverified/wrong; cross-file contradiction on a core flow.
- **HIGH:** ambiguous security/perf requirement; acceptance criterion without verification; cap/limit/contract targeted at the wrong file; checklist blocker.
- **MEDIUM:** terminology drift; weak NFR coverage; task-ordering risk.
- **LOW:** wording/style/process.

### Gate Behavior
- **CRITICAL or HIGH present** → STOP before C2, report `[DEVFLOW: ARTIFACT ANALYSIS BLOCKED]`.
- **Only MEDIUM/LOW** → continue to C2 with risks listed in `analysis.md`.
