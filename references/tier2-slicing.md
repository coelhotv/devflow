# Tier 2 Slicing Protocol

> Loaded on demand when planning or implementing a **Tier 2** epic.

## Default: ONE Slice

A Tier 2 classification measures **risk** (DB migration, breaking contract, cross-platform change, security/RLS), not size. Risk does not shrink by splitting into multiple PRs. Every extra slice carries recurring cost for the operator: a fresh session reloading context (quota cost), its own C1.5 reality check, release checks, RC5/RC6 review, device smoke, follow-ups, and merge management.

**Split ONLY with a written reason in the slice table**, choosing one of:

1. **Deploy order the PR cannot express** — something must be live in production before the next part can be written or tested.
2. **Review size** — the diff would exceed what one review reads carefully (~800 changed lines of non-generated code, as a guide).
3. **Independent rollback / risk isolation requested by the operator** — e.g., an irreversible data operation watched separately.
4. **Distinct release channels** — e.g., native store build vs. web/OTA release that cannot share a PR.

"Unrelated defects", "reads cleaner", or "smaller PRs are best practice" are **not** valid split reasons. If one smoke session can exercise all of it, keep it as one slice.

A **single slice may ship as 2 PRs** when the only reason is deploy order inside the same work (migration merged first, code right after) — same analysis, same POs, same smoke; list both in the `PR #` column.

## Structure

- Keep the entire epic in **ONE numbered directory**: `plans/specs/NNN-feature-name/`. Never split an epic into sibling `NNN` sub-specs.
- **`spec.md` is the umbrella:** epic-level Success Criteria, cross-cutting decisions, and a **slice table** (the authority on order). Each row declares:
  - `scope` (FR + task ranges)
  - `tier` (per-slice floor, never above the epic's tier)
  - `depends on`
  - `POs owned`
  - `PR #` (once merged)
- **Per-slice PO ownership:** each `po` block declares `slice: A`. A slice's C4 and RC5 Pass 0 gate on **its** POs only. Evidence is pasted directly inside the `po` block (durable, git-versioned).
- **Per-slice `analysis-<slice>.md`:** written at that slice's C1.5 against that slice's target files. A root `analysis.md` created during Planning is a **non-authoritative skeleton** and must say so in its header; later slices must re-verify against the live repo instead of inheriting a stale `PASS`.
- **Flat is the default.** Nested `slice-N-name/` subdirectories are an escape hatch reserved for epics so large they stop fitting in one spec (e.g., whole-stack migration).
- **Spin-off is legitimate discovery.** When implementing a slice uncovers separable scope, open a new `NNN` spec and link to it instead of inflating the current epic.
