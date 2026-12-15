# 004 — Artifact Coverage Analysis (C1.5 · Slice 1)

- **Spec:** `plans/specs/004-public-repo-security/spec.md`
- **Tier:** 2 · **Slice:** Slice 1 (único)
- **Data:** 2026-12-15 · **Branch:** `main`
- **Veredito:** `PASS` (0 `CRITICAL` / 0 `HIGH`; 1 observação `LOW` de alinhamento `FR-001` vs `FR-019`)

---

## 1. Evidence Table

| Spec claim | Real repo (`file:line`) | Verified? | Note |
|---|---|---|---|
| `verify_schema()` usa `. "$env_file"`, `limit=1`, `-H "Authorization: Bearer $key"` em argv, sem `--max-redirs 0`, e `$body` em `200`/`400\|404/*`/`*` | `scripts/reflect-gate.sh:196-259` | ✅ | L204-205 `. "$env_file"`; L241-243 `limit=1` e headers em argv; L247/253/256 incluem `$body` |
| `PR` aceita glob `[0-9]*` sem âncora | `scripts/ai-review.sh:124` | ✅ | `[0-9]*) PR="$a"` aceita `"1/../../evil"` |
| 3 escritas JSON (`early-exit`, `cp`, dumps de fallback) + preamble keep + `rc6_status_init()` sem `0600`/`O_NOFOLLOW` | `scripts/ai-review.sh:174-196, 1423-1424, 2312, 2555, 2580`, `scripts/lib/engine-core.sh:443-449` | ✅ | `cp` preserva modo permissivo; `open(dump, "w")` e `: > "$RC6_STATUS_PATH"` seguem symlinks |
| `RC6_INSTRUCTION` baseline | `scripts/ai-review.sh:1144-1255` | ✅ | Medido em disco nesta sessão: `7357` bytes (invariante `INV-5`: delta `0`) |
| `merged["counts"]` guarda apenas `critical/high/medium/low/introduced_critical/introduced_high` | `scripts/ai-review.sh:2174-2179` | ✅ | `introduced_medium`/`introduced_low` calculados no `--post` sem alterar schema |
| `--post` publica `head`, `comments[]`, `orphan` e fallback `gh pr comment` sem checar visibilidade | `scripts/ai-review.sh:2393-2585` | ✅ | `gh api` em L2541 e `gh pr comment` em L2573 |
| Persistência `events.jsonl` + `journal/YYYY-WWW.jsonl` grava `merged["summary"][:500]` | `scripts/ai-review.sh:2620-2657` | ✅ | L2650 grava `merged["summary"][:500]` |
| `setup.sh` usa `for a in "$@"`, `mkdir -p` precoce e `.gitignore` só com `.agent/sessions/`, `.agent/evolution/`, `.agent/state.json` | `scripts/setup.sh:17-24, 34-58, 320-339` | ✅ | L19 `for a in "$@"`; L43-56 `mkdir -p`; L321 `GITIGNORE_LINES` |
| `tests/rc6-post-fallback.test.sh` sai `9` em subcomando `gh` desconhecido e asserta `'RC6 — Independent AI Review'` | `tests/rc6-post-fallback.test.sh:53-75, 109` | ✅ | L73 `exit 9`; L109 grep da substring |
| `tests/setup.test.sh` asserta `memory/ NAO e ignorada` em repo sem remoto/`gh` | `tests/setup.test.sh:84-93` | ✅ | L92 exige preservação do default privado sem remoto/`gh` |
| `tests/skill-comply.test.sh` executa `git diff --quiet -- skills/` | `tests/skill-comply.test.sh:1-27` | ✅ | L25 falha em worktree sujo antes do commit |
| `skills/devflow-code/SKILL.md` (seção RC6) e `skills/devflow-ceremony/SKILL.md` (seção RC-SEC) | `skills/devflow-code/SKILL.md:978-1150`, `skills/devflow-ceremony/SKILL.md:256-296` | ✅ | Âncoras confirmadas para `T010` |
| Contrato consumidor `dosiq-app/dosiq/.github/workflows/ai-review-gate.yml` (SHA `4f252a62`) | L73 e L96 (verificado no Planning via GitHub MCP) | ✅ | Exige `'RC6 — Independent AI Review'` e `/\*\*Introduced:\*\*\s*(\d+)\s*critical\s*·\s*(\d+)\s*high/` |

