# 004 — Plano técnico

**Tier:** 2 · **Spec:** `spec.md` · **Slice:** Slice 1 (único)

---

## Summary

Endurecer o fluxo do `/devflow` para repositórios públicos (e proteção de dados em geral) em um único slice coeso:
1. **`ai-review.sh --post` + `engine-core.sh`:** detecção de visibilidade *fail-closed* para modo `receipt` (opção `2A`, mantendo apenas `introduced` e compatibilidade verificada com `ai-review-gate.yml`), relatório completo gravado em `.agent/reviews/pr-<N>.md` (append-only por rodada, com guarda de isolamento `realpath` + `git ls-files`) ou `/tmp/rc6-reports/`, validação estrita de `PR` (`^[0-9]+$`), e escrita `0600` anti-symlink (`O_NOFOLLOW`/atômica) em `/tmp` — com **0 bytes** adicionados a `RC6_INSTRUCTION`.
2. **`reflect-gate.sh` (`verify_schema`):** consulta schema-only com `limit=0`, leitura estática de `.env.local` (sem `source`), credenciais via `curl -K` (fora de argv), `--max-redirs 0`, e zero despejo de `$body` cru em qualquer código HTTP.
3. **`setup.sh`:** detecção de visibilidade em repos públicos com `.gitignore` sem barra final (`.agent`, `plans`), alerta de `git ls-files`, e `--private-vault <path>` idempotente com recusa de vault interno/diretório real.
4. **Runbook + Skills:** criação de `references/public-repo-security-ops.md` (3 cenários, limitações do *Temporary Private Fork*, *Private Vulnerability Reporting*, protocolo `.agent/reviews/pr-<N>.md`, redação defensiva) e alinhamento de `skills/devflow-code/SKILL.md` e `skills/devflow-ceremony/SKILL.md`.

---

## Technical Context (evidência verificada)

| Fato verificado | Onde (`file:line`) | Consequência para o plano |
|---|---|---|
| `PR` aceita glob `[0-9]*` sem âncora | `scripts/ai-review.sh:124` | Aceita `"1/../../evil"` → restringir a `^[0-9]+$` (`exit 2`) |
| 3 escritas JSON (`early-exit`, `cp $MERGED $JSON_OUT`, fallback dumps) + preamble keep + status file sem `0600`/`O_NOFOLLOW` | `scripts/ai-review.sh:174-196, 1423, 2312, 2555, 2580`, `scripts/lib/engine-core.sh:443-449` | `cp` preserva modo permissivo e `open(..., "w")` segue symlinks em `/tmp` → usar escrita atômica/`O_NOFOLLOW` `0600` + dir `0700` |
| `merged["counts"]` guarda só `introduced_critical`/`introduced_high` | `scripts/ai-review.sh:2174-2179` | Calcular `introduced_medium`/`low` no Python do `--post` (excluindo `refuted`) sem quebrar schema de `merged` |
| `--post` publica inline + `head` + fallback `gh pr comment` sem checar visibilidade | `scripts/ai-review.sh:2394-2585` | Consultar `gh api repos/:owner/:repo --jq .visibility` em `REPO_ROOT`; *fail-closed* para `receipt` |
| `journal/YYYY-WWW.jsonl` grava `merged["summary"][:500]` | `scripts/ai-review.sh:2620-2657` | Manter `journal` ativo; só redigir `summary` no caso residual de `.agent` não isolado em repo público |
| `verify_schema()` usa `. "$env_file"`, `limit=1`, `-H "Authorization: Bearer $key"` em argv, sem `--max-redirs 0`, e `$body` em `200`/`400\|404/*`/`*` | `scripts/reflect-gate.sh:196-259` | Trocar para parser estático `KEY=VALUE`, `curl -K` `0600` em `$WORK`, `--max-redirs 0`, `limit=0`, zero `$body` cru |
| `setup.sh` usa `for a in "$@"`, `mkdir -p` antes de symlinks, `.gitignore` mantendo `.agent/memory/` versionada | `scripts/setup.sh:17-24, 34-58, 320-339` | Migrar para `while [ $# -gt 0 ]`, rodar `--private-vault` antes do `mkdir -p`, ignorar `.agent` e `plans` sem `/` em repo público |
| `tests/setup.test.sh:92` asserta `memory/ NAO e ignorada` sem remoto/`gh` | `tests/setup.test.sh:84-93` | Assimetria intencional: `setup.sh` sem remoto/`gh` preserva default privado + dica de `--public`/`--private-vault` |
| `fake-gh` sai 9 em comando desconhecido e asserta `'RC6 — Independent AI Review'` | `tests/rc6-post-fallback.test.sh:53-75, 109` | Atualizar `fake-gh` para responder `api repos/:owner/:repo` |
| `tests/skill-comply.test.sh:25` executa `git diff --quiet -- skills/` | `tests/skill-comply.test.sh:25` | Em C4 validar via `scripts/skill-comply.sh --measure/--classify`; rodar suíte completa pós-commit |
| `dosiq-app/dosiq/.github/workflows/ai-review-gate.yml` (SHA `4f252a62`) | linhas 73 e 96 (verificado via GitHub MCP) | Exige `'RC6 — Independent AI Review'` e `/\*\*Introduced:\*\*\s*(\d+)\s*critical\s*·\s*(\d+)\s*high/` → **100% compatível com opção 2A** |

