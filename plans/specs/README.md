# Índice de specs — DEVFLOW

Fonte canônica de status das specs em `plans/specs/`. **Registrar aqui na criação e em toda
transição de status, no mesmo passo que causou a mudança** (S6 — SPECS INDEX SYNC). Índice
desatualizado é drift silencioso.

| # | Nome | Tier | Status | Nota |
|---|---|---|---|---|
| 001 | [ecc-absorption](001-ecc-absorption/) | 2 | delivered (pilotos) | Absorção de achados do ECC em 9 slices, **todos entregues** (DEVFLOW v2.3 → **v3.0.0 PILOTO**, MP-001..MP-007). 11/23 POs fechadas; PO-21 `[!]`; 11 MANUAL aguardam projeto consumidor (A-2). Veredito dos pilotos: nenhum ainda (A-1). Branch `spec/001-ecc-absorption`, PR #1 (registro). |
| 002 | [setup-active-ledger](002-setup-active-ledger/) | 1 | delivered | `setup.sh` idempotente (rerun APAGAVA a memória), cria ledgers com marco de início e `.gitignore`. Marco de início do ledger: derivado do git (Q1). PO-1..3 fechadas. PR #2 (merged 2026-09-22). |
| 003 | [rc6-engine-resilience](003-rc6-engine-resilience/) | 1 | delivered | RC6: `coverage.partial` mentia com falha do motor (dosiq#835, 1/4 chunks reportado como cheio). Cobertura por passe (contrato aditivo) + retry/backoff/fallback `gemini-3.7-flash-medium`/breaker no `@core` + status file e VERDICT p/ o agente. Branch `spec/003-rc6-engine-resilience`, PR #3. |
| 004 | [public-repo-security](004-public-repo-security/) | 2 | delivered | Segurança de repos públicos no DEVFLOW: RC6 `--post` *fail-closed* (modo `receipt` 2A + relatório privado `.agent/reviews/pr-<N>.md`), `reflect-gate.sh` `limit=0` sem PII/PHI, `setup.sh` `.gitignore` sem `/` + `--private-vault`, e runbook operacional. 8/8 POs fechadas; 18/18 testes verdes. |

> Specs legadas fora deste diretório (`plans/EXEC_SPEC_*.md`) não entram na numeração.
