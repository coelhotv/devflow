# RC5 — Pre-Landing Code Review Checklist

> **Single source of truth** for RC5, consumed by both `/devflow-code` (C4.5 inline, between C4 and C5) and `/devflow-review` (R1, or standalone `/devflow-review`).
> Loaded on demand. Not part of normal bootstrap.

---

## Scope, Applicability & Execution Modes

- **Tier applicability:** Mandatory on **Tier 1+**; skip on **Tier 0**.
- **Pass scope:** Run **Pass 0** (Proof Obligation Audit) first, then **Pass 1** (CRITICAL Checklist). **Pass 2 (Informational)** remains reserved for a future version — do **not** run it even on Tier 2.
- **Diff target:** Compute against the base branch (`git diff $(git merge-base HEAD <base-branch>)`, where `<base-branch>` defaults to `main` or the PR's base branch). RC5 is a **diff-only** review — the coding agent already holds full context without cold-start re-reads.
- **Invocation modes:**
  - **C4.5 inline (`/devflow-code`):** Runs after C4 quality gates are green, before C5 and before any push. Does **not** switch `session.mode` (remains `coding`; no new operator command required). If RC5 modifies code (AUTO-FIX or approved ASK fix), re-run C4 quality gates before proceeding to C5.
  - **Reviewing mode (`/devflow-review` R1):** Load `RULES_INDEX.md`, `ANTI_PATTERNS_INDEX.md`, `CONTRACTS_INDEX.md`, and `DECISIONS_INDEX.md` first:
    - Always include `hot` rules/anti-patterns.
    - Include `warm` rules/anti-patterns matching PR scope, changed files, tags, and stack.
    - Exclude `cold` entries unless the review requires historical investigation.
    - Load detail files for rules, anti-patterns, and contracts relevant to the PR scope.

---

## Pass 0 — Proof Obligation Audit (Tier 1+, Run FIRST)

Before judging code quality, verify that required proofs exist. This check is mechanical and must pass before Pass 1 begins:

1. **Establish slice scope first:** Identify the Proof Obligations (`po` blocks) owned by this slice (`slice:` field, or this slice's row in the spec's slice table). POs owned by a later slice are **out of scope** here — auditing them would block every slice of a sliced epic. On an unsliced spec, all POs are in scope.
2. **List in-scope POs:** Run `rtk grep '\`\`\`po' <spec files>` (or search the spec/tasks files) to enumerate every PO in scope.
3. **Verify completion status:** Confirm every in-scope PO has status `[x] done`. If any in-scope PO is still `[ ] open`, the work is incomplete — **reject and return to C4**.
4. **Verify pasted evidence:** For every `[x] done` PO, confirm there is pasted command/action output in the transcript demonstrating `expect:`. A `[x]` without pasted evidence is *"affirmed, not demonstrated"* — treat as a critical finding and **return to C4**.
5. **Confront `evidence_class:` against `proof:`:** Compare the declared `evidence_class:` with what `proof:` promised. An executable command closed with `static-read` or `inference` is *"affirmed, not demonstrated"* — **reject and return to C4**.
6. **Audit `[!] unavailable` separately:** `[!] unavailable` is **not** `[x] done`. Count `[!]` entries separately and **report each one as a disarmed gate**, including its stated reason. A slice may land with `[!]`, but a disarmed gate must never pass unnoticed.
7. **Scrutinize `MANUAL` POs:** Human-judged evidence requires extra scrutiny — verify that the pasted evidence (screenshot, `curl` output, device log) actually proves the stated claim.
8. **Verify `guard:` execution:** Confirm each PO's `guard:` check ran and showed no regression at the tier's required level.

Only after every in-scope PO is demonstrated (not merely claimed) proceed to Pass 1.

---

## Pass 1 — CRITICAL Checklist

> **Checklist is stack-agnostic by design.** The bullets below name bug **classes** with illustrative examples across stacks — the examples teach the shape of the bug and are **not** an allowlist. Project-specific instances come from item 6 (Domain Rule Conformance) materialized from the project's own catalogs. Do not hardcode any single project's stack.

**Quick-Ref Review Cards:** Before auditing hunks, run:
```bash
node <devflow-root>/scripts/select-rules.mjs --diff-file <diff> --format card --limit 10
```
*(A project-local `scripts/select-rules.mjs` takes precedence if present.)* Use the returned compact `bad -> fix` cards as a fast checklist over the diff hunks during RC5.

### 1. SQL & Data Safety
- String interpolation in SQL (even if values look numeric — always use parameterized queries).
- TOCTOU races: check-then-set patterns that should be a single atomic conditional write.
- Bypassing the project's validation or service layer for direct DB writes (e.g., `update_column`, raw queries, or UI code calling the DB client directly when a service layer owns that table).
- N+1 queries: missing eager loading or batched fetch for associations used inside loops or views.

### 2. Race Conditions & Concurrency
- Read-check-write without a uniqueness constraint or duplicate-key error handling.
- Find-or-create without a unique DB index (concurrent calls can create duplicates).
- Status transitions that do not use an atomic conditional update (`WHERE old_status = ? UPDATE SET new_status`).
- Unsafe HTML rendering (`dangerouslySetInnerHTML`, `v-html`, `.html_safe`) on user-controlled data (XSS).

### 3. LLM Output Trust Boundary
- LLM-generated values (emails, URLs, names) written to the DB without format validation (add guards such as `EMAIL_REGEXP`, `URI.parse`, `.strip`, or schema validation).
- Structured tool output (arrays, objects/hashes) accepted without type/shape checks before database writes.
- LLM-generated URLs fetched without an allowlist (SSRF risk if a URL points to an internal network).
- LLM output stored in knowledge bases without sanitization (stored prompt injection risk).

### 4. Shell Injection & Code Execution
- `subprocess.run()` / `Popen()` with `shell=True` and string interpolation — use argument arrays instead.
- `os.system()` with variable interpolation — replace with `subprocess.run()` + argument arrays.
- `eval()` / `exec()` on LLM-generated or untrusted input without sandboxing.

### 5. Enum & Value Completeness
When the diff introduces a new enum value, status string, tier name, or type constant:
- **Trace it through every consumer:** Read (do not just grep — **open and read**) each file that switches on, filters by, or displays that value. Flag any consumer that fails to handle the new value.
- **Check allowlists and filter arrays:** Search for arrays containing sibling values and verify the new value is included.
- **Check `case` / `switch` / `if-else` chains:** Confirm the new value does not fall through to an incorrect default branch.

### 6. Domain Rule Conformance (Project-Sourced)
The project catalogs loaded in R1 (or C1/C2) — project `CLAUDE.md` critical-rules section, `hot`/`warm` `R-NNN` and `AP-NNN` entries, and `CON-NNN` contracts — **are** the concrete checklist for this project. For **each** changed hunk:
- Map the hunk against the loaded rules/anti-patterns and **cite the ID** (`R-NNN` / `AP-NNN` / `CON-NNN`) when flagging — a finding grounded in the project's own catalog outranks a generic hunch.
- Focus on contract classes that generic linters miss: domain value semantics (units), enum values that must match DB `CHECK` constraints verbatim (value, accent, case), mandated call order between operations, date/timezone handling rules, and layer write ownership (which layer may write which table).
- When a hunk touches a domain covered by the catalog, review it **against the catalog**, not from first principles.

**Optional per-project overlay:** If `.agent/memory/rc5-domain.md` exists, load it as additional Pass 1 items (projects use it for worked examples too verbose for the rule index). Its absence is normal.

---

## Verification of Claims (Anti-Rationalization Rules)

Prevent rationalizing away real defects:
- Claiming *"this pattern is safe"* → cite the specific `file:line` proving safety.
- Claiming *"this is handled elsewhere"* → read and cite the handling code (`file:line`).
- Claiming *"tests cover this"* → name the exact test file and test case/method.
- **Never** say *"likely handled"* or *"probably tested"* — verify it directly or flag as unknown.

---

## Pre-Report Gate (Tier 1+, Before Writing Any Finding)

A finding that fails any of the three tests below **must not be reported**. This gate is symmetric to *Verification of Claims*: that rule prevents discarding real bugs; this gate prevents inventing unreal ones.

1. **Confidence Threshold (~80% verbal bet):** Report only what you would back in a bet (*"would I bet that this breaks in practice?"*) — roughly 80%+ confidence that it is a real defect in this code, not a stylistic preference. Below that bar, stay silent.
2. **Mandatory Proof for `HIGH` and `CRITICAL`:** Any `HIGH` or `CRITICAL` finding missing any of the three parts below must be downgraded to `MEDIUM` or dropped:
   - **(a) Exact snippet (`file:line`)** where the defect lives;
   - **(b) Concrete input / state → wrong outcome** (matching the defect's failure scenario);
   - **(c) Why current guards miss it** — which test, type check, schema, or lint rule should have blocked it and does not. Without **(c)**, the finding is only a hypothesis, and a hypothesis is not `CRITICAL`.
3. **Zero findings is a valid and expected result:** `Pre-Landing Review: No issues found.` is a healthy, frequent outcome. **Never** fabricate a finding (such as an invented `MEDIUM`) just to justify having run RC5 — noise trains the operator to ignore review output.

*(False-positive exclusions are listed once under **Suppressions — DO NOT flag** below.)*

---

## Fix-First Protocol

Apply this decision split between automatic fixes and operator judgment:

```
AUTO-FIX (agent fixes without asking):                ASK (needs human judgment):
├─ Dead code / unused variables                       ├─ Security (auth, XSS, injection)
├─ N+1 queries (missing eager loading)                ├─ Race conditions
├─ Stale comments contradicting code                  ├─ Design decisions
├─ Magic numbers → named constants                    ├─ Large fixes (>20 lines)
├─ Missing LLM output validation                      ├─ Enum completeness
├─ Version/path mismatches                            ├─ Removing functionality
├─ Variables assigned but never read                  └─ Anything changing user-visible
├─ Inline styles, O(n*m) view lookups                    behavior
└─ Delivery-archaeology comments
   (// spec ..., // RC6 ..., // smoke date)
   → remove or rewrite as timeless invariant
```

- **Rule of thumb:** If the fix is mechanical and a senior engineer would apply it without discussion → **AUTO-FIX**. If reasonable engineers could disagree about the fix → **ASK**.
- **`CRITICAL` findings default toward `ASK`** (inherently higher risk).
- **Informational/mechanical findings default toward `AUTO-FIX`**.
- **Post-edit gate (C4.5 inline):** Whenever RC5 applies an `AUTO-FIX` or an operator-approved `ASK` fix, re-run C4 quality gates (`lint`, `test`, `build` as applicable) before proceeding.

---

## Suppressions — DO NOT Flag

Do **not** report any of the following:
- Harmless redundancy that aids readability.
- *"Add a comment explaining why this threshold was chosen"* — thresholds change, comments rot.
- *"This assertion could be tighter"* when the assertion already covers the intended behavior.
- Consistency-only changes (e.g., wrapping a value in a conditional solely to match another constant).
- Regex edge cases on constrained inputs where the edge case cannot occur in practice.
- Tests that exercise multiple guards simultaneously.
- Empirically tuned evaluation threshold changes.
- Magic numbers whose meaning is obvious in immediate context (e.g., `* 1000` for ms, `/ 100` for `%`).
- Missing `try/catch` inside an error boundary, middleware, or supervisor that already catches the error — **you must cite the catcher** when suppressing; without citing it, that is an assumption, not a valid suppression.
- **Anything already addressed in the diff being reviewed** — read the full diff before commenting.

---

## Specialists Dispatch (Optional)

```
IF specialist sub-agent skills are installed locally:
  → Optionally dispatch read-only specialists for:
    1. Testing specialist: detect coverage gaps that CI does not catch
    2. Security specialist: deeper analysis complementing Pass 1 CRITICAL
    3. Performance specialist: bundle impact and N+1 queries in views
  → Consolidate findings into the RC5 output
ELSE:
  → List the 3 categories as reference for operator manual review
  → Do NOT block RC5 — primary review continues normally
```

---

## RC5 Output Format

When issues are found:
```
Pre-Landing Review: N issues (X critical)

**AUTO-FIXED:**
- [file:line] Problem → fix applied

**NEEDS INPUT:**
- [file:line] Problem description
  Recommended fix: suggested fix
```

When clean:
```
Pre-Landing Review: No issues found.
```

Keep output terse: one line for the problem, one line for the fix. No preamble, no summaries, and no *"looks good overall."*

---

## RC5 State & Events

1. Update `.agent/state.json`:
   ```json
   "code_review": {
     "status": "clean|issues_found",
     "critical": 0,
     "auto_fixed": 0,
     "ask_items": 0
   }
   ```
2. Append to `.agent/sessions/events.jsonl` (or `.agent/memory/events.jsonl` per project layout):
   ```json
   {
     "event": "code_review_complete",
     "critical": 0,
     "auto_fixed": 0,
     "ask_items": 0,
     "specialists_dispatched": false
   }
   ```
3. If findings recur (`>2x` in the same project) → propose a new `AP-NNN` (or amendment to an existing `AP-NNN`) to the operator.
4. Write a journal entry summarizing the review in `.agent/memory/journal/YYYY-WWW.jsonl`.
5. **Gate on `ASK` items:** If there are any `NEEDS INPUT` (`ASK`) items → **STOP and await operator decision** before proceeding to C5 (in `/devflow-code`) or R2 (in `/devflow-review`).
