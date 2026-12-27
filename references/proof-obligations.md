# Proof Obligations (PO) — Full Specification

> Loaded on demand when writing specs (S4), closing POs (C4), or auditing them (RC5 Pass 0).

## Purpose

A Proof Obligation bridges an acceptance criterion (desired *state*) to evidence demonstrated *in the transcript* (the *proof*). It moves completion checking from subjective judgment ("is this good enough?") to mechanical demonstration ("run X, paste output matching Y").

**Hard rule (Tier 1+):** An acceptance criterion without a `po` block is invalid. Tier 0 may use informal proof or omit it.

## Canonical Syntax

````markdown
```po PO-1
slice:  <slice id>                           # sliced Tier 2 epics only; omit when unsliced
ac:     <acceptance criterion in one line>
proof:  <exact command> | MANUAL — <action>
expect: <positive signal observable in output>
guard:  <anti-regression check at tier level>
status: [ ] open
```
````

Fixed fields, fixed order. A missing required field = invalid block = gate failure.

## Field Reference

| Field | Required | Meaning |
|---|---|---|
| `slice` | sliced T2 | Owning slice ID. C4 and RC5 Pass 0 gate only on the current slice's POs. |
| `ac` | always | One-line acceptance criterion. |
| `proof` | T1+ | Exact runnable command (resolved in C1 — never guessed) or `MANUAL — <observable action>`. |
| `expect` | T1+ | Positive signal that must appear in the command/action output. |
| `guard` | T1+ | Anti-regression check. Rigor is set once by the Work Tiers table (T1: changed + sibling tests; T2: relevant suite + contracts + reversible migration + audit trail). C1.5 may raise it, never lower it. |
| `status` | always | `[ ] open` → `[x] done` (only after evidence is pasted) or `[!] unavailable — <reason>`. |

## Extended Fields

| Field | Required | Meaning |
|---|---|---|
| `audit` | T2 regulated | `<action> → who / what / when / why / evidence captured` (privacy/compliance work). |
| `evidence` | T2 regulated | Where the audit line appears in the proof output. |
| `boundary` | T2 | What must **not** be done to satisfy this AC (e.g., "do not weaken schema", "do not mock the path under test"). |
| `evidence_class` | T1+ (at closing) | Strength of the proof **obtained**: `reconciliation` (compared against independent baseline/artifact) · `execution` (command run, output pasted) · `static-read` (file read, line cited; nothing executed) · `inference` (deduced; nothing read or run). |
| `uncertainty` | optional | What you do **not** know and did not fabricate. Empty means "nothing to declare", never "verified everything". |
| `red` | optional (T1+) | For test proofs: the expected failing output pasted **before** implementation (must fail on assertion or missing symbol, not syntax/import error). |

## Status Rules

- **`[x] done`**: flipped only after concrete output matching `expect:` is pasted into the transcript and `guard:` passed.
- **`[!] unavailable — <reason>`**: use when a check genuinely could not run (missing resource, no device/access, blocked by another slice). Never counts as `[x]` in Success Criteria tallies. RC5 Pass 0 reports it as a **disarmed gate**. Distillation tracks `[!]` alongside `po_unstable` as a tiering signal.
- **`MANUAL — <action>`**: triggers downstream double-check — C4 still requires pasted concrete evidence (screenshot, curl output, log), and RC5 Pass 0 scrutinizes it closely.
