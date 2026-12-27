# DEVFLOW — Autonomous Software Development Agent

> **The filesystem is the orchestrator.**
>
> **Status: v3.9.1 — Review Cards (R/AP/CON/ADR) via local Ollama, public-repo security, polyglot RC6 (v3.8.0), executive summary & test-quality audit, two-door skill evolution, cold second opinion, Proof Obligations, spec-first workflow, Markdown memory.**

DEVFLOW is a skill for autonomous AI agents working on long-term software projects. It provides persistent memory, goal alignment, numbered feature specs, durable task plans, contract-aware coding, and continuous learning without requiring a central orchestrator.

Each session reads project state from files, acts, and records outcomes back to disk. The next session finds a richer codebase and richer knowledge base.

**Canonical skill file:** `SKILL.md` is the source of truth. `DEVFLOW.md` is a symlink to `SKILL.md` for compatibility with existing project setups.

---

## Core Concepts

| Concept | What it means |
|---------|--------------|
| **Assess → Execute → Record** | Every session follows this loop. Record is mandatory; a session that skips it consumed knowledge without contributing. |
| **Spec-first delivery** | New feature work can start with `/devflow-spec`, producing `plans/specs/NNN-feature-name/spec.md` before technical planning. |
| **Goal-shaped / Proof Obligations** | Every acceptance criterion (Tier 1+) carries a `po` block making it verifiable-by-transcript (`proof`/`expect`/`guard`). C4 closes each PO by pasting evidence; RC5 audits demonstrated-vs-affirmed. Stops weak/cheap models from declaring "done" prematurely. Provider-agnostic distillation of the `/goal` concept. |
| **Index-first memory** | Rules, ADRs, contracts, anti-patterns, and knowledge are stored as Markdown by category. Index files provide fast lookup; detail files load on demand. |
| **Constitution-aware bootstrap** | If `.agent/constitution.md` exists, DEVFLOW loads it before memory indexes and treats conflicts as critical. |
| **Filesystem as orchestrator** | Agents coordinate through `.agent/`, `plans/specs/`, events, journal entries, locks, and durable task files. |
| **Contract gateway** | Breaking an interface contract requires an accepted ADR before proceeding. Hard gate, not suggestion. |
| **Artifact coverage analysis** | Coding mode runs C1.5 to check `spec.md > plan.md > tasks.md > contracts` before implementation. |
| **Meta-evolution** | The agent may propose behavior changes, but human approval is required before applying them. |

---

## Quick Start

### New project

```bash
bash /path/to/devflow/scripts/setup.sh ./my-project "my-project" "react,typescript,supabase" [--with-git-hook] [--public|--private] [--private-vault <path>]
```

This creates a `.agent/` structure with Markdown memory indexes, detail folders, state, genes, and sessions. Since v3.0 (spec 002) the setup:

- is **idempotent**: re-running it on an existing `.agent/` never overwrites a file, it only creates what is missing and says what it skipped;
- creates both ledgers empty (`.agent/memory/process-friction.jsonl`, `.agent/memory/attempts.jsonl`). A ledger is **active from the commit that added it** (derived from `git log`), so commit `.agent/` right after setup, or no pilot clock starts;
- creates or completes `.gitignore` with the DEVFLOW entries (see *Versioned* below), line by line, without duplicating;
- `--with-git-hook` installs `mode-gate.sh` as a local git hook (optional);
- `--public` / `--private-vault <path>` (or auto-detected `PUBLIC` repo via `gh`): ignores `.agent` and `plans` without trailing slash (covering directories and symlinks), warns if files are already tracked (`git ls-files`), and with `--private-vault <path>` creates idempotent symlinks to an external private vault (refusing existing real dirs or vaults inside the project).

### Existing project

See [templates/README.md](templates/README.md) for onboarding rules, ADRs, contracts, anti-patterns, and knowledge.

For spec-first work, create or use:

```text
plans/specs/NNN-feature-name/
```

---

