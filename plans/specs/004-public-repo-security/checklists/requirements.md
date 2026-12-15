# Checklist de Qualidade de Requisitos — Spec 004

> Valida completude, clareza, consistência, mensurabilidade e rastreabilidade da especificação (`P1.5`). Não testa código.

## Completude
- [x] Todos os 4 riscos identificados na auditoria do incidente `#1005` estão cobertos (`ai-review.sh --post`, `reflect-gate.sh` `limit=0`, `setup.sh` público/vault, runbook operacional).
- [x] Todos os 6 achados da `RC-SEC` (`S1`–`S6`) estão mapeados em requisitos funcionais (`FR-017`–`FR-021`) e Proof Obligations (`PO-SEC-1`–`PO-SEC-3`).
- [x] `Edge Cases` e `Key Entities` obrigatórios de Tier 2 estão preenchidos.
- [x] `Non-Goals` explicitam o que foi recusado e por quê (4 itens concretos).

## Clareza e Ausência de Ambiguidade
- [x] Contrato de compatibilidade com `dosiq-app/dosiq/.github/workflows/ai-review-gate.yml` verificado diretamente (SHA `4f252a62`, linhas 73 e 96).
- [x] Decisão `2A` (manter apenas `introduced` no `receipt`, omitindo `total`, `pre_existing` e `selector.reason`) registrada sem ambiguidade.
- [x] Assimetria entre `ai-review.sh --post` (*fail-closed* para `receipt`) e `setup.sh` (preserva default privado sem remoto/`gh`, com dica) documentada explicitamente.
- [x] Pendência externa opcional (`~/.gemini/config/skills/{deliver-sprint,check-review}`) isolada fora do PR deste repo (`Non-Goal 4`).

## Consistência
- [x] Nenhuma contradição entre `FR-001..FR-021`, `PO-1..5`, `PO-SEC-1..3`, `Non-Goals` e `Invariants` (`INV-1..INV-5`).
- [x] Gates aposentados ou dependentes de repo externo (`scripts/verify-split.sh` e `scripts/reflect-test.sh`) removidos dos critérios de aceitação.
- [x] Restrição de 0 bytes extras em `RC6_INSTRUCTION` consistente entre `PO-1`, `PO-5`, `FR-007`, `SC-003`, `Non-Goal 2` e `INV-5`.

## Mensurabilidade e Verificabilidade
- [x] Todas as 8 POs (`PO-1..5` + `PO-SEC-1..3`) declaram `slice`, `ac`, `proof`, `expect`, `guard`, `boundary` e `status: [ ] open`.
- [x] POs de superfície regulada/segurança (`PO-1`, `PO-3`, `PO-SEC-1..3`) declaram `audit` e `evidence`.
- [x] Zero ocorrências de `evidence_class:` pré-preenchidas na spec (reservado ao C4).

## Rastreabilidade
- [x] `Slice Table` lista `FR-001..FR-021` e `PO-1..5, PO-SEC-1..3` em um único slice (`Slice 1`).
- [x] Cada task em `tasks.md` referencia suas POs e declara `Target:`, `Mirror:` e `Validate:` granular.
