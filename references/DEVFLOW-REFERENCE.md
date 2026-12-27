# DEVFLOW Reference — Static Definitions

> Carregado sob demanda. Não faz parte do bootstrap normal.
> Consulte quando precisar do mapa de arquivos, defaults de genes, ou diagrama do estado.

---

## File Reference Map

```
.agent/
  DEVFLOW.md                    ← skill definition (symlink — do not modify without /devflow meta-evolve)
  state.json                    ← session state (read first, update last in every session)
  constitution.md               ← project governing principles and non-negotiable constraints

  memory/
    RULES_INDEX.md              ← Rules Sparse Index
    ANTI_PATTERNS_INDEX.md      ← Anti-Patterns Sparse Index
    DECISIONS_INDEX.md          ← ADR Sparse Index
    CONTRACTS_INDEX.md          ← Contracts Sparse Index
    KNOWLEDGE_INDEX.md          ← Knowledge Sparse Index
    review_cards.json           ← Optional Review Cards sidecar (R/AP/CON/ADR; references/review-cards.md)

    rules/[category]/[id].md    ← YAML-backed detail files
    anti-patterns/[cat]/[id].md
    decisions/[cat]/[id].md
    contracts/[cat]/[id].md
    knowledge/[cat]/[id].md

    journal/
      YYYY-WWW.jsonl            ← current sprint events (append-only)
      archive/YYYY-WXX-WYY.json ← distilled past entries

  evolution/
    genes.json                  ← behavior parameters (human-modifiable via approval process)
    evolution_log.jsonl         ← append-only mutation history

  sessions/
    .lock                       ← optimistic write lock (clear after every write)
    events.jsonl                ← session events (append-only, capped at 200 entries)

plans/
  specs/
    NNN-feature-name/
      spec.md                   ← product intent, WHAT/WHY, user stories, FRs, SCs
      plan.md                   ← technical plan from Planning mode
      tasks.md                  ← durable task list mirrored into TodoWrite during Coding
      analysis.md               ← C1.5 artifact coverage report
      checklists/
        requirements.md         ← requirements quality checklist
      contracts/
        *.md                    ← feature-local interface contracts, if needed
```

---

## Gene Reference

Default values in `evolution/genes.json`:

| Gene | Default | Description |
|------|---------|-------------|
| `memory_distillation_threshold` | 15 | Journal entries before the agent tells the operator that distillation is due |
| `auto_promote_rule_after_incidents` | 2 | Incident count to trigger global promotion candidate |
| `require_adr_for_schema_changes` | true | Gate on schema modifications |
| `require_adr_for_api_breaking_changes` | true | Gate on breaking API changes |
| `enforce_contract_checks` | true | Run contract gateway in coding mode |
| `rule_review_cadence_weeks` | 12 | Weeks before a rule is flagged for review |
| `anti_pattern_expiry_weeks` | 52 | Weeks before an AP with zero triggers is deprecated |
| `cross_project_export_auto` | false | Auto-export to global base without human approval |

---

## Session State Machine

```
SPECIFYING MODE:
  START (/devflow specifying)
    ↓
  S0: session.status = "specifying"
    ↓
  S1-S4: short name, numbering, spec directory, spec.md
    ↓
  S5-S6: session.status = "specified"; event/journal
    ↓
  END → STOP (awaiting Planning mode invocation)

PLANNING MODE:
  START (/devflow planning)
    ↓
  P0: session.status = "planning"
    ↓
  P1-P3: scope analysis, clarification, ADR check, plan/tasks creation
    ↓
  P4: session.status = "planned"
    ↓
  END → STOP (awaiting Coding mode invocation)

CODING MODE:
  START (/devflow coding)
    ↓
  C0: session.status = "analysis"
    ↓
  C1-C2: pre-code checklist, artifact analysis, contract gateway (C2 GATE fires)
    ↓
  "go" / /deliver-sprint → session.status = "coding"
  "stop"                 → session.status = "halted" → END
    ↓
  C3-C4: implementation, quality gates
    ↓
  C5: session.status = "completed"
    ↓
  END → STOP (memory updated, awaiting next phase)

REVIEWING MODE:
  START (/devflow reviewing)
    ↓
  R0: session.status = "reviewing"
    ↓
  R1-R4: load context, violation scan, severity, memory update
    ↓
  R5: session.status = "reviewed"
    ↓
  END → STOP (awaiting merge decision)

DISTILLATION MODE:
  START (/devflow distill)
    ↓
  D0: session.status = "distilling"
    ↓
  D1-D3: journal compression, lifecycle counters refreshed, in-project top-K promotion
         (D4/global export RETIRED 2026-09-04 — see SKILL.md D4)
    ↓
  D5: index self-cleaning
    ↓
  D6: session.status = "distilled"
    ↓
  END → STOP (counters reset)
```

**Orchestration Rules:**
- Read `session.status` BEFORE deciding what actions are valid
- Update `session.status` EXACTLY as documented at each phase transition
- Append to `events.jsonl` ONLY at final state of each mode (P4, C5, R5, D6)
- NEVER modify `session.status` outside the documented phases

## Enforcement Substrate (spec 001)

Regras do DEVFLOW podem ser aplicadas em três substratos. A escolha não é estética:

| Substrato | Determinismo | Portabilidade | Exemplos |
|---|---|---|---|
| Prosa na skill | ~50–80% (o modelo decide se obedece) | total | HARD STOP, R-065 |
| Hook do cliente (`settings.json`) | 100% | **apenas Claude Code** | — |
| **Script / CLI + job de CI** | 100% | **qualquer agente com shell** | `ai-review.sh`, `reflect-gate.sh`, `mode-gate.sh` |

O DEVFLOW usa a terceira linha. Um hook de cliente pode existir como conveniência, mas apenas
invocando o CLI: nenhum comportamento pode depender dele, sob pena de amarrar a skill a um único
produto ("Designed for Claude Code **or similar products**").

**Assimetria obrigatória em todo gate.** `ok:false` exige violação positiva — a checagem rodou e
contradisse. Qualquer indecisão (arquivo ausente, JSON malformado, dependência faltando) passa com
marca. Bloquear trabalho legítimo com o carimbo de um gate que não conseguiu decidir é o modo de
falha inaceitável. Ver `scripts/reflect-gate.sh` e `scripts/mode-gate.sh`.