## Invocation

DEVFLOW is dispatched via 8 operator-invoked skills:

```text
/devflow                                          # Bootstrap, HARD STOP, memory, POs, locking
/devflow-ideation "describe vague premise"        # Ideation (I0–I5)
/devflow-spec "describe user-facing need"         # Specifying (S0–S6)
/devflow-ceremony <ceo|design|eng|devex|sec|auto> # Ceremony refinement (RC1–RC4, RC-SEC, RC-AUTO)
/devflow-plan "design implementation for spec"    # Planning (P0–P4)
/devflow-code "implement current slice"           # Coding (C0–C5) + inline C4.5 pre-push RC5
/devflow-review "PR #42"                          # Reviewing (R0–R5, RC5/RC6 cold review)
/devflow-distill                                  # Distillation (D0–D6)
```

Mode control is strict:

- Bootstrap -> STOP
- Ideation (I3) -> STOP
- Specifying (S6) -> STOP
- Ceremony (RC1–RC4) -> STOP
- Planning (P4) -> STOP
- Coding (C2 & C5) -> STOP
- Reviewing R1+RC5 (ASK) -> STOP
- Reviewing RC6 -> STOP
- Reviewing (R5) -> STOP
- Distillation (D5) -> STOP

If your project uses `/deliver-sprint`, DEVFLOW wraps it:

- **Before** `/deliver-sprint`: DEVFLOW Bootstrap + C1/C1.5 + C2 Contract Gateway
- **During** `/deliver-sprint`: DEVFLOW rules/AP/contract constraints
- **After** `/deliver-sprint`: DEVFLOW C5 Post-Code Record

If your project uses `/check-review`, run it first, then sync findings with DEVFLOW:

- `/check-review` -> technical code review
- `/devflow-review` -> memory sync, rule lifecycle, new AP proposals

---

## Repository Structure

```text
devflow/
  SKILL.md                         ← canonical skill definition (core /devflow)
  DEVFLOW.md                       ← symlink to SKILL.md
  README.md                        ← this file
  CHANGELOG.md                     ← release history
  LICENSE                          ← MIT license
  DEVFLOW-META.md                  ← meta-evolution protocol

  agents/
    openai.yaml                    ← OpenAI/Codex agent manifest

  references/
    DEVFLOW-REFERENCE.md           ← file map, locking protocol, response format, genes, state machine
    tier2-slicing.md               ← Tier 2 slicing & umbrella spec protocol
    proof-obligations.md           ← full PO grammar, evidence_class, [!] & regulated fields
    c1-preflight.md                ← C1 pre-code checks (branch sync, write/read path, runners)
    c15-reality-check.md           ← C1.5 Tier 2 reality check & failure-mode catalog
    platform-smoke.md              ← device-matrix smoke, pre-flight, file-by-file DoD
    c5-memory-protocol.md          ← C5 memory recording, friction ledger, reconciliation, handoff
    rc5-checklist.md               ← shared RC5 checklist (devflow-code C4.5 & devflow-review R1)
    rc6-protocol.md                ← RC6 independent AI review protocol & polyglot globs
    optional-adapters.md           ← built-in generic scripts vs. optional project-local adapters
    review-cards.md                ← Review Cards contract, Ollama setup & D5.5 sync
    public-repo-security-ops.md    ← public-repo RC6/reflect-gate security ops
    combined-workflow-guide.md     ← combined DEVFLOW + wrapper workflow guide
    lang-cards/                    ← polyglot language review cards

  plans/
    EXEC_SPEC_DEVFLOW_UPGRADE_PLAN.md
    *.md / specs/                  ← upgrade plans and numbered specs

  fixtures/                        ← corpus and evaluation fixtures

  templates/
    README.md
    state.json
    genes.json
    schema-reference.md
    examples/
      RULE_TEMPLATE.md
      ADR_TEMPLATE.md
      ANTI_PATTERN_TEMPLATE.md
      CONTRACT_TEMPLATE.md
      KNOWLEDGE_TEMPLATE.md

  skills/                          ← 7 operator-invoked mode skills complementing root SKILL.md (8 total)
    devflow-ideation/
    devflow-spec/
    devflow-ceremony/
    devflow-plan/
    devflow-code/
    devflow-review/
    devflow-distill/               (install: scripts/install-skills.sh)

  scripts/
    setup.sh                       ← consumer-project installer (idempotent, v3.0)
    install-skills.sh              ← installs root SKILL.md and the 7 mode skills
    ai-review.sh                   ← RC6 independent review (agy/claude, chunked)
    second-opinion.sh              ← cold second opinion on spec/plan/analysis
    rank_chunks.py                 ← risk-based chunk ranking for adaptive effort
    rc6_graph_context.py           ← B1 graph packing, B2 callees, B3 line nums, B4 CON/ADR
    review-cards.mjs               ← Review Cards lifecycle via local Ollama (R/AP/CON/ADR)
    eval-rc6-corpus.py             ← offline C7 corpus evaluator
    skill-comply.sh                ← measures whether a skill step is followed
    mode-gate.sh / reflect-gate.sh ← mechanical gates (no LLM)
    reflect-test.sh                ← reflection gate test harness
    lib/engine-core.sh             ← shared engine layer (@core, versioned contract)

  tests/                           ← offline suites (fake agy/claude, no LLM calls)
```