---

## 1b. Obtainability of the Promised Output

| Promise | Granularity / field it needs | Does the real schema yield it? | Evidence |
|---|---|---|---|
| `ReceiptComment` (opção `2A`) com `introduced_medium` e `introduced_low` | `findings[].severity` e `findings[].introduced` + `refuted` | ✅ Sim — calculável no Python do `--post` a partir de `merged["findings"]` excluindo `refuted: True`, sem mudar `merged["counts"]` | `scripts/ai-review.sh:2174-2180`, `contracts/public-post-receipt.md` §2 |
| Compatibilidade com `ai-review-gate.yml` no `dosiq` | Substring `'RC6 — Independent AI Review'` + `**Introduced:** <c> critical · <h> high` | ✅ Sim — template `2A` casa exatamente L73 e L96 | `contracts/public-post-receipt.md` §2 |
| Validação de schema sem linhas no PostgREST (`limit=0`) | HTTP `200` / `400` (`42703`) / `401\|403` (`42501`) / `404` (`PGRST205`) | ✅ Sim — `limit=0` valida existência/permissão sem retornar linhas reais | `scripts/reflect-gate.sh:190-259`, `tests/reflect-schema-privacy.test.sh` (`T001`) |
| `.gitignore` cobrindo diretórios reais e symlinks `.agent`/`plans` | Entradas `.agent` e `plans` sem barra final (`/`) | ✅ Sim — Git só casa `120000` (symlink) quando não há barra final | `tests/setup.test.sh` (`T007`) |

---

## 1c. Condição de Parada

- **Critério atingido:** `BOUNDARY` — as cadeias de chamada alcançaram as fronteiras externas (`gh` CLI / GitHub API, `curl` / PostgREST, `git`, e contrato `ai-review-gate.yml`).
- **Arquivos `deferred:`:** nenhum.

---

## 1d. Uncertainty

- **Validação em campo (`SC-004`) no primeiro PR real do `dosiq`:** depende de merge e execução real em `dosiq-app/dosiq`; mitigado no repo pelo contrato verificado em `ai-review-gate.yml` (SHA `4f252a62`) e pelo fixture `fake-gh` em `tests/rc6-public-post.test.sh`.
- **Resposta ao vivo de `gh api repos/:owner/:repo --jq .visibility`:** testes locais usam `fake-gh` offline sem rede; comportamento esperado de retorno `"public"`/`"private"` (normalizado case-insensitive, *fail-closed* para qualquer outro valor).

---

## 1g. Escritores do Primitivo

| Primitivo | Escritor (`file:line`) | Coberto pelo slice? |
|---|---|---|
| Arquivos em `/tmp` / `JSON_OUT` | `scripts/ai-review.sh:177, 1423-1424, 2312, 2555, 2580` | ✅ Sim (`T004`) |
| `RC6_STATUS_PATH` em `/tmp` | `scripts/lib/engine-core.sh:444-446` | ✅ Sim (`T004`) |
| `AB_KEEP_DIR` fallback em `/tmp` | `scripts/ai-review.sh:1735-1744` | Não (modo experimental A/B opt-in da spec 056, fora do escopo) |
| `events.jsonl` e `journal/YYYY-WWW.jsonl` | `scripts/ai-review.sh:2621-2655` | ✅ Sim (`T005`) |
| `.env.local` / PostgREST (`verify_schema`) | `scripts/reflect-gate.sh:196-259` | ✅ Sim (`T002`, único escritor/leitor) |
| `.gitignore` e symlinks `.agent`/`plans` | `scripts/setup.sh:34-58, 320-339` | ✅ Sim (`T008`, único escritor) |

---

## 2. Cross-File Consistency

