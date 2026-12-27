# C1 — Pre-Code Preflight Reference

Load before writing code in Coding mode (`C1`). All checks below are mandatory unless explicitly marked conditional.

## 1. Branch Sync Ritual

Run before creating a new branch OR spawning a sub-agent that touches files in shared packages (`packages/*`, `apps/*/src/features/*`):

1. `git fetch origin`
2. `git status` — confirm the current branch is up to date with `origin`
3. IF the base branch (`main`/`develop`) drifted from local → `git pull` (or `git reset --hard origin/<base>` when local has no committed work)
4. ONLY THEN create the new feature branch or spawn the sub-agent

**Rationale:** An outdated local branch causes sub-agents to "port" files that already exist in `origin`, generating duplicates that explode at `git push` (lint clash, merge conflict). Cost: 15+ min reset hard per incident.

## 2. Review Cards Quick-Ref (`select-rules.mjs`)

Prerequisites: `RULES_INDEX.md`, `ANTI_PATTERNS_INDEX.md`, and `CONTRACTS_INDEX.md` loaded; path aliases confirmed (`vite.config.js` / `tsconfig.json` / equivalent); target file exists with single match (`find src -name "*TargetFile*"`, count == 1).

After resolving Target Files below, when `select-rules.mjs` is available, run:

```bash
node <devflow-root>/scripts/select-rules.mjs --paths <target_files...> --format card --limit 15
```

(Project-local `scripts/select-rules.mjs` takes precedence if present.)

Use the compact `when | inv | bad -> fix` cards (~4–5 KB) as your active do/don't checklist during coding rounds instead of scanning full indexes; fall back to `RULES_INDEX.md` / `ANTI_PATTERNS_INDEX.md` when absent.

## 3. Release / Versioning Checklist (When Applicable)

For code-changing work, extract and record before implementation:

- affected platform(s): Web/PWA, Mobile, Shared/Core, Backend/Infra
- SemVer impact: `patch`, `minor`, `major`, or `no-user-impact`
- version source(s) to update, if any
- `CHANGELOG.md` `[Unreleased]` target section
- store-note relevance for mobile changes

## 4. Resolved Runners (`test` / `lint` / `typecheck` / `build`)

Resolve `test` / `lint` / `typecheck` / `build` BEFORE any gate or `po.proof:`, in this order of precedence, stopping at the first source that answers:

1. `state.json` (`.knowledge`) — commands already resolved in a previous session
2. Project manifest — `package.json:scripts` | `Cargo.toml` | `pyproject.toml` | `Makefile` | `go.mod`
3. ASK the operator. Do not guess.

Rules:
- RECORD the 4 resolved commands in the transcript, citing the source of each (e.g., `test: bun test — package.json:scripts.test`).
- Unresolved command = `NONE (absent)`, and any PO depending on it closes `[!] unavailable`, never `[x]`.
- FORBIDDEN to write in `po.proof:` (at C1, S4, or C4) any command that did not come from this resolution.
- In a monorepo, resolve PER TARGET WORKSPACE — never assume the root runner applies (e.g., Jest vs Vitest; NEVER mix `vi.fn()`/`jest.fn()` or vitest/jest imports across workspaces).

## 5. Spec Reading & Extraction

Verify a spec exists in `plans/` for this task (or was created in P3) — AND read it COMPLETELY from start to finish before proceeding (do NOT skim). Extract and record:

- **Deliverables (core + peripheral):** List every file to create or modify, including schemas, migrations, contracts, test files, config changes, and documentation updates. Peripheral items (new `CON-NNN` contracts, DB migrations, feature flags, route registrations) are as mandatory as core features — do not omit them.
- **Acceptance Criteria / DoD:** Copy every DoD item and acceptance criterion verbatim into a checklist. Each criterion must be verified at C4 before proceeding to C5. If a criterion is untestable, flag `[DEVFLOW: UNVERIFIABLE CRITERION]` and ask the human how to verify it before proceeding.
- **Risk Flags:** Note contracts to create/update, ADRs required, migrations needed.

A spec read that misses any section is incomplete. Re-read until all sections are accounted for. Only proceed to C2 when full extraction is done.

## 6. Target Files Completeness Check (Write Path + Read Path)

When `plan.md` has a Target Files table, before accepting the list as complete, validate BOTH paths for every new/changed field:

- **Write Path** (typically in Target Files): entity generator, repository, migration SQL — usually present in `plan.md`.
- **Read Path** (frequently missing from Target Files — source of silent bugs):
  1. Validation schema (Zod / Pydantic / equivalent) — `safeParse()` strips unknown fields silently; a field absent from the schema is never persisted.
  2. All service `.select()` / query calls that fetch the entity — grep the table/entity across the codebase; a select without the field is always `undefined` downstream, causing derived logic to produce wrong results.
  3. Detail/edit screens — field saved but not displayed creates confusing UX.
  4. Migration SQL — field absent in DB causes insert/update to silently fail.

IF any read-path file is absent from `plan.md` Target Files → ADD it before proceeding. Do NOT assume the plan is complete because the write-path looks correct. Lint and tests will NOT catch this class of error.

**Rationale:** Write-path-complete specs routinely miss read-path schemas and selects, causing silent bugs that lint and unit tests do not catch.

## 7. Mandatory Canonical Path Verification

For EVERY file listed in deliverables:

1. **Step 1:** Run `find . -name "*FileName*" -type f` to locate the actual file on disk.
2. **Step 2:** If the spec names a function/enum/class, grep for its definition:
   ```bash
   grep -rn "function targetFn\|const targetEnum\|class TargetClass" .
   ```
3. **Step 3:** Distinguish DEFINITION from CALLER:
   - The file that DEFINES a symbol is the correct target.
   - The file that IMPORTS and CALLS it is NOT the target.
   - Verifying the caller does NOT count as verifying the definition.
   - If the spec says "update X in file A" but grep shows X is defined in file B → file B is the correct target. Document the discrepancy before proceeding.
4. **Step 4:** Record the canonical path for each deliverable BEFORE writing any code. A deliverable with an unverified path is BLOCKED — do not proceed.

**Rationale:** Specs written by humans frequently name the wrong file (caller vs. definition). Automated quality gates (lint, tests) will NOT detect this error because the code compiles correctly — the missing change simply silences output. Path verification is the only reliable method to catch this class of error.

## 8. Legacy Spec — Lazy PO Backfill (Pre-v2.1 Specs Without `po` Blocks)

- Do NOT proactively rewrite the whole spec. Migration is opportunistic, not big-bang (strangler fig — the same incremental principle RC3 prescribes for code).
- **Tier 0 legacy spec:** never backfill.
- **Tier 1+ legacy spec:** for ONLY the AC(s) this session's task actually touches, generate a `po` block before C2. ACs outside this task's scope stay as-is (leave them marked `legacy — no PO`; do not derive proofs for ACs nobody will re-execute now).

**Rationale:** A proof is worth writing only if it will be PAID at this session's C4. Token cost (the bottleneck) is spent on live work, not dead history.