---

## Project Structure (v3.0)

Each project using DEVFLOW gets a `.agent/` folder:

```text
.agent/
  DEVFLOW.md                       ← symlink to shared skill, where used
  state.json                       ← session state
  constitution.md                  ← optional project principles and constraints

  memory/
    RULES_INDEX.md
    ANTI_PATTERNS_INDEX.md
    DECISIONS_INDEX.md
    CONTRACTS_INDEX.md
    KNOWLEDGE_INDEX.md
    review_cards.json              ← optional Review Cards sidecar (R/AP/CON/ADR; see references/review-cards.md)
    rules/<category>/R-NNN.md
    anti-patterns/<category>/AP-NNN.md
    decisions/<category>/ADR-NNN.md
    contracts/<category>/CON-NNN.md
    knowledge/<category>/K-NNN.md
    journal/YYYY-WWW.jsonl
    journal/archive/
    process-friction.jsonl         ← C5/1c: where the process got in the way (drives skill mutations)
    attempts.jsonl                 ← C5/1b: interventions tried, measured and reverted

  evolution/
    genes.json
    evolution_log.jsonl

  sessions/
    .lock                          ← optimistic write lock, not versioned
    events.jsonl                   ← append-only session events, not versioned
```

Spec-first feature work lives outside `.agent/`:

```text
plans/
  specs/
    NNN-feature-name/
      spec.md                      ← WHAT/WHY, user stories, FRs, SCs
      plan.md                      ← technical plan and clarifications
      tasks.md                     ← durable task list mirrored into TodoWrite
      analysis-<slice>.md          ← C1.5 artifact coverage analysis (root analysis.md is a Planning skeleton)
      checklists/
        requirements.md            ← requirements quality checklist
      contracts/
        *.md                       ← feature-local contracts, if needed
```

**Versioned:** `.agent/memory/` (indexes, detail files, journal and both ledgers), `.agent/constitution.md`, `plans/specs/`.