---

## Pattern Grounding (P2.5 — Tier 2)

| Dimensão | Padrão vigente | Evidência (`file:line`) |
|---|---|---|
| **Naming** | Env vars `RC6_*`, scripts `kebab-case.sh`, funções `snake_case`, testes `tests/<escopo>.test.sh` | `scripts/ai-review.sh:69-96`, `scripts/lib/engine-core.sh:68, 218, 360`, `tests/rc6-post-fallback.test.sh`, `tests/setup.test.sh` |
| **Error handling** | `set -euo pipefail` / `set -uo pipefail` / `set -e`, `exit 2` para uso inválido, invariante assimétrico no cabeçalho, fail-open vs fail-closed explícito | `scripts/ai-review.sh:56, 125, 2505-2585`, `scripts/reflect-gate.sh:11-18`, `scripts/setup.sh:9, 22`, `scripts/lib/engine-core.sh:369-385` |
| **Data access** | PostgREST via `curl`, GitHub via `gh api`/`gh pr`, JSON/JSONL via `python3 - ... <<'PY'` | `scripts/reflect-gate.sh:241-243`, `scripts/ai-review.sh:137, 150, 2330, 2541, 2573, 2591` |
| **Tests** | `PATH` isolado + `mktemp -d` + `trap rm -rf` + `ok()`/`bad()` + binários falsos (`fake-agy`, `fake-claude`, `fake-gh`) sem rede | `tests/rc6-post-fallback.test.sh:18-77`, `tests/setup.test.sh:9-26` |

---

## Constitution Check

- **INV-1 (`Fail-closed` em visibilidade):** atendido em `VisibilityDecision` (`contracts/public-post-receipt.md` §1).
- **INV-2 (Zero dado real de banco):** `limit=0`, parser estático `.env.local`, `-K` `0600`, `--max-redirs 0`, zero `$body` cru.
- **INV-3 (Zero vazamento de memória privada para PR público):** modo `receipt` (opção `2A`) não publica texto gerado pelo LLM, `total`, `pre_existing`, `selector.reason`, `manual_qa` ou caminhos críticos.
- **INV-4 (Resoluções append-only):** `PrivateReviewReport` preserva rodadas anteriores e adiciona `## Rodada <K>`.
- **INV-5 (Prompt budget intacto):** 0 bytes adicionados a `RC6_INSTRUCTION`.
- **Idempotência `setup.sh` (spec 002):** preservada antes e depois de `--private-vault`.
- **Sem estado artificial:** `/Users/coelhotv/SKILLS/devflow` não possui `.agent/state.json` nem `journal/`.

---

## Clarifications

- Q: **S1** (`reflect-gate.sh`: parser estático `.env.local`, `curl -K`, `--max-redirs 0`, zero `$body` em `4xx`/`5xx`) entra na Slice 1? → A: **Sim (aprovado)**.
- Q: **S2** (contagens no `receipt`) — omitir tudo (`2C`), manter tudo (`2B`) ou só `introduced` (`2A`)? → A: **Opção `2A`** (apenas `introduced`, sem `total`, `pre_existing` nem `selector.reason`).
- Q: **S3 e S4** (`O_NOFOLLOW`/atômico `0600` em `/tmp`, `PR` restrito a `^[0-9]+$`, guarda `realpath` + `git ls-files` para `.agent`)? → A: **Sim (aprovado)**.
- Q: **S6** (comportamento do `journal` em repo público)? → A: **Manter `journal` sempre ativo; redigir `summary` apenas no caso residual de `.agent` não isolado em repo público**.
- Q: **Complexity Check (RC3):** Slice único (11 arquivos com `engine-core.sh`: 7 prod/docs + 4 testes) vs 2 slices? → A: **Slice único aprovado**.
- Q: **`[NEEDS CLARIFICATION #1]` Contrato do `ai-review-gate.yml` no `dosiq`?** → A: **Resolvido** via leitura direta do arquivo (`SHA 4f252a62`, linhas 73 e 96): exige `'RC6 — Independent AI Review'` e `/\*\*Introduced:\*\*\s*(\d+)\s*critical\s*·\s*(\d+)\s*high/`. O template `2A` em `contracts/public-post-receipt.md` atende 100% sem alterações no `dosiq`.
- Q: **`[NEEDS CLARIFICATION #2]` Escopo das skills externas (`deliver-sprint` e `check-review` em `~/.gemini/config/skills/`)?** → A: **Mantidas fora desta spec** (`Non-Goal 4`), registradas em `## External Follow-ups`.

