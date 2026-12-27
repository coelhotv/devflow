# C5 — Post-Code Memory & Reconciliation Protocol

Load during C5 (Post-Code Protocol). Execute steps in order.

## Step 0 — Linter/Test-First, Prose-Last Filter

Mandatory BEFORE coining any `AP-NNN` or `R-NNN`:

- **a. Syntactic / AST pattern** repeatable in any file → encode an `error` rule in `eslint.config.js` with a prescriptive message (why it fails + which primitive to use). **FORBIDDEN** to create new prose for what fits in AST. If the rule replaces existing memory, mark the old entry with `status: "superseded"`, `layer: "cold"`, and `automated_by`.
- **b. Calculation bug or pure state transition** → encode a unit test or property-based test (`fast-check`) in the `core` package. **FORBIDDEN** to narrate a calculation bug as a generic `AP-NNN`.
- **c. Cross-layer / runtime / platform contracts** → only cross-layer contracts, DB/RLS, migrations, or native platform behaviors that are not statically verifiable become `AP-NNN` or `R-NNN` in steps 1 and 2.

## Step 1 — Class Search with Term Variation (`recount-memory.mjs --find-similar`)

When a new bug is found and fixed → FIRST search for an EXISTING pattern of the same CLASS, then decide increment-vs-coin:

- **a. Run class search** over the memory index:
  ```bash
  node <devflow-root>/scripts/recount-memory.mjs --find-similar "<one-line description of the bug>"
  ```
  (Project-local `scripts/recount-memory.mjs` takes precedence if present.)
  Otherwise `grep` the index for the words that name the **MECHANISM**, not the surface (search `"gate reports success without running"`, not the file name).
- **b. Vary the terms at least once.** These searches match TERMS over title/summary/keywords — they are NOT semantic. A paraphrase may miss an existing parent anti-pattern whose title uses a different synonym. **NOT MATCHING IS THEREFORE NOT PROOF OF A NEW CLASS.**
- **c. Matched? → INCREMENT:** append a dated amendment to the existing AP (what THIS instance adds to the rule) + update its index line. Do NOT coin a sibling ID.
- **d. No match after varying terms? → COIN:** create `AP-NNN` in `ANTI_PATTERNS_INDEX.md` + `anti-patterns/[cat]/AP-NNN.md`, checking the ID against the index ON DISK.

**Journal requirement:** The journal entry MUST record the TERMS used and the outcome (`matched <ID>` / `no match`). A new AP with no such line in the journal is a **GATE VIOLATION**, not an oversight: without the terms nobody can tell a real search from a claimed one — and `"searched, found nothing"` is exactly the shape of a step that never ran.

**Freshness prerequisite:** The search is only as fresh as the compiled index. If the project keeps an optional compiled memory index (see `<devflow-root>/references/optional-adapters.md`), run its freshness gate before searching (e.g., `node scripts/compile-memory-index.mjs --check`). Memory coined in THIS session is the most likely to match the next bug and is precisely what a stale index cannot see. Note that archived/superseded entries are excluded BY DESIGN.

## Step 1b — `attempts.jsonl` (Tried, Measured & Reverted Ledger)

Symmetric step to Step 1: the protocol has a path for what WORKED (`AP` / `R` / `ADR` / `CON`) and this ledger captures `"I tried it, I measured it, it did not work, I reverted it"` so the next session does not re-implement the same rejected intervention under another name.

- **a. Entry format:** One line per INTERVENTION (not per defect), containing:
  - the NUMBER measured
  - the BASELINE it was measured against
  - the CAUSE it failed
  - the SHA (or an explicit `trace` when the revert never became a commit — declaring absent provenance beats inventing it)
  - `terms` written intentionally so another session's search actually finds it
  - `verdict` (also admits `accepted`: without the denominator of accepted attempts, the rejection rate means nothing)
- **b. Tooling:** If the project ships an optional attempts ledger tool (see `<devflow-root>/references/optional-adapters.md`), use it; otherwise append directly to `.agent/memory/attempts.jsonl`.
- **c. Separate commit rule:** Write the entry in a commit **SEPARATE** from the intervention itself. An entry born in the same commit dies in that commit's `git revert` — the memory would roll back together with the code, which is exactly what this step exists to prevent.

**Declared gate boundary:** `--check` cross-references `git log` reverts and fails on any revert without an entry, so reverting by commit without registering is impossible. A revert done in the WORKING TREE before any commit leaves no trace in git — for that case this checklist step is the only mechanism.

## Step 1c — `process-friction.jsonl` (Closed Vocabulary & Falsification Rule)

Did DEVFLOW itself get in the way? Append ONE line to `.agent/memory/process-friction.jsonl`. Sibling of Steps 1 and 1b: Step 1 records what the CODE taught, Step 1b what a REVERTED attempt taught, Step 1c what THIS PROCESS taught.

