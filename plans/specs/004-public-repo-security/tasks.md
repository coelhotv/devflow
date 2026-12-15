# 004 — Tasks

> **Retomada a frio:** leia `spec.md` e `plan.md` antes desta lista.
> **Ordem planejada de fechamento de POs (checkpoints):**
> 1. `T001–T002` → fecha `PO-3` + `PO-SEC-1` (`reflect-gate.sh`)
> 2. `T003–T006` → fecha `PO-1` + `PO-2` + `PO-SEC-2` + `PO-SEC-3` (parte `/tmp` e `.agent` em `ai-review.sh`/`engine-core.sh`)
> 3. `T007–T008` → fecha `PO-4` + `PO-SEC-3` (parte `--private-vault` em `setup.sh`)
> 4. `T009–T010` → fecha `PO-5` (runbook + skills, delta `0` bytes em `RC6_INSTRUCTION`)
> 5. `T011` (`[C4]`) → regressão global + fechamento formal das 8 POs em `spec.md`
> 6. `T012` (`[C5]`) → pós-commit em worktree limpo (`skill-comply.test.sh` + `plans/specs/README.md` → `delivered`)

---

## Slice 1 — Segurança de repositórios públicos · Tier 2 · PO-1..PO-5, PO-SEC-1..PO-SEC-3 · Depende: —

- [x] T001 [US3] [PO-3][PO-SEC-1] Escrever `tests/reflect-schema-privacy.test.sh` (red-first: `limit=0`, zero `$body` em 200/400/500, `.env.local` sem shell exec, chave fora de argv do `curl`, `--max-redirs 0`, regressão `0`/`drop`/`42703`/`42501`/`PGRST205`)
  * **Target**: `tests/reflect-schema-privacy.test.sh` (`[NEW]`)
  * **Mirror**: `tests/rc6-post-fallback.test.sh:18-77`
  * **Validate**: `bash -n tests/reflect-schema-privacy.test.sh && shellcheck tests/reflect-schema-privacy.test.sh`

- [x] T002 [US3] [PO-3][PO-SEC-1] Hardening de `verify_schema()` em `scripts/reflect-gate.sh` (`limit=0`, parser estático `.env.local`, `curl -K` `0600` + `--max-redirs 0`, zero `$body` cru)
  * **Target**: `scripts/reflect-gate.sh` (`[MODIFY]`)
  * **Mirror**: `scripts/reflect-gate.sh:196-259`
  * **Validate**: `bash -n scripts/reflect-gate.sh && shellcheck scripts/reflect-gate.sh && bash tests/reflect-schema-privacy.test.sh`

- [x] T003 [P] [US1][US2] [PO-1][PO-2][PO-SEC-2][PO-SEC-3] Escrever `tests/rc6-public-post.test.sh` (red-first: `PUBLIC` receipt 2A, erro de visibilidade fail-closed, `PRIVATE` full, fallback 422 em `PUBLIC`, `.agent/reviews/pr-<N>.md` + 2ª rodada append, `.agent` não isolado desviando para `/tmp` + `journal` redigindo `summary`, PR `1/../../evil` exit 2, permissões `0600` nos 3 pontos JSON + anti-symlink `/tmp`, delta `0` bytes em `RC6_INSTRUCTION`)
  * **Target**: `tests/rc6-public-post.test.sh` (`[NEW]`)
  * **Mirror**: `tests/rc6-post-fallback.test.sh:18-130`
  * **Validate**: `bash -n tests/rc6-public-post.test.sh && shellcheck tests/rc6-public-post.test.sh`

- [x] T004 [US1][US2] [PO-2][PO-SEC-2][PO-SEC-3] Endurecer validação de `PR` (`^[0-9]+$`) e escrita `0600` anti-symlink em `scripts/ai-review.sh` e `scripts/lib/engine-core.sh` (`rc6_status_init`)
  * **Target**: `scripts/ai-review.sh` (`[MODIFY]`)
  * **Target**: `scripts/lib/engine-core.sh` (`[MODIFY]`)
  * **Mirror**: `scripts/ai-review.sh:115-128, 174-196, 2312, 2555-2585`
  * **Validate**: `bash -n scripts/ai-review.sh scripts/lib/engine-core.sh && bash tests/no-core-shadowing.test.sh`

- [x] T005 [US1][US2] [PO-1][PO-2][PO-SEC-2][PO-SEC-3] Implementar `VisibilityDecision` (*fail-closed* via `gh api repos/:owner/:repo --jq .visibility`), modo `receipt` (opção 2A compatível com `ai-review-gate.yml`), guarda `realpath`+`git ls-files` de `.agent`, relatório `.md` append-only por rodada e redação residual de `summary` no `journal` em `scripts/ai-review.sh`
  * **Target**: `scripts/ai-review.sh` (`[MODIFY]`)
  * **Mirror**: `scripts/ai-review.sh:2322-2672`
  * **Validate**: `bash tests/rc6-public-post.test.sh`