- `spec.md` ↔ `plan.md` ↔ `tasks.md` ↔ `contracts/public-post-receipt.md`: consistentes em todas as 8 POs (`PO-1..PO-5`, `PO-SEC-1..3`), opção `2A` e escopo de 11 arquivos de implementação/teste.
- **Observação `LOW`:** `FR-001` menciona `gh repo view --json visibility -q .visibility`, posteriormente refinado na RC-SEC (`S2` / `FR-019`) e em `contracts/public-post-receipt.md` §1 para `gh api repos/:owner/:repo --jq .visibility` em `REPO_ROOT` (mesmo `:owner/:repo` alvo do `--post`). A implementação segue `FR-019` e o contrato.

---

## 3. Data-Migration Completeness

- N/A — sem alteração de schema/DB persistido. `.agent/reviews/pr-<N>.md` é um artefato novo, append-only por rodada.

---

## 4. Coverage

- **FR-001..FR-021:** 100% mapeados em `T001..T012`.
- **POs:** `PO-1..PO-5` e `PO-SEC-1..PO-SEC-3` (8 POs) cobertas com fechamento em `T011`.
- **SCs:** `SC-001..SC-003` verificáveis neste repositório; `SC-004` explícito como pós-merge.

---

## 5. Behavioral Failure Modes

| Input / condition | Degenerate value | Expected behavior | Covered (test)? |
|---|---|---|---|
| `.env.local` em `verify_schema()` | Payload shell `$(touch canary)`, aspas, prefixo `export ` | Parser estático `KEY=VALUE` sem executar shell; canary não criado | `T001` (`tests/reflect-schema-privacy.test.sh`) |
| PostgREST HTTP response em `verify_schema()` | `200`, `400`, `404`, `500`, `000`, `3xx` redirect com PII no corpo | `limit=0`; `--max-redirs 0`; chave via `-K` `0600` fora de argv; zero `$body` cru em qualquer ramo | `T001` (`tests/reflect-schema-privacy.test.sh`) |
| Argumento `PR` em `ai-review.sh` | `"1/../../evil"`, vazio, não numérico | `PR` fora de `^[0-9]+$` rejeitado com `exit 2` antes de tocar arquivos ou `gh` | `T003` (`tests/rc6-public-post.test.sh`) |
| Visibilidade `gh api` / `RC6_POST_MODE` | Erro, vazio, `"PUBLIC"`, `"PRIVATE"`, case misto, `RC6_POST_MODE` inválido | `auto` ou inválido + não-`PRIVATE` → `receipt` (*fail-closed*); `PRIVATE` → `full` | `T003` (`tests/rc6-public-post.test.sh`) |
| Guarda de isolamento `.agent` em modo `receipt` | `.agent` ausente, `.agent` symlink interno a `REPO_ROOT`, arquivo em `.agent` já tracked via `git ls-files` | Desvia relatório para `/tmp/rc6-reports/` (`0700`/`0600`) com aviso em stderr e redige `summary` no `journal` | `T003` (`tests/rc6-public-post.test.sh`) |
| Reexecução `--post` no mesmo PR | `pr-<N>.md` já existe com `[x] Aplicado` e `[-] Recusado` | Append de `## Rodada <K>` preservando intactas resoluções anteriores | `T003` (`tests/rc6-public-post.test.sh`) |
| Escrita em `TMPDIR` / `/tmp` | Symlink pré-plantado no caminho alvo (`JSON_OUT`, fallback, status) | `O_NOFOLLOW`/escrita atômica `0600`; alvo do symlink permanece intacto | `T003` (`tests/rc6-public-post.test.sh`) |
| `setup.sh --private-vault` | Diretório real `.agent`/`plans` pré-existente, ou vault interno/igual a `$PROJECT_PATH` | Aborta com `exit != 0` sem apagar nem sobrescrever dados | `T007` (`tests/setup.test.sh`) |
| `setup.sh` sem remoto Git nem `gh` | Repo local `git init` sem `origin` | Preserva default privado (`.agent/memory/` não ignorada) e emite dica de `--public`/`--private-vault` | `T007` (`tests/setup.test.sh`) |