**Not versioned** (the setup's `.gitignore`): `.agent/state.json` (local session state, including `session.handoff`), `.agent/sessions/`, `.agent/evolution/`.

---

## Independent Review Scripts (RC6 / second opinion)

`scripts/ai-review.sh` (RC6) and `scripts/second-opinion.sh` send the diff or artifact to an external engine in a **fresh process** (`agy -p` primary, `claude -p` fallback), with no tools and an egress guard for PII-shaped lines. Both share `scripts/lib/engine-core.sh`, whose version is a contract (`ENGINE_CORE_EXPECTED`); a mismatched core fails loudly.

Since `@core` 1.2.0 (spec 003, after dosiq#835 reported full coverage while 3 of 4 chunks had died on a 503):

- **Coverage is what was reviewed, not what was planned.** `coverage.chunks_reviewed` counts chunks reviewed by every active pass; `per_pass.{A,B}` and `independent_reviewers.{min,max}` say how many reviewers each chunk actually had.
- **Transient engine errors are retried, others are not.** Errors are classified `transient | timeout | quota | fatal` from each attempt's error text (including a failure envelope returned with exit 0). Only `transient` is retried (backoff, then a fallback model, then one re-queue at the end), all under one time budget per run.
- **Turn-1 truncation guard & Pass B hardening (`@core` 1.3.0):** `unwrap_structured` logs `thinking=` / `turns=` and flags Turn-1 `agy` context saturation (`~79.6K` tokens) without false-positiving on multi-turn `high` effort (`cache_read` check when `num_turns >= 2`), marking `coverage.truncated_chunks` + `partial: true`. `ai-review.sh` places `DIFF` before `FULL FILES`, defaults `RC6_MAX_CHUNKS=8`, escalates Pass B `agy` fallback to `gemini-4-neon-high` (`10m`), and exposes `coverage.selector` / `selector=FAILED` on selector errors or fail-safe degradation.
- **Per-chunk context & graph assembly (`A1/A2/A5`, `B1–B4`):** `select-rules.mjs` and `DETAIL_FILES` run per chunk (`RC6_CHUNK_SCOPE=1`, `--related-paths`, `--format card`), `rc6_graph_context.py` packs coupled files by import graph (`B1`), slices unchanged external callees (`B2`), annotates `RIGHT`-side diff line numbers (`B3`), and injects touched `CON-NNN`/`ADR-NNN` entries (`B4`), all bounded under `RC6_CTX_TOTAL_MAX` (`150 KB`).
- **Adaptive effort, symmetric quota fallback & standardized language (`C2`, `RC6_ENGINE_AGY=0`, `RC6_LANG`):** `rank_chunks.py` routes `HOT` chunks to `gemini-4-neon-high` (`10m`) and `COLD` Pass B fallback chunks to `neon-medium`. `RC6_ENGINE_AGY=0` runs Pass A (Tier 1 & 2) on `claude` (`RC6_CLAUDE_MODEL`, default `sonnet`). `RC6_LANG` (default `en`) standardizes output prose while keeping JSON keys, `severity`, `file`, and `snippet` verbatim.
- **Deterministic reflection & cold second opinion (`C4`, `C6`):** `reflect-gate.sh` adds diff-backed `comment_only` refutation (preserving prompt-injection exceptions), non-refuting `rule_id_warning`, and `corroborated_by_tool` (`tsc`/`eslint`). `second-opinion.sh` adds bounded `CLAUDE.md` + cited `CON/ADR` grounding (`<=150 KB`), `--tier2` (`gemini-4-neon-high`, `10m`), `"truncated"` telemetry, and `RC6_LANG`.
- **Product-executive summary, test-quality audit & tie-breaker (`v3.5.0`):** `ai-review.sh` adds optional `executive_summary` (`user_impact`, `product_risk`, `verdict`, `manual_qa`, Pass B precedence) rendered at the top of the PR, Extension #9 (`Test Quality Audit` comparing prod + test diffs together), mechanical `test_coverage_alert` (0 LLM when critical paths change without tests), and optional `RC6_SPEC_FILE` (Pass B only, `<=3000B`). `devflow-code` enforces verifiable-proof tie-breaking before dismissing `CRITICAL`/`HIGH` findings.
- **Public-repo security (`spec 004`):** `ai-review.sh --post` queries repo visibility (`gh api repos/:owner/:repo --jq .visibility`) and enters *fail-closed* **`receipt`** mode on `PUBLIC` or unknown visibility (posting only coverage + `Introduced` counts, zero inline comments and zero LLM prose), saving the full append-only report in `.agent/reviews/pr-<N>.md` (or `$TMPDIR/rc6-reports/` `0700`/`0600` when `.agent` is not isolated). `reflect-gate.sh` uses `limit=0`, static `.env.local` parsing, `curl -K` (`0600`) + `--max-redirs 0`, and never persists raw HTTP bodies; `PR` is strictly numeric and `/tmp` artifacts use atomic `0600` anti-symlink writes. See [references/public-repo-security-ops.md](references/public-repo-security-ops.md).
- **Review Cards (`v3.9.1`):** `scripts/review-cards.mjs` distills all 4 normative classes (`R`/`AP <= 450 B`, `ADR <= 650 B`, `CON <= 1200 B`) into `.agent/memory/review_cards.json` using local Ollama (`gemma4:12b-mlx`, `$0` OAuth quota) with deterministic validation, anti-churn source hashes, atomic `0600` anti-symlink writes, `--apply-json` fallback (delta `<= 5`), *fail-open* consumption in `B4`/`C6`/`select-rules.mjs --format card`, and incremental `D5.5` sync in `devflow-distill`. See [references/review-cards.md](references/review-cards.md).
- **The last stderr line is the verdict:** `[rc6] VERDICT coverage=partial A=1/4 B=4/4 reviewers_min=1 …`, matching the JSON (appending `truncated=<N>` and `selector=FAILED` when triggered). `partial` is recorded in the PR, not a reason to run RC6 again. A JSONL status feed (`[rc6] status: <path>`) lets a background caller follow progress.

| Env var | Default | Effect |
|---|---|---|
| `RC6_AGY_MODEL` | `gemini-4-neon-medium` | Primary `agy` model (Pass A and standalone scripts). |
| `RC6_AGY_PASSB_MODEL` | `gemini-4-neon-high` | `agy` model for Pass B fallback; empty reuses `RC6_AGY_MODEL`. |
| `RC6_AGY_PASSB_TIMEOUT` | `${RC6_AGY_TIMEOUT:-10m}` | Per-chunk `--print-timeout` during Pass B `agy` fallback. |
| `RC6_MAX_CHUNKS` | `8` | Maximum chunks sent per pass before risk ranking drops excess chunks. |
| `RC6_CTX_BUDGET` | `150000` | Byte budget for full-file attachments per prompt. |
| `RC6_CTX_TOTAL_MAX` | `150000` | Total per-chunk context byte ceiling (triggers auto pack-filtering above threshold). |
| `RC6_POLYGLOT` | `1` | `1` enables polyglot code globs (`.sql`, `.sh`, `.py`, `.swift`, `.kt`, `.kts`, workflows); `0` limits to JS/TS. |
| `RC6_AGY_TRUNC_TOKENS` | `78000` | Turn-1 `agy` truncation warning threshold (`<=0` disables). |
| `RC6_RETRIES` | `2` | Extra attempts per call. `0` also disables the second round (pre-003 behavior). |
| `RC6_BACKOFF` | `30 90` | Seconds before extra attempt N (last value repeats); `RC6_JITTER=1` adds up to +⅓. |
| `RC6_RETRY_BUDGET` | `300` | Extra seconds allowed per run (waits + extra attempts + second round). |
| `RC6_BREAKER` | `3` | Consecutive transient failures that stop immediate retries. |
| `RC6_AGY_MODEL_FALLBACK` | `gemini-4-hydrogen-medium` | Fallback model for agy; empty disables. Never used by the A/B measurement. |
| `RC6_STATUS_FILE` | `$TMPDIR/rc6-status-<pid>.jsonl` | Where status events go. |
| `RC6_ENGINE_CLAUDE` | `1` | `0` keeps RC6 off claude (quota guard). |
| `RC6_ENGINE_AGY` | `1` | `0` disables `agy` and runs Pass A (Tier 1 & 2) on `claude` (quota guard). |
| `RC6_CLAUDE_MODEL` | `sonnet` | Overrides `--model` on `claude` calls (`sonnet`, `opus`, etc.). |
| `RC6_LANG` | `en` | Standardizes prose fields (`summary`, `issue`, `causation`/`suggestion`, `fix`) while preserving keys, `file`, and `snippet`/`quote` (set `pt-BR` to override). |
| `RC6_CHUNK_SCOPE` | `1` | `1` (`A1`) runs `select-rules.mjs` and `DETAIL_FILES` per chunk with local dedupe; `0` restores global scope. |
| `RC6_SELECTOR_FORMAT` | `card` | Emits `--format card` (`Review Cards <=450 B`, automatic fallback to full `.md`); set `full` for full text. |
| `RC6_SELECTOR_RELATED` | `1` | Passes 1-hop `chunk_i.related` neighbors via `--related-paths` to `select-rules.mjs` (`A5`). |
| `RC6_GRAPH_CHUNK` | `1` | `1` (`B1`) packs chunks by import graph cohesion (`.graftroom/` + regex/`tsconfig`/barrels); `0` restores alphabetical split. |
| `RC6_CALLEES` / `RC6_CALLEES_MAX_BYTES` | `1` / `12000` | `B2` surgical slicing of external callees referenced in diff hunks. |
| `RC6_DIFF_LINE_NUMS` | `1` | `B3` annotates diff `+`/context lines with `HEAD` `RIGHT` line numbers (`+   N | ...`). |
| `RC6_CONTRACTS` / `RC6_CONTRACTS_MAX_BYTES` | `1` / `6000` | `B4` injects active `CON-NNN`/`ADR-NNN` entries touched by each chunk. |
| `RC6_ADAPTIVE_EFFORT` | `auto` | `C2` routes `HOT` chunks to `neon-high` (`10m`) and `COLD` Pass B fallback chunks to `neon-medium`. |
| `RC6_SPEC_FILE` | `auto` | Optional spec path (or single changed `plans/specs/*/spec.md`) injected into Pass B only (`<=3000B`, fail-open). |
| `RC6_SO_GROUNDING` | `1` | Enables bounded `CLAUDE.md` + cited `CON/ADR` grounding (`<=150 KB`) in `second-opinion.sh` (`C6`). |
| `RC6_POST_MODE` | `auto` | `auto` (*fail-closed* `receipt` on `PUBLIC`/unknown, `full` on `PRIVATE`), `receipt`, or `full`. |
| `RC6_PRIVATE_REPORT_DIR` | *(auto)* | Explicit directory for private append-only `pr-<N>.md` reports (overrides `.agent/reviews/` / `$TMPDIR/rc6-reports/`). |
| `RC6_CARDS_MODEL` | `gemma4:12b-mlx` | Local Ollama model used by `scripts/review-cards.mjs --sync`. |
| `RC6_OLLAMA_URL` | `http://127.0.0.1:11434` | Local Ollama base URL used by `scripts/review-cards.mjs`. |
| `RC6_ENGINE` / `RC6_PASSA_ENGINE` / `RC6_PASSB_ENGINE` | *(auto)* | Override provider selection (`agy`, `claude`, `codex`, `gemini`, `openai`). |
| `RC6_CODEX_MODEL` / `RC6_GEMINI_MODEL` | *(CLI default)* | Optional `--model` override for `codex` / `gemini` CLI providers. |
| `RC6_LLM_BASE_URL` / `RC6_LLM_MODEL` / `RC6_LLM_API_KEY` | *(unset)* | OpenAI-compatible HTTP endpoint (OpenAI, Ollama `/v1`, OpenRouter, vLLM) for the `openai` provider. |

---

## Modes

| Mode | Command | Purpose |
|------|---------|---------|
| Core / Bootstrap | `/devflow` | Bootstrap, HARD STOP, memory protocol, POs, locking |
| Ideation | `/devflow-ideation "goal"` | Validate demand, status quo, and smallest testable version (I0–I5) before specifying |
| Specifying | `/devflow-spec "goal"` | Create numbered `plans/specs/NNN-feature-name/spec.md` focused on WHAT/WHY (S0–S6) |
| Ceremony | `/devflow-ceremony <ceo\|design\|eng\|devex\|sec\|auto>` | Refine spec/plan before coding across CEO, design, eng, DevEx, and security lenses (RC1–RC4) |
| Planning | `/devflow-plan "goal"` | Clarify requirements, create `plan.md`/`tasks.md`, check ADR needs (P0–P4) |
| Coding | `/devflow-code "task"` | Analyze artifacts (`C1.5`), pass contract gateway (`C2`), implement (`C3–C4`), inline pre-push RC5 (`C4.5`), record memory (`C5`) |
| Reviewing | `/devflow-review "PR #N"` | Formal PR review (`R0–R5`), shared RC5 checklist, cold RC6 independent review, memory sync |
| Distillation | `/devflow-distill` | Compress journal, lifecycle review, reconcile indexes/counters, sync Review Cards (`D0–D6`) |

---

## Memory Categories

| Category | Use for |
|----------|---------|
| **data_and_schema** | Database, schemas, APIs, data validation |
| **infra_and_deploy** | Infrastructure, CI/CD, deployments, environment |
| **mobile_and_platform** | Mobile-specific code, native platform behavior |
| **react_and_ui** | React components, hooks, UI patterns |
| **process_and_testing** | Testing, QA, delivery processes |

Projects may add categories when their `.agent/memory/*_INDEX.md` files and detail paths stay consistent.

---

## Memory Item Types

| Type | ID | Location | Index |
|------|----|----------|-------|
| Rule | `R-NNN` | `.agent/memory/rules/<category>/R-NNN.md` | `RULES_INDEX.md` |
| ADR | `ADR-NNN` | `.agent/memory/decisions/<category>/ADR-NNN.md` | `DECISIONS_INDEX.md` |
| Anti-pattern | `AP-NNN` | `.agent/memory/anti-patterns/<category>/AP-NNN.md` | `ANTI_PATTERNS_INDEX.md` |
| Contract | `CON-NNN` | `.agent/memory/contracts/<category>/CON-NNN.md` | `CONTRACTS_INDEX.md` |
| Knowledge | `K-NNN` | `.agent/memory/knowledge/<category>/K-NNN.md` | `KNOWLEDGE_INDEX.md` |

Each detail file uses YAML frontmatter plus Markdown body. See [templates/schema-reference.md](templates/schema-reference.md).

---

## Cross-Project Knowledge — RETIRED (2026-09-04)

The shared knowledge base at `~/.devflow/global_base/` and the `/devflow export` step are **no
longer part of the protocol** (dosiq spec 078 / ADR-097). Measured before retiring it: 616 KB,
133 `.md`, every content file last written **2026-04-08** — five months write-only — and **zero**
read paths anywhere in the skill. Nothing consumed it, so nothing was learned from it.

Promotion now happens **inside** a project (D3): rank memories by the refreshed `incident_count`,
take the top-K, and let the file that is always loaded be the consumer. The directory is left on
disk for traceability; nothing was deleted. Reviving cross-project sharing needs the two things it
never had: a reader, and a way to validate a rule from project A inside project B.

## Language

DEVFLOW protocol files are in **English** for model compatibility.

Project domain content, UI copy, changelogs, and product docs may use the project's native language.

---

## How to Add Memory Items

1. Copy a template from `templates/examples/`.
2. Rename it to match the type ID (`R-NNN`, `ADR-NNN`, `AP-NNN`, `CON-NNN`, `K-NNN`).
3. Place it in the correct category subdirectory.
4. Fill required YAML frontmatter.
5. Update the relevant `*_INDEX.md`.
6. Use the lock protocol before editing shared index files.

See [templates/README.md](templates/README.md) for examples.

---

## License

MIT — use freely, contribute back if you improve it.