---

## Architecture / Approach

1. **`scripts/reflect-gate.sh` (`verify_schema`, linhas 196–259):**
   - Helper Python lê `.env.local` linha a linha (`KEY=VALUE`, strip de `export ` e aspas) sem executar shell.
   - Gera arquivo temporário `$WORK/curl.cfg` (`chmod 0600` antes de escrever) com `header = "apikey: ..."` e `header = "Authorization: Bearer ..."` (escapando `\` e `"`).
   - Executa `curl -s -m 20 --max-redirs 0 -K "$hdr_cfg" -w '\n%{http_code}' "$url/rest/v1/$tbl?select=$col&limit=0"`.
   - Em `200`, imprime `REFUTED` sem `$body`. Em `400|404/*` e `*`, imprime apenas o código HTTP e código estruturado conhecido (`42703`/`42501`/`PGRST205`/`PGRST200`), nunca `$body` cru.

2. **`scripts/ai-review.sh` + `scripts/lib/engine-core.sh`:**
   - **Validação de `PR` (`ai-review.sh:124, 137`):** apenas `^[0-9]+$`; qualquer outro valor em CLI falha com `exit 2`.
   - **Escrita segura `0600` anti-symlink:** helper Python usando `tempfile.NamedTemporaryFile(dir=..., delete=False)` + `os.chmod(0o600)` + `os.replace` (e `os.O_NOFOLLOW` onde aplicável) para os 3 pontos de JSON (`:177`, `:2312`, `:2555/:2580`), `RC6_KEEP_PREAMBLE_PATH` (`:1423`) e diretório `/tmp/rc6-reports` (`0700`). Em `engine-core.sh:443-449` (`rc6_status_init`), checar `[ ! -L "$RC6_STATUS_PATH" ]` e criar com `( umask 077; : > "$RC6_STATUS_PATH" )`.
   - **`--post` consciente de visibilidade (`contracts/public-post-receipt.md`):**
     - Resolve `VisibilityDecision` via `gh api repos/:owner/:repo --jq .visibility` em `REPO_ROOT` (respeitando `RC6_POST_MODE=auto|receipt|full`).
     - Em modo `receipt`: avalia guarda de isolamento de `.agent` (§4 do contrato), grava/anexa relatório privado em `pr-<N>.md` (criando `.agent/reviews/` sob demanda apenas quando isolado), monta `ReceiptComment` (§2 do contrato) com `comments: []` e envia via `gh api` (com mesmo fallback `gh pr comment`).
     - Persistência (`events.jsonl` + `journal/YYYY-WWW.jsonl`): se modo `receipt` e `.agent` não isolado, grava `summary: "(redacted — public repo without isolated .agent)"`.
   - **Zero alterações em `RC6_INSTRUCTION`.**

3. **`scripts/setup.sh`:**
   - Substituir `for a in "$@"` (`:17-24`) por `while [ $# -gt 0 ]` suportando `--with-git-hook`, `--public`, `--private`, `--private-vault <path>` e `--private-vault=<path>`.
   - **Antes** do `mkdir -p "$AGENT_DIR/..."` (`:36`): se `--private-vault` foi passado, validar `realpath` (recusar se igual ou dentro de `$PROJECT_PATH`), recusar se `$PROJECT_PATH/.agent` ou `$PROJECT_PATH/plans` já existir como diretório real não-symlink, criar `<vault>/agent` e `<vault>/plans` se ausentes, criar/validar symlinks `.agent` e `plans`, e avisar se `gh` indicar que o vault é `PUBLIC`.
   - Resolver modo público vs privado (`--public`/`--private-vault` → público; `--private` → privado; senão `gh` se houver remoto Git; indeterminado → preserva default privado + dica).
   - Em modo público: append de `.agent` e `plans` (sem `/`) no `.gitignore`, checagem `git -C "$PROJECT_PATH" ls-files .agent plans` com aviso, e aviso de memória local-only se não usou `--private-vault`.

4. **Runbook + Skills:**
   - Criar `references/public-repo-security-ops.md`.
   - Atualizar `skills/devflow-code/SKILL.md` (seção RC6) e `skills/devflow-ceremony/SKILL.md` (seção RC-SEC).

---

## Target Files

| # | Arquivo | Ação | Finalidade |
|---|---|---|---|
| 1 | `scripts/reflect-gate.sh` | `[MODIFY]` | `limit=0`, parser estático `.env.local`, `curl -K` `0600`, `--max-redirs 0`, zero `$body` cru |
| 2 | `scripts/ai-review.sh` | `[MODIFY]` | Validação `PR`, escrita `0600` anti-symlink, `VisibilityDecision`, modo `receipt` (2A), `.agent/reviews/pr-<N>.md` append-only, guarda `realpath` + `journal` |
| 3 | `scripts/lib/engine-core.sh` | `[MODIFY]` | Proteção anti-symlink e `umask 077` em `rc6_status_init()` (`:444-447`) |
| 4 | `scripts/setup.sh` | `[MODIFY]` | `--public`/`--private`/`--private-vault`, `.gitignore` sem `/`, alerta `git ls-files`, recusa de vault interno/dir real |
| 5 | `references/public-repo-security-ops.md` | `[NEW]` | Runbook operacional (3 cenários, Security Advisory / Temporary Private Fork, Private Vulnerability Reporting, `.agent/reviews/`, redação defensiva) |
| 6 | `skills/devflow-code/SKILL.md` | `[MODIFY]` | Documentar modo `receipt`, `.agent/reviews/pr-<N>.md`, STOP + disclosure privado em `pre_existing` e link ao runbook |
| 7 | `skills/devflow-ceremony/SKILL.md` | `[MODIFY]` | Alinhar `RC-SEC` com repo público / vault privado e referenciar runbook |
| 8 | `tests/reflect-schema-privacy.test.sh` | `[NEW]` | Prova `PO-3` e `PO-SEC-1` + regressão autônoma do `reflect-gate.sh` |
| 9 | `tests/rc6-public-post.test.sh` | `[NEW]` | Prova `PO-1`, `PO-2`, `PO-SEC-2`, `PO-SEC-3` e delta 0 bytes em `RC6_INSTRUCTION` |
| 10 | `tests/rc6-post-fallback.test.sh` | `[MODIFY]` | `fake-gh` responder `api repos/:owner/:repo` |
| 11 | `tests/setup.test.sh` | `[MODIFY]` | Prova `PO-4` e `PO-SEC-3` (vault interno) preservando PO-1..3 da spec 002 |

---

## Contracts and ADRs

- **Contrato criado:** `plans/specs/004-public-repo-security/contracts/public-post-receipt.md`.
- **ADRs:** este repositório não mantém `.agent/memory/DECISIONS_INDEX.md` nem `.agent/memory/CONTRACTS_INDEX.md`.

---

## Risks + Quality Gates

| Risco | Mitigação |
|---|---|
| Quebrar `tests/rc6-post-fallback.test.sh` (`fake-gh` rejeita subcomando novo) | Atualizar `fake-gh` na task `T006` preservando cenários A/B/C |
| Quebrar `tests/ai-review-paths.sh` ou `tests/ai-review-baseline.sh` | Não alterar `--dry-run`, `RC6_MEASURE`, schema de `merged`, nem `RC6_INSTRUCTION` |
| Quebrar `tests/setup.test.sh:92` (sem remoto/`gh`) | Preservar default privado quando visibilidade indeterminada |
| `tests/skill-comply.test.sh:25` falhar em worktree sujo durante C4 | Validar com `scripts/skill-comply.sh --measure/--classify` em C4 e rodar `tests/skill-comply.test.sh` completo pós-commit (`T012`) |

### Quality Gates e Runners deste repo
- `lint:` `shellcheck` + `bash -n`
- `test:` suítes autônomas em `tests/` (`rc6-public-post.test.sh`, `reflect-schema-privacy.test.sh`, `rc6-post-fallback.test.sh`, `setup.test.sh`, `rc6-resilience.test.sh`, `rc6-executive-and-tests.test.sh`, `rc6-coverage-types.test.sh`, `rc6-old-context.test.sh`, `rc6-phase1-manifest-relocate.test.sh`, `rc6-truncation-and-selector.test.sh`, `ai-review-no-agent.test.sh`, `mode-gate.test.sh`, `no-core-shadowing.test.sh`, `second-opinion.test.sh`, `test-rank-chunks.sh`, `ai-review-baseline.sh`, `ai-review-paths.sh`, e `skill-comply.test.sh` pós-commit).
- `typecheck:` `NONE (ausente)` · `build:` `NONE (ausente)`.

---

## External Follow-ups (fora deste repo)

- **`dosiq-app/dosiq/.github/workflows/ai-review-gate.yml`:** **0 alterações necessárias** (verificado compatível com modo `receipt` 2A).
- **`dosiq-app/dosiq` (GitHub Settings):** habilitar *Private Vulnerability Reporting* + validar `SC-004` em campo no primeiro PR após entrega.
- **`~/.gemini/config/skills/{deliver-sprint,check-review}/SKILL.md`:** follow-up opcional fora de `~/SKILLS/devflow` para alinhar redação defensiva e leitura de `.agent/reviews/pr-<N>.md`.