- [x] T006 [US1] [PO-1][PO-SEC-2] Atualizar `fake-gh` em `tests/rc6-post-fallback.test.sh` para responder `api repos/:owner/:repo --jq .visibility` preservando os 3 cenários A/B/C
  * **Target**: `tests/rc6-post-fallback.test.sh` (`[MODIFY]`)
  * **Mirror**: `tests/rc6-post-fallback.test.sh:53-75`
  * **Validate**: `bash tests/rc6-post-fallback.test.sh`

- [x] T007 [P] [US4] [PO-4][PO-SEC-3] Expandir `tests/setup.test.sh` (red-first: repo público sem vault verificando `git check-ignore` em dir e symlink, arquivo tracked alertado, `--private-vault` idempotente, `--private-vault` sobre dir real recusado, `--private-vault` interno ao repo recusado, repo sem remoto preservando default privado + dica)
  * **Target**: `tests/setup.test.sh` (`[MODIFY]`)
  * **Mirror**: `tests/setup.test.sh:84-145`
  * **Validate**: `bash -n tests/setup.test.sh && shellcheck tests/setup.test.sh`

- [x] T008 [US4] [PO-4][PO-SEC-3] Implementar detecção de visibilidade, `.gitignore` sem barra final (`.agent`, `plans`), alerta `git ls-files` e `--private-vault` idempotente com validação `realpath` em `scripts/setup.sh`
  * **Target**: `scripts/setup.sh` (`[MODIFY]`)
  * **Mirror**: `scripts/setup.sh:14-58, 320-339`
  * **Validate**: `bash -n scripts/setup.sh && shellcheck scripts/setup.sh && bash tests/setup.test.sh`

- [x] T009 [P] [US5] [PO-5] Criar o runbook operacional `references/public-repo-security-ops.md` (3 cenários, limitações do *Temporary Private Fork*, *Private Vulnerability Reporting*, protocolo `.agent/reviews/pr-<N>.md`, redação defensiva)
  * **Target**: `references/public-repo-security-ops.md` (`[NEW]`)
  * **Mirror**: `references/DEVFLOW-REFERENCE.md:1-60`
  * **Validate**: `grep -q "Temporary Private Fork" references/public-repo-security-ops.md && grep -q "Private Vulnerability Reporting" references/public-repo-security-ops.md && grep -q ".agent/reviews/" references/public-repo-security-ops.md`

- [x] T010 [US5] [PO-5] Atualizar `skills/devflow-code/SKILL.md` (seção RC6) e `skills/devflow-ceremony/SKILL.md` (seção RC-SEC) com modo `receipt`, `.agent/reviews/pr-<N>.md`, STOP + disclosure privado em `pre_existing` e referência ao runbook
  * **Target**: `skills/devflow-code/SKILL.md` (`[MODIFY]`)
  * **Target**: `skills/devflow-ceremony/SKILL.md` (`[MODIFY]`)
  * **Mirror**: `skills/devflow-code/SKILL.md:978-1130`
  * **Validate**: `bash scripts/skill-comply.sh --skill skills/devflow-code/SKILL.md --from '### C5 — Post-Code Protocol' --to '### Integration with /deliver-sprint' --scenario tests/fixtures/skill-comply/c5-7b --measure`

- [x] T011 [C4] [PO-1][PO-2][PO-3][PO-4][PO-5][PO-SEC-1][PO-SEC-2][PO-SEC-3] Rodar suíte completa de regressão (`tests/`, `shellcheck`, delta `0` bytes em `RC6_INSTRUCTION`) e fechar as 8 POs em `spec.md` com `evidence_class:` e evidência colada
  * **Target**: `plans/specs/004-public-repo-security/spec.md` (`[MODIFY]`)
  * **Mirror**: `plans/specs/003-rc6-engine-resilience/spec.md:46-135`
  * **Validate**: `shellcheck scripts/ai-review.sh scripts/reflect-gate.sh scripts/setup.sh scripts/lib/engine-core.sh && bash tests/rc6-public-post.test.sh && bash tests/reflect-schema-privacy.test.sh && bash tests/setup.test.sh && bash tests/rc6-post-fallback.test.sh`

- [x] T012 [C5] [PO-5] Pós-commit em worktree limpo: rodar `bash tests/skill-comply.test.sh` completo, atualizar `plans/specs/README.md` (`delivered`) e registrar handoff final em `spec.md` (journal/`state.json` N/A neste repo)
  * **Target**: `plans/specs/README.md` (`[MODIFY]`)
  * **Target**: `plans/specs/004-public-repo-security/spec.md` (`[MODIFY]`)
  * **Mirror**: `plans/specs/003-rc6-engine-resilience/spec.md:273-289`
  * **Validate**: `bash tests/skill-comply.test.sh`
