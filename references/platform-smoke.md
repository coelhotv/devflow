# C4 — Platform Smoke & File-by-File DoD Reference

Load during C4 (Quality Gates) when verifying device/platform smoke readiness and deliverable Definition of Done.

## 1. Device-Matrix Batch Smoke

When the slice includes a Multi-Entry Path Matrix (`1h` in C1.5):

- The smoke script IS the path matrix; run the ENTIRE matrix on a single build before fixing anything.
- Record each finding immediately in `analysis-<slice>.md` under `## Plan Corrections`.
- Ship fixes as a BATCH — one PR, one new build, then re-run the entire matrix.
- The operator may hold the PR until the matrix closes.
- Fixing-and-building per single finding is the anti-pattern to avoid.

## 2. Mechanical Pre-Flight Before `awaiting_smoke`

Before parking any session in `awaiting_smoke` for the human operator:

1. **Manifest / env sanity in worktree:** run the config/env validation command for the touched platform and confirm all required public variables are populated.
2. **Compilation of touched platform:** web/backend/native build of the modified platform exits `0`.
3. **Lean operator script:** explicitly separate what has ALREADY been proven by test/build from what requires human product/UX judgment (with the exact account/data state required).

## 3. File-by-File DoD Verification

DoD verification is MANDATORY and INDEPENDENT from lint/tests.
"Tests pass and lint is clean" does NOT mean DoD is complete. Both conditions must be satisfied independently. Lint passing with a missing implementation is still a failed DoD.

For EACH file listed in spec deliverables:

1. Open the file with the Read tool (not grep, not memory, not assumption).
2. Locate the specific function, schema, enum, switch-case, or class from the spec.
3. Confirm the change is present at the **DEFINITION** file (see C1 canonical path verification). Confirming the caller is NOT sufficient.
4. Cite the exact line number and code excerpt that satisfies the criterion.
   Example: `"targetEnum at line 12 now includes 'new_value' ✓"`
5. If the change is NOT present: **HALT**. Do not proceed to C5. Implement the missing change, re-run quality gates, then re-verify.

**Why File-by-File Matters:** Silent failure patterns (`try/catch` returning `{success:false}`, enum rejection, missing case in `switch`) will NOT surface in lint or unit tests when mocks are used. The only way to confirm a change was made is to read the file and see it. `"I checked the file and it looked OK"` is not verification — cite the line.