Append a line when:
- a gate could not be satisfied as written
- the model had no slot for an artifact the work needed
- you invented a convention the skill does not provide
- two skill files disagreed
- an instruction described a reality that had changed

Schema:

```json
{"ts":"<ISO>","skill":"devflow-code","section":"<C1.5 | RC5 Pass 0 | S4 | ...>",
 "kind":"unsatisfiable|no-slot|reinvented|contradiction|stale",
 "what":"<what the instruction says vs what the work needed — one line>",
 "workaround":"<what you did INSTEAD; this field is the payload>",
 "spec":"<NNN or task ref>","promoted":null}
```

Rules:
- `kind` is a **CLOSED vocabulary** on purpose: free text cannot be counted, and counting is the whole point — the mutation bar is `"3+ independent observations from >= 2 distinct specs"`.
- **The `workaround` is the value, not the complaint.** A fix invented and left inside a spec directory is never counted elsewhere; this line exports the fix.
- This step is **SELF-CONTAINED**: one line, no knowledge of `DEVFLOW-META.md` required, and do NOT open it. Observing is C5; APPLYING a mutation stays behind the operator's command and human approval (`R-065`).
- A session that hit no friction writes nothing — silence is the expected default, and a line invented to look diligent poisons the count.

**Falsification clause:** If after 10 coding sessions this ledger holds fewer than 3 lines, the step is NOT working — REMOVE it, do not enforce it harder. Friction with a process is constant; an empty ledger means detection does not fit the flow.

## Step 4b — Artifact Truth Reconciliation (Tier 1+)

What the implementation DISPROVED gets fixed where it is USED, in THIS commit. Implementation is the only thing that can refute a planning artifact; when it does, the artifact becomes a trap for whoever reads it next.

An appendix of corrections with the body left contradicting it is NOT this step. It forces the next reader to hold two versions and pick, and a `"the appendix wins"` note is a patch, not a design. The body is the canonical doc — fix it:

- **a. Rewrite the premise AT ITS POINT OF USE:** the FR/SC/PO in `spec.md`, the section in `plan.md`, the row in the Target Files table, the task in `tasks.md`. A requirement that became unachievable is REWRITTEN to promise what IS achievable, or marked blocked on a NAMED decision. It is never left asserting the impossible.
- **b. Annotate the artifact that asserted it IN PLACE with the date** — including any **ceremony finding**. Ceremony sections are append-only by design, so a refuted finding stays wrong forever unless the correction sits next to it. The dangerous case is the finding whose CONCLUSION was right and MECHANISM wrong: verifying the conclusion CONFIRMS it, so nobody re-derives the mechanism, and the fix lands on the wrong line.
- **c. Keep a short record-of-corrections section:** `what was wrong or missing · how it was verified · where the correction now lives`. Its header must state it is **HISTORY**, not the source of truth.
- **d. Re-validate `checklists/requirements.md`:** UN-CHECK every item that stopped being true and name why. An all-green checklist over a requirement that became unachievable asserts a review that did not happen — a stale `✅` outranks an open box in how much damage it does.

A slice that refuted nothing writes nothing here. Silence is valid; a stale `✅` is not.

## Step 7b — Session Handoff (Full Schema & Hard Rules)

What the NEXT session needs to know, placed where it reads without the operator asking. Journal (Step 7) is read only by distill and `attempts.jsonl` (Step 1b) only by C5 search: neither reaches the next session automatically. `state.json` does (Bootstrap, step 1).

Write into `state.json` in the same write as Step 8, under `session.handoff` — **OVERWRITES** the previous session's handoff:

```json
{"written_at":"<ISO>","spec":"<NNN or null>",
 "next_step":"<the concrete next action, one line>",
 "failed":[{"what":"<approach>","reason":"<EXACT reason: message, output, file:line>",
            "attempt":"<id/terms in attempts.jsonl, or null>"}],
 "worked":[{"what":"...","evidence":"<command+output or file:line from THIS session>"}],
 "not_tried":["<idea or item without evidence>"]}
```

**Hard rules:**
- **`reason` must be the literal error or output.** `"didn't work"`, `"had an issue"`, `"failed"` without the exact why is FORBIDDEN: without the exact reason the next session tries again.
- **DEMOTION:** An item goes in `worked` ONLY with evidence pasted in THIS session. Without evidence, it goes to `not_tried`, even if you `"are sure"`. This applies to items inherited from the previous handoff: evidence from another session does not count as evidence from this session.
- **Reverted intervention failures:** First register in `attempts.jsonl` (Step 1b) and point to it in `attempt`. Durable history stays in the ledger; the handoff can be overwritten without losing anything. Journal and `attempts.jsonl` remain **APPEND-ONLY**.
- **Nothing failed?** `failed: []`. An empty list is a valid result. Do not invent a failure.

**Fallback without `state.json`** (repo with partial `.agent/`, such as devflow itself): write the same content in the `"Exact next step"` section of the spec. Without a spec, write it at the end of the final response.
