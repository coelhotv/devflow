# 004 — Segurança de repositórios públicos no DEVFLOW (RC6, reflect-gate, setup e runbook)

**Feature Directory:** `plans/specs/004-public-repo-security/`
**Created:** 2026-12-15
**Status:** delivered (2026-12-15) · commit `60500fa` em `main`
**Tier:** 2
**Input:** incidente registrado em `plans/rc6-public-pr-security-exposure-2026-12.md` (PR `dosiq-app/dosiq#1005`, 2026-12-15) + auditoria completa do `/devflow` conduzida na mesma sessão. Premissa confirmada pelo operador: `dosiq-app/dosiq` permanece opensource (`PUBLIC`) acoplado ao repositório privado `dosiq-moat`; a solução também deve escalar para futuros projetos públicos usando `/devflow`.

---

## Context

A auditoria do incidente `#1005` e do código do `/devflow` identificou quatro riscos de segurança estruturais ao operar em repositórios públicos:

1. **`ai-review.sh --post` sem consciência de visibilidade e vazamento transversal `dosiq-moat → PR público`:** o RC6 injeta no contexto do revisor `CLAUDE.md`, `RULES_INDEX.md`, `ANTI_PATTERNS_INDEX.md`, `SELECTED MEMORIES`, `DETAIL`, `CON-NNN`/`ADR-NNN` e `spec.md` (que no `dosiq` vivem no repositório privado `dosiq-moat`) e publica inline (`severity`, `pre-existing`, `rule`, `issue`, `causation`, `fix`) e no corpo da review (`summary`, `executive_summary` incluindo `manual_qa`, `product_decisions` e `behavior_deltas`, `test_coverage_alert`, `coverage.not_reviewed` e `orphan` findings) em PRs públicos — inclusive no fallback `gh pr comment`. No PR `#1005`, robôs headless testaram em minutos a URL de ataque publicada no comentário. O risco mais grave é um achado `pre_existing` (código já em produção) ser anunciado publicamente antes do patch.
2. **`reflect-gate.sh` lê dados reais de banco com `service_role`:** `verify_schema()` (`scripts/reflect-gate.sh:196-258`) executa `GET /rest/v1/$tbl?select=$col&limit=1` usando `SUPABASE_SERVICE_ROLE_KEY` (bypass de RLS) e grava os 200 primeiros bytes da linha real em `evidence` → `finding.refutation` → `${TMPDIR:-/tmp}/rc6-<PR>.json` (sem `chmod 600`) e `stdout` (entrando no transcript da sessão do agente). Em aplicações com dados sensíveis/saúde (`dosiq`), isso expõe PII/PHI real desnecessariamente quando `limit=0` valida existência de tabela/coluna sem retornar linhas.
3. **`setup.sh` padrão expõe `.agent/memory/` e `plans/specs/` em repositórios públicos:** `scripts/setup.sh:321` ignora apenas `.agent/sessions/`, `.agent/evolution/` e `.agent/state.json`. Em qualquer projeto público futuro sem o arranjo manual do `dosiq-moat`, `journal/` (que inclui `summary[:500]` do RC6), regras/anti-patterns e specs com `RC-SEC` (`proof:` com comandos de ataque) seriam versionados no Git público.
4. **Ausência de protocolo operacional para repositórios públicos:** não há runbook unificado distinguindo achado em PR novo vs `pre_existing` baixo/médio (local-first + fast-merge) vs `pre_existing` crítico ou relato externo (*GitHub Security Advisory* + *Temporary Private Fork*, incluindo suas limitações reais de ausência de GitHub Actions/Vercel), nem padrão de resolução local em `.agent/reviews/pr-<N>.md`, nem regras de redação defensiva em PR/commit/`CHANGELOG.md`.

---

## Slice Table

| Slice | Scope | Tier | Depends on | POs owned | Why split | PR # |
|---|---|---|---|---|---|---|
| Slice 1 | FR-001..FR-021 (RC6 receipt + relatório privado `.md` + `reflect-gate.sh` `limit=0` + `setup.sh` público/vault + hardening RC-SEC + runbook e skills `/devflow`) | 2 | — | PO-1, PO-2, PO-3, PO-4, PO-5, PO-SEC-1, PO-SEC-2, PO-SEC-3 | Entrega única (default Tier 2; mudanças coesas no mesmo repo `/devflow`) | — |

> Epic-level Success Criteria: `SC-001`..`SC-004` (definidos em `## Success Criteria`).

---

## User Stories

### US1 — `ai-review.sh --post` fail-closed em repositório público (P1)

Como mantenedor de um repositório público que usa `/devflow` e memória privada (`dosiq-moat`), quero que `ai-review.sh --post` publique apenas um recibo mínimo no GitHub quando o repositório for público (ou quando a visibilidade não puder ser confirmada), para não divulgar payloads, vulnerabilidades `pre_existing` nem propriedade intelectual privada em PRs públicos.

**Given** um repositório `PUBLIC` (ou com detecção de visibilidade falhando/indisponível)
**When** `ai-review.sh --post` publica o resultado de uma revisão com achados (inclusive `introduced: false`, `executive_summary.manual_qa`, `test_coverage_alert` e `orphan`)
**Then** o GitHub (API de review ou fallback `gh pr comment`) recebe apenas o recibo mínimo (cabeçalho RC6, cobertura, estado resumido sem indicar vulnerabilidade `pre_existing` nem expor texto de findings, `manual_qa`, `product_decisions`, caminhos críticos ou `not_reviewed`), e zero comentários inline são enviados; em repositório `PRIVATE`, o comportamento `full` atual é preservado.

```po PO-1
slice:    Slice 1
ac:       --post em repo público (ou visibilidade desconhecida) publica apenas recibo mínimo sem inline/detalhes; repo privado preserva modo full
proof:    tests/rc6-public-post.test.sh — cenários PUBLIC com findings (introduced+pre_existing+orphan+manual_qa+test_coverage_alert), visibilidade erro/indisponível (fail-closed), fallback 422 em PUBLIC e PRIVATE (modo full preservado)
expect:   em PUBLIC e erro de visibilidade: payload enviado ao gh tem comments=[] e body não contém issue/causation/fix/manual_qa/product_decisions/not_reviewed/pre-existing; em PRIVATE: comments e body mantêm formato full atual
guard:    todas as suítes em tests/ verdes (incluindo tests/rc6-post-fallback.test.sh, tests/rc6-resilience.test.sh, tests/rc6-executive-and-tests.test.sh, tests/ai-review-no-agent.test.sh e tests/ai-review-paths.sh sem regressão) + shellcheck limpo
boundary: proibido usar classificador heurístico por palavras-chave para decidir o que postar em repo público; proibido adicionar bytes ao prompt RC6_INSTRUCTION
audit:    publicação externa via gh em repo público → quem (ai-review.sh --post), o quê (recibo mínimo vs relatório privado), quando (a cada --post), evidência capturada (payload gravado por fake-gh + stderr anunciando modo receipt e caminho privado)
evidence_class: execution
evidence: tests/rc6-public-post.test.sh (22 passaram, 0 falharam — cenários A..E) + 17/17 suítes de regressão em tests/ verdes (TOTAL_SUITE_FAILS=0) + shellcheck/bash -n limpos
status:   [x] done
```

### US2 — Relatório detalhado privado em `.md` com trilha de resoluções e múltiplas rodadas (P1)

Como operador/agente revisando os achados do RC6 em repositório público, quero que o relatório completo seja salvo em arquivo privado `.md` com campos de resolução por achado e preservação entre rodadas, para auditar e resolver tudo localmente sem expor detalhes no GitHub.

**Given** uma execução do RC6 em repositório público (ou com `RC6_PRIVATE_REPORT_DIR` ativo) que gera achados na 1ª rodada, após o operador/agente registrar resoluções no `.md` (`[x] Aplicado`, `[-] Recusado`, `[!] Pre-existing`) e rodar uma 2ª rodada no mesmo PR
**When** o `--post` grava e atualiza o relatório privado
**Then** o relatório `.agent/reviews/pr-<N>.md` (ou diretório privado configurado) contém todos os achados com ID estável (`F1..Fn`) e bloco `Status`, os artefatos JSON nascem com permissão `0600`, e a 2ª rodada faz *append* de `## Rodada 2` preservando intactas as resoluções da rodada 1.

```po PO-2
slice:    Slice 1
ac:       relatório privado .md grava todos os achados com campo de resolução, preserva resoluções em rodadas subsequentes e protege artefatos JSON com 0600
proof:    tests/rc6-public-post.test.sh — cenário "relatório privado + 2ª rodada + permissões 0600"
expect:   arquivo pr-<N>.md criado em .agent/reviews/ (quando .agent existe e é ignorado ou symlink externo) ou em ${TMPDIR:-/tmp}/rc6-reports/ (0700/0600, com aviso em stderr quando .agent não é seguro) com F1..Fn, tabela/bloco de Status, todas as informações omitidas do PR público; após simular edição de resolução na Rodada 1 e re-rodar, Rodada 1 permanece intacta e Rodada 2 aparece em append; stat dos 3 pontos de escrita JSON (JSON_OUT normal, early-exit sem diff de código e dumps de fallback) indica permissão 0600
guard:    modo --dry-run continua sem mutar PR nem journal; stdout continua sendo estritamente o JSON do veredito
boundary: proibido sobrescrever o arquivo pr-<N>.md apagando resoluções registradas; proibido gravar o relatório privado em .agent/reviews/ sem verificar git check-ignore ou symlink externo (para não vazar em repo público)
evidence_class: execution
evidence: tests/rc6-public-post.test.sh (cenários A, B, F, H — 22 passaram, 0 falharam: pr-42.md em vault, append Rodada 2 preservando [x] Aplicado, desvio 0700/0600, 3 pontos JSON + status 0600 anti-symlink)
status:   [x] done
```

### US3 — `reflect-gate.sh` valida schema sem ler linhas reais de usuários (P1)

Como mantenedor de aplicação com dados reais de saúde/usuários, quero que `reflect-gate.sh` consulte apenas metadados de schema (`limit=0`) sem gravar o corpo da resposta HTTP 200, para impedir vazamento de PII/PHI em arquivos temporários e no transcript do agente.

**Given** um finding da classe `schema` em um repositório com credenciais Supabase configuradas
**When** `reflect-gate.sh` consulta o PostgREST em `verify_schema()`
**Then** a requisição usa `limit=0`, nenhum dado de linha real aparece em `refutation`/`evidence` nem no `stdout`/`JSON_OUT`, enquanto HTTP 200 continua refutando e `42703`/`42501`/`PGRST205` mantêm sua semântica exata.

```po PO-3
slice:    Slice 1
ac:       verify_schema usa limit=0 e nunca grava corpo da resposta HTTP 200 em evidence/refutation
proof:    tests/reflect-schema-privacy.test.sh — servidor/curl falso retornando HTTP 200 com PII sintética no corpo + casos de regressão do reflect-gate.sh (RC6_REFLECT=0 passthrough, RC6_REFLECT=drop, 42703, 42501 e PGRST205)
expect:   requisição observada contém limit=0 (nunca limit=1); em HTTP 200 finding sai refuted=true e o texto da PII sintética NÃO aparece em refutation nem em stdout/stderr; 42703, 42501 e PGRST205 preservam refuted=false; RC6_REFLECT=0 e drop preservam contrato
guard:    suítes autônomas de tests/ continuam verdes (sem depender de scripts/reflect-test.sh, que exige repo dosiq e sai 78 fora dele)
boundary: proibido desativar verify_schema ou fazer HTTP 200 deixar de refutar achados falsos de coluna inexistente
audit:    consulta PostgREST com credencial privilegiada → quem (reflect-gate.sh verify_schema), o quê (consulta schema-only limit=0 sem payload de linha), quando (finding classe schema), evidência (URL capturada e ausência de corpo na saída)
evidence_class: execution
evidence: tests/reflect-schema-privacy.test.sh (20 passaram, 0 falharam: limit=0 verificado em curl.argv, HTTP 200 refuta sem PII sintética em out.json/err.txt, 42703/42501/PGRST205 e RC6_REFLECT=0/drop verdes) + shellcheck exit 0
status:   [x] done
```

### US4 — `setup.sh` protege memória/specs em repos públicos e formaliza *split-repo* (P1)

Como mantenedor que escala o `/devflow` para outros projetos públicos, quero que `setup.sh` ignore `.agent` e `plans` (sem barra final) no `.gitignore` de repositórios públicos, alerte sobre arquivos já rastreados e suporte `--private-vault`, para evitar vazamento acidental de memória, journal e `RC-SEC`.

**Given** um repositório público (detectado via `gh` ou flag `--public`)
**When** `setup.sh` executa (com ou sem `--private-vault <path>`)
**Then** `.gitignore` recebe `.agent` e `plans` sem barra final (ignorando diretórios e symlinks), arquivos já rastreados em `.agent`/`plans` geram alerta explícito, o log avisa sobre memória local-only quando não há vault privado, e `--private-vault <path>` cria/valida os symlinks `.agent` e `plans` de forma idempotente; em repositório privado (`--private`), o `.gitignore` atual permanece inalterado.

```po PO-4
slice:    Slice 1
ac:       setup.sh em repo público ignora .agent e plans sem barra final, alerta sobre tracked files e suporta --private-vault idempotente
proof:    tests/setup.test.sh — novos casos: repo público sem vault (verifica git check-ignore em dir e symlink), repo público com arquivo já tracked em .agent/ (verifica alerta), repo público com --private-vault (verifica symlinks + rerun idempotente), --private-vault sobre .agent diretório real não-symlink (recusa com erro claro sem sobrescrever), e repo sem remoto/gh (preserva default privado + dica de --public/--private-vault)
expect:   git check-ignore confirma que symlink .agent e diretório .agent são ignorados em repo público; alerta explícito aparece quando git ls-files encontra arquivo tracked; --private-vault cria symlinks válidos e rerun não sobrescreve conteúdo; diretório real pré-existente aborta com exit != 0 sem apagar dados; repo sem remoto mantém memory/ não ignorada e imprime dica
guard:    todos os casos pré-existentes de tests/setup.test.sh (PO-1..3 da spec 002) continuam 100% verdes
boundary: proibido usar .agent/ ou plans/ com barra final no .gitignore de repo público (falha em symlinks); proibido quebrar idempotência de rerun sobre memória existente ou sobrescrever diretório real em --private-vault
evidence_class: execution
evidence: tests/setup.test.sh (32 passaram, 0 falharam: 19 casos spec 002 + 13 checks spec 004 incluindo --public, git check-ignore em dir/symlink, tracked alert, --private-vault idempotente, recusa de dir real e default privado sem remoto) + shellcheck exit 0
status:   [x] done
```

### US5 — Runbook operacional e alinhamento das skills do `/devflow` (P2)

Como operador ou agente atuando em repositório público, quero um runbook operacional objetivo e skills alinhadas sobre como tratar achados de segurança (PR novo, `pre_existing` baixo/médio, `pre_existing` crítico via Security Advisory, resoluções locais e redação defensiva), para operar de forma consistente sem adicionar overhead ao prompt do RC6.

**Given** um operador ou agente operando o `/devflow` em repositório público
**When** consulta `references/public-repo-security-ops.md` e as skills (`skills/devflow-code/SKILL.md`, `skills/devflow-ceremony/SKILL.md`, `SKILL.md`)
**Then** encontra a árvore de decisão dos 3 cenários (incluindo limitações reais do *Temporary Private Fork* como ausência de GitHub Actions/Vercel), o protocolo de resolução em `.agent/reviews/pr-<N>.md`, regras de redação defensiva (PR/commit/`CHANGELOG.md`) e o setup de *Private Vulnerability Reporting*.

```po PO-5
slice:    Slice 1
ac:       runbook operacional e skills do /devflow documentam os 3 cenários de segurança em repo público, resolução em .agent/reviews/ e redação defensiva
proof:    scripts/skill-comply.sh (--measure e --classify, equivalentes às linhas 12-24 de tests/skill-comply.test.sh) durante C4 + bash tests/skill-comply.test.sh completo em worktree limpo pós-commit + verificação de presença das seções obrigatórias em references/public-repo-security-ops.md e referências em skills/devflow-code/SKILL.md e skills/devflow-ceremony/SKILL.md
expect:   skill-comply --measure/--classify passam em C4 e tests/skill-comply.test.sh passa 100% em worktree limpo pós-commit; runbook contém os 3 cenários, limitações do Temporary Private Fork, setup de Private Vulnerability Reporting, formato de resolução em .agent/reviews/pr-<N>.md e regras de redação defensiva
guard:    contagem de bytes de RC6_INSTRUCTION em scripts/ai-review.sh permanece inalterada (delta = 0 bytes); demais suítes de tests/ verdes
boundary: proibido adicionar instruções de higiene ao prompt RC6_INSTRUCTION; proibido depender de scripts/verify-split.sh (aposentado em 2026-09-05)
evidence_class: execution
evidence: tests/skill-comply.test.sh (10 passaram, 0 falharam em worktree limpo pós-commit 60500fa) + RC6_INSTRUCTION=7357 B (delta 0) + references/public-repo-security-ops.md e skills/devflow-{code,ceremony}/SKILL.md verificados + 18/18 suítes em tests/ verdes
status:   [x] done
```

---

## Functional Requirements

- **FR-001** `ai-review.sh --post` consulta visibilidade do repositório via `gh repo view --json visibility -q .visibility` (com override explícito `RC6_POST_MODE=auto|receipt|full`, default `auto`).
- **FR-002** Em `RC6_POST_MODE=auto`, visibilidade `PUBLIC` **ou** qualquer falha/retorno inesperado da consulta entra em modo `receipt` (*fail-closed*). Apenas `PRIVATE` confirmado (ou override explícito `RC6_POST_MODE=full`) publica modo `full`.
- **FR-003** O modo `receipt` publica no PR (tanto na API de review quanto no fallback `gh pr comment`) apenas cabeçalho `## 🤖 RC6 — Independent AI Review` (preservando compatibilidade com `tests/rc6-post-fallback.test.sh:109` e provável âncora do `ai-review-gate.yml`), engine, cobertura (`full`/`partial`, chunks revisados/planejados), contagens apenas de `introduced` (`Introduced: Xc/Yh/Zm/Wl`, opção 2A) e aviso genérico de relatório privado, sem expor findings inline, `issue`, `causation`, `fix`, `summary`, `executive_summary` (`manual_qa`, `product_decisions`, `behavior_deltas`, `risk_reason`, `user_impact`), `test_coverage_alert`, lista `not_reviewed`, contagens `total` nem indicação de vulnerabilidade `pre_existing`.
- **FR-004** No modo `receipt` (e configurável via `RC6_PRIVATE_REPORT_DIR`), o relatório completo é gravado em Markdown em `<private_dir>/pr-<N>.md`: só grava em `.agent/reviews/pr-<N>.md` se `.agent` existir **E** (`git check-ignore -q .agent` **ou** `.agent` for symlink apontando para fora de `REPO_ROOT` **ou** `RC6_PRIVATE_REPORT_DIR` estiver explícito); caso contrário, cai para `${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md` (`0700`/`0600`) com aviso alto em stderr. Contém resumo executivo, cobertura, alerta de testes e cada finding `F1..Fn` com bloco `Status: [ ] Pendente` para trilha de resoluções.
- **FR-005** Reexecutar `--post` no mesmo PR em modo `receipt` preserva o conteúdo anterior de `pr-<N>.md` (incluindo resoluções já marcadas pelo agente/operador) e acrescenta nova seção `## Rodada <K> (<sha> · <timestamp>)`.
- **FR-006** `$JSON_OUT` nos 3 pontos de escrita de `scripts/ai-review.sh` (`:177` early-exit sem código revisável, `:2312` gravação final sem depender de `cp` sobre arquivo permissivo, e `:2555`/`:2580` dumps de fallback), `RC6_STATUS_PATH` (`engine-core.sh:444`) e relatórios gravados em diretório temporário nascem com permissão restrita (`0600` para arquivos, `0700` para diretórios criados em `/tmp`).
- **FR-007** `RC6_INSTRUCTION` em `scripts/ai-review.sh` mantém 0 bytes de acréscimo (nenhum overhead de prompt).
- **FR-008** `scripts/reflect-gate.sh` (`verify_schema`) consulta o PostgREST com `limit=0` (nunca `limit=1`) e nunca inclui o corpo da resposta HTTP 200 em `evidence` / `finding.refutation`.
- **FR-009** `scripts/setup.sh` detecta se o repositório-alvo é público (via `gh repo view --json visibility`, com override `--public` / `--private`). Assimetria intencional em relação ao `ai-review.sh --post`: em `setup.sh`, visibilidade desconhecida (sem remoto Git ou sem `gh`) preserva o default atual (`.agent/memory/` versionado, compatível com `tests/setup.test.sh:92`) e imprime dica de `--public`/`--private-vault`; o modo público ativa quando `gh repo view` confirmar `PUBLIC`, ou via `--public`, ou implicitamente quando `--private-vault` for passado.
- **FR-010** Em repositório público, `setup.sh` adiciona `.agent` e `plans` **sem barra final** ao `.gitignore` (cobrindo diretórios e symlinks), preservando as entradas existentes e sem alterar o comportamento em repositório privado.
- **FR-011** Em repositório público, `setup.sh` verifica `git ls-files .agent plans` e emite aviso explícito caso já existam arquivos rastreados pelo Git, além de avisar sobre memória local-only quando nenhum vault privado está configurado.
- **FR-012** `setup.sh` oferece flag opcional `--private-vault <path>` (e `--private-vault=<path>`, via parsing `while [ $# -gt 0 ]`), executada **antes** do `mkdir -p "$AGENT_DIR/..."`, que cria/valida a estrutura no repositório privado de destino e cria symlinks `.agent` e `plans` no repositório-alvo de forma idempotente; se `$PROJECT_PATH/.agent` ou `$PROJECT_PATH/plans` já existir como diretório real não-symlink, recusa com erro claro (`exit != 0`) sem apagar nem sobrescrever (preservando INV-1 da spec 002).
- **FR-013** Criar o runbook `references/public-repo-security-ops.md` cobrindo os 3 cenários (PR novo, `pre_existing` baixo/médio local-first + fast-merge, `pre_existing` crítico ou relato externo via GitHub Security Advisory + Temporary Private Fork com suas limitações de CI/Vercel), setup de *Private Vulnerability Reporting*, protocolo de resolução em `.agent/reviews/pr-<N>.md` e regras de redação defensiva.
- **FR-014** Atualizar `skills/devflow-code/SKILL.md` (seção RC6 e integração com revisão) e `skills/devflow-ceremony/SKILL.md` (seção RC-SEC) + `SKILL.md` (se aplicável ao split) para referenciar o modo `receipt`, `.agent/reviews/pr-<N>.md`, STOP + disclosure privado em `pre_existing` e `references/public-repo-security-ops.md`.
- **FR-015** O comentário `receipt` mantém compatibilidade com o gate de CI do projeto consumidor (`ai-review-gate.yml`), sujeita à confirmação do marcador exato no `[NEEDS CLARIFICATION]` antes do C-mode.
- **FR-016** A persistência local (`events.jsonl` e `journal/YYYY-WWW.jsonl`) continua funcionando normalmente após `--post` em modo `receipt` (e em split-repo como o `dosiq`, continua gravando dentro do `.agent/memory/` privado no `dosiq-moat`).
- **FR-017** `scripts/reflect-gate.sh` (`verify_schema`) lê `.env.local` via parser estático `KEY=VALUE` (sem shell `source`/`.`), passa `apikey` e `Authorization` ao `curl` fora da linha de comando (`-K -` ou arquivo `0600` em `$WORK`), força `--max-redirs 0` (impede envio da `service_role` key em redirect) e nunca despeja corpo HTTP cru em `evidence` nos casos `4xx`/`5xx`/`*` (apenas código HTTP e código estruturado PostgREST conhecido: `42703`, `42501`, `PGRST205`, `PGRST200`).
- **FR-018** `scripts/ai-review.sh` valida o número do PR como estritamente numérico (`^[0-9]+$`), rejeitando com `exit 2` qualquer valor como `1/../../x` que hoje passa pelo glob `[0-9]*` (`ai-review.sh:124`).
- **FR-019** No modo `receipt` (decisão **2A** aprovada pelo operador), o comentário público no PR mantém apenas contagens de `introduced` (`Introduced: Xc/Yh/Zm/Wl`), **não** publica `total` nem `pre_existing` (evita o oráculo `total - introduced = pre_existing`), **não** publica `coverage.selector.reason` (stderr do seletor pode vazar caminho/regra privada) e consulta visibilidade no mesmo `:owner/:repo` alvo do `gh api` (ex.: `gh api repos/:owner/:repo --jq .visibility` em `REPO_ROOT`). *(Sujeito apenas ao contrato do `ai-review-gate.yml` no `dosiq`.)*
- **FR-020** Artefatos gravados em `${TMPDIR:-/tmp}` (`JSON_OUT`, dumps de fallback `rc6_review_pr<N>.json`, `RC6_KEEP_PREAMBLE_PATH`, `RC6_STATUS_PATH` e `/tmp/rc6-reports/`) usam escrita atômica ou `O_NOFOLLOW` com permissão `0600` (e diretório `0700`), impedindo ataques de symlink em `/tmp` e eliminando a janela `0644 → chmod 0600`.
- **FR-021** A guarda de segurança de `.agent` em modo `receipt` (E6/S4b/S6) valida `realpath(.agent)` + `git ls-files`: só aceita `.agent` como destino privado se `realpath(.agent)` estiver **fora** de `realpath(REPO_ROOT)` e não rastreado, **ou** se estiver dentro de `REPO_ROOT`, não rastreado (`git ls-files .agent` vazio) e ignorado (`git check-ignore`). A gravação de `journal/YYYY-WWW.jsonl` continua sempre ativa; se `.agent` não atender essa guarda em repo público (caso residual), o relatório cai para `/tmp/rc6-reports/` **e** o campo `summary` no `journal` é gravado como `"(redacted — public repo without isolated .agent)"`. Além disso, `setup.sh --private-vault <path>` recusa vault cujo `realpath` esteja dentro de `$PROJECT_PATH` (ou seja igual a `$PROJECT_PATH`) e alerta se `gh` indicar que o próprio vault é `PUBLIC`.

---

## Edge Cases

1. **Symlink `.agent` / `plans` no `.gitignore`:** `.agent/` (com barra final) não casa symlinks (`120000`) no Git; apenas `.agent` e `plans` (sem barra final) ignoram ambos (diretórios reais e symlinks).
2. **Arquivos já rastreados antes do `setup.sh`:** `.gitignore` não remove entradas do índice Git; `setup.sh` precisa detectar via `git ls-files` e alertar explicitamente.
3. **`gh` ausente ou falha de rede/auth no `gh repo view` durante `--post`:** em `RC6_POST_MODE=auto`, qualquer falha trata como `PUBLIC` (*fail-closed* → `receipt`), nunca *fail-open* para `full`.
4. **Regressão no mock `fake-gh` de `tests/rc6-post-fallback.test.sh`:** o teste atual falha com `exit 9` para subcomandos `gh` desconhecidos; quando `ai-review.sh --post` passar a chamar `gh repo view`, o fixture desse teste precisará responder `repo view` (mantendo os 3 cenários A/B/C verdes).
5. **Fallback `gh pr comment` em modo `receipt`:** se a API de reviews retornar HTTP 422, o fallback `gh pr comment` deve postar o **mesmo corpo mínimo `receipt`**, nunca vazar findings.
6. **2ª rodada do RC6 no mesmo PR:** `pr-<N>.md` já existe com resoluções `[x]`/`[-]`; a 2ª rodada deve fazer *append* preservando a rodada 1 e identificando cada rodada sem colidir IDs (`R2-F1` ou seção dedicada).
7. **PostgREST com `limit=0` sob `42501` / `42703` / `PGRST205`:** `limit=0` retorna `200 []` quando a coluna existe com permissão, `400` (`42703`) quando a coluna não existe e `401/403` (`42501`) quando falta grant; manter o invariante assimétrico do `reflect-gate.sh` (só `200` refuta).
8. **Repo público sem `.agent/` seguro (ex.: rodando RC6 fora do setup padrão ou com `.agent/` não ignorado):** se `.agent` não existir, ou existir em repo público sem ser ignorado pelo Git nem symlink para fora do worktree (`REPO_ROOT`), o relatório privado cai em `${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md` (criado com `0700`/`0600`) com aviso alto em stderr — nunca grava dentro de um `.agent/` público versionável.
9. **`setup.sh` sem remoto Git ou sem `gh`:** preserva o default privado atual (`.agent/memory/` versionado, mantendo `tests/setup.test.sh:92` verde) e emite dica explícita sobre `--public` e `--private-vault`.
10. **`setup.sh --private-vault` sobre `.agent` ou `plans` já existente como diretório real:** aborta com erro claro (`exit != 0`) sem apagar nem sobrescrever dados existentes.
11. **`tests/skill-comply.test.sh:25` em worktree com diff em `skills/`:** a asserção `git diff --quiet -- skills/` falha antes do commit; durante C4 validar via `scripts/skill-comply.sh --measure/--classify` e rodar `tests/skill-comply.test.sh` completo após commit.

---

## Key Entities

- **`VisibilityDecision`:** `{ visibility: "PUBLIC" | "PRIVATE" | "UNKNOWN", post_mode: "receipt" | "full", source: "gh" | "env_override" | "fail_closed" }`
- **`ReceiptComment`:** comentário público mínimo postado no PR (`header`, `engine`, `coverage_summary`, `status_label`, `private_report_hint`), sem qualquer texto gerado pelo LLM sobre findings, regras ou arquivos.
- **`PrivateReviewReport`:** artefato `.md` persistente em `.agent/reviews/pr-<N>.md` (ou diretório privado temporário `0700`) contendo rodadas datadas, resumo executivo, cobertura e lista de findings.
- **`FindingResolution`:** bloco estruturado sob cada finding no `.md` privado (`status: [ ] Pendente | [x] Aplicado | [-] Recusado | [!] Pre-existing`, `commit`, `nota`/`referência`).

---

## Success Criteria

- **SC-001** 100% dos ACs com PO fechada (`status [x]`) ao fim do C-mode.
- **SC-002** Toda a suíte de regressão em `tests/` (incluindo `tests/skill-comply.test.sh` em worktree limpo) + `shellcheck` passam sem regressão.
- **SC-003** Zero bytes adicionados ao prompt `RC6_INSTRUCTION` em `scripts/ai-review.sh`.
- **SC-004** *(validação de campo pós-merge, não bloqueia fechamento da spec)*: no próximo PR real no `dosiq`, `ai-review.sh --post` publica apenas o recibo mínimo, passa no `ai-review-gate.yml` e grava o relatório completo em `dosiq-moat` via `.agent/reviews/pr-<N>.md`.

---

## Non-Goals

1. **Não implementar classificador heurístico/LLM de "achado de segurança?" no `--post` em repo público.** Um único falso negativo (authz, race, lógica de negócio, ou citação de regra privada do `dosiq-moat`) expõe vulnerabilidade ou propriedade intelectual em PR público; o modo `receipt` *fail-closed* elimina a classe inteira de erro.
2. **Não adicionar regras de higiene de segurança ao prompt `RC6_INSTRUCTION`.** O preâmbulo já opera perto do teto de ~79.6K tokens do `agy` e instruções de prompt não são barreira determinística; a proteção fica 100% no código determinístico do `--post`.
3. **Não abrir PRs ou Issues automáticas no repositório `dosiq-moat` para cada PR rotineiro do `dosiq`.** `dosiq-moat` não possui o diff de código (não há ancoragem inline) e abrir PR por PR dobraria a cerimônia de merge; o histórico rotineiro fica em `.agent/reviews/pr-<N>.md` e apenas `pre_existing` críticos/altos viram Issue privada ou Security Advisory.
4. **Não alterar arquivos fora do repositório `~/SKILLS/devflow` nesta spec** (como `dosiq/.github/workflows/ai-review-gate.yml`, configurações do GitHub no `dosiq` ou skills externas em `~/.gemini/config/skills/{deliver-sprint,check-review}`). São mapeados como dependências/follow-ups explícitos para manter a entrega autocontida no `/devflow`.

---

## Invariants

- **INV-1 · Fail-closed em visibilidade.** Em `RC6_POST_MODE=auto`, ausência de prova positiva de `PRIVATE` nunca publica conteúdo `full` no GitHub.
- **INV-2 · Zero dado real de banco na reflexão.** `reflect-gate.sh` nunca solicita linhas (`limit=0`) e nunca persiste corpo de resposta HTTP 200 em evidências, logs ou JSON.
- **INV-3 · Zero vazamento de memória privada para PR público.** No modo `receipt`, nenhum campo gerado a partir do contexto privado (`.agent/`, `plans/specs/`, `CLAUDE.md`) vai no corpo ou nos comentários do PR.
- **INV-4 · Resoluções são append-only entre rodadas.** Uma nova rodada do RC6 nunca apaga nem sobrescreve resoluções já registradas em `.agent/reviews/pr-<N>.md`.
- **INV-5 · Prompt budget intacto.** Esta spec não aumenta o tamanho de `RC6_INSTRUCTION` nem regride o orçamento de preâmbulo da spec `080`.

*(Nota de promoção: `INV-1`, `INV-2` e `INV-3` são candidatos a promoção para `CON-NNN` caso o `/devflow` passe a manter catálogo de contratos próprio.)*

---

## Assumptions / Open Questions

- **A-1** Em projetos split-repo como o `dosiq`, `.agent/` é symlink para o repositório privado (`dosiq-moat`), portanto `.agent/reviews/` herda automaticamente privacidade e versionamento no vault privado.
- **A-2** O modo `receipt` continua compatível com o fluxo de `events.jsonl` e `journal/YYYY-WWW.jsonl` no `--post`.
- **Resolvido no Planning (2026-12-15) — contrato do `ai-review-gate.yml` no `dosiq`:** verificado diretamente em `dosiq-app/dosiq/.github/workflows/ai-review-gate.yml` (SHA `4f252a62`, linhas 73 e 96). O workflow exige a substring `'RC6 — Independent AI Review'` no corpo da review e extrai as contagens pela regex `/\*\*Introduced:\*\*\s*(\d+)\s*critical\s*·\s*(\d+)\s*high/`. O formato do modo `receipt` (opção `2A`) em `contracts/public-post-receipt.md` atende 100% sem alterações no `dosiq`.
- **Resolvido no Planning (2026-12-15) — skills externas `deliver-sprint` e `check-review`:** vivem em `~/.gemini/config/skills/` (fora de `~/SKILLS/devflow`) e permanecem fora desta spec (`Non-Goal 4`), registradas como follow-up opcional pós-entrega em `plan.md` (`## External Follow-ups`).

---

## Ceremony: eng-review (RC3 · 2026-12-15)

### Posição inicial — RC3 · 2026-12-15
- **Posição:** o desenho central (modo `receipt` *fail-closed* + `.agent/reviews/pr-<N>.md` + `limit=0` + `setup.sh` público) é sólido e resolve o risco na camada certa, mas a spec precisava de leitura de código para fechar armadilhas em testes existentes, permissões e fallback de diretório privado.
- **Três razões mais fortes:** `ai-review.sh --post` tem 2 caminhos de envio (`gh api` e fallback `gh pr comment`) e 3 caminhos de escrita de JSON · `setup.sh` tem contrato de idempotência e testes em diretórios sem remoto (`tests/setup.test.sh`) · `PO-5` e `PO-3` citavam verificadores cujo comportamento real no repo não tinha sido conferido em código.
- **Maior risco do caminho preferido:** gravar `.agent/reviews/pr-<N>.md` num repo público cujo `.agent/` não seja ignorado (nem symlink externo) transformaria o relatório privado em arquivo pronto para vazar num `git add .`.

### Fluxo de decisão e fronteiras de confiança (ASCII)

```
1) ai-review.sh --post
   RC6_POST_MODE (auto|receipt|full)
     ├─ "full" or (auto & gh=PRIVATE) ──▶ [full] gh api /reviews (+ inline) ─(422)─▶ gh pr comment (full)
     └─ "receipt" or (auto & PUBLIC|ERR) [fail-closed]
          ├─ .agent existe & (git check-ignore .agent OR symlink fora de REPO_ROOT OR RC6_PRIVATE_REPORT_DIR)
          │    ├─ SIM ──▶ .agent/reviews/pr-<N>.md (append Rodada K; preserva resoluções)
          │    └─ NÃO ──▶ ${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md (dir 0700, file 0600, aviso stderr)
          └─ gh api /reviews (body receipt mínimo, comments=[]) ─(422)─▶ gh pr comment (mesmo body receipt)

2) reflect-gate.sh verify_schema
   GET /rest/v1/$tbl?select=$col&limit=0 (service_role / anon)
     ├─ HTTP 200 ──▶ REFUTED (sem $body na evidência/stdout)
     └─ 42703 | 42501 | PGRST205 | 000 ──▶ INCONCLUSIVE/UNAVAILABLE (finding passa)

3) setup.sh
   [--public | --private | --private-vault <path>] ou gh repo view
     ├─ PRIVATE ou sem remoto/gh ──▶ preserva default atual (memory versionada) + dica --public/--private-vault
     └─ PUBLIC (ou --public ou --private-vault)
          ├─ antes do mkdir -p: se --private-vault, cria/valida symlinks .agent e plans (recusa dir real)
          ├─ .gitignore += .agent, plans (sem barra final; cobre symlinks)
          └─ git ls-files .agent plans != vazio ──▶ alerta explícito
```

### Achados (lidos no código, não presumidos)

| # | Sev | Achado (verificado no código) | Decisão |
|---|---|---|---|
| E1 | alta | `scripts/verify-split.sh:4-15` foi **aposentado em 2026-09-05** (`NAO E GATE`) e falha em qualquer edição legítima em `skills/`. Mantê-lo em `PO-5` e `SC-002` tornaria a spec insatisfatível por construção. | Remover `scripts/verify-split.sh` de `PO-5` e `SC-002`. |
| E2 | alta | `tests/skill-comply.test.sh:25` executa `git diff --quiet -- skills/` e falha em worktree sujo antes do commit. | Em `PO-5`, validar durante C4 com `scripts/skill-comply.sh --measure/--classify` (linhas 12–24) e rodar `tests/skill-comply.test.sh` completo em worktree limpo pós-commit (Edge Case 11). |
| E3 | alta | `tests/setup.test.sh:92` asserta que `memory/ NAO e ignorada` em repo local recém-criado com `git init` sem remoto nem `gh`. Um `setup.sh` *fail-closed* para público quebraria o contrato existente. | Assimetria intencional (FR-009, Edge Case 9): `ai-review.sh --post` é *fail-closed* (`UNKNOWN → receipt`), enquanto `setup.sh` sem remoto/gh preserva default privado + dica de `--public`/`--private-vault`. |
| E4 | alta | `scripts/reflect-test.sh:52-58` exige `packages/core/src/utils/doseUnit.ts` (repositório `dosiq`) e sai com `exit 78` fora dele. | Remover dependência implícita de `reflect-test.sh` em `PO-3` e cobrir regressão completa do `reflect-gate.sh` (`0`, `drop`, `42703`, `42501`, `PGRST205`, `200`) dentro do próprio `tests/reflect-schema-privacy.test.sh`. |
| E5 | média | `scripts/ai-review.sh` escreve JSON em 3 pontos (`:177` early-exit sem diff, `:2312` `cp "$MERGED" "$JSON_OUT"`, `:2555/:2580` dumps de fallback) + `RC6_STATUS_PATH` (`engine-core.sh:444`). Além disso, `cp` sobre arquivo existente preserva permissões antigas. | `FR-006` e `PO-2` cobrem todos os 3 pontos de escrita JSON + `RC6_STATUS_PATH` com criação segura/chmod `0600`. |
| E6 | média | Gravar em `.agent/reviews/pr-<N>.md` apenas porque `.agent` existe vazaria o relatório se um repo público tiver `.agent/` ainda não ignorado pelo Git. | `FR-004` e `PO-2` exigem `.agent` ignorado (`git check-ignore -q .agent`) OU symlink resolvendo para fora de `REPO_ROOT` (ou `RC6_PRIVATE_REPORT_DIR` explícito); senão cai para `/tmp/rc6-reports/` (`0700`/`0600`) com aviso alto. |
| E7 | média | `scripts/setup.sh:17-24` usa `for a in "$@"` (não aceita flag com argumento separado `--private-vault <path>`) e `mkdir -p "$AGENT_DIR/..."` (`:36-56`) roda antes de qualquer symlink. | `FR-012` especifica `while [ $# -gt 0 ]` (`--private-vault <path>` e `=`), execução **antes** do `mkdir -p`, e recusa segura (`exit != 0`) se `.agent`/`plans` já existir como diretório real não-symlink. |
| E8 | média | `tests/rc6-post-fallback.test.sh:73` falha com `exit 9` em subcomandos `gh` desconhecidos, e `:109` asserta `'RC6 — Independent AI Review'` no corpo do `gh pr comment`. | Edge Case 4 mapeado + `FR-003` preserva o cabeçalho `## 🤖 RC6 — Independent AI Review` no modo `receipt` (compatível com o teste e provável âncora do `ai-review-gate.yml`). |
| E9 | baixa | Criar `.agent/reviews/` dentro de `setup.sh` ou em repo privado sem uso poluiria árvores limpas. | Criação sob demanda apenas quando `ai-review.sh --post` gravar o relatório privado em modo `receipt` (ou `RC6_PRIVATE_REPORT_DIR`). |

### Guard calibration
- **PO-1 e PO-2:** mantidos em **Tier 2 full** (toda a suíte `tests/` + `shellcheck` + `tests/ai-review-paths.sh` sem regressão) — alto raio de impacto no caminho `--post` e persistência do RC6.
- **PO-3:** calibrado para **Tier 2 full autônomo** (`tests/reflect-schema-privacy.test.sh` cobrindo regressão completa de `reflect-gate.sh` sem depender do repo `dosiq`, + demais testes de `tests/`).
- **PO-4:** mantido em **Tier 2 full** (`tests/setup.test.sh` inteiro, preservando PO-1..3 da spec 002 byte-a-byte).
- **PO-5:** calibrado com guarda de **0 bytes** em `RC6_INSTRUCTION` + `scripts/skill-comply.sh --measure/--classify` em C4 + `tests/skill-comply.test.sh` completo pós-commit (removido o gate aposentado `verify-split.sh`).
- *(Nenhum Guard foi rebaixado; `PO-3` e `PO-5` foram corrigidos para deixar de ser insatisfatíveis.)*

### Complexity Check
- **Arquivos tocados:** 6 arquivos de produção/documentação (`scripts/ai-review.sh`, `scripts/reflect-gate.sh`, `scripts/setup.sh`, `references/public-repo-security-ops.md`, `skills/devflow-code/SKILL.md`, `skills/devflow-ceremony/SKILL.md`) + 4 arquivos de teste (`tests/rc6-public-post.test.sh`, `tests/reflect-schema-privacy.test.sh`, `tests/setup.test.sh`, `tests/rc6-post-fallback.test.sh`) = **10 arquivos totais** (0 serviços/classes novos; `TODOS.md` inexistente no repo).
- Como o total com testes ultrapassa o limiar de 8 arquivos do Complexity Check, registrar as opções para decisão do operador:
  - **Opção A — Manter Slice único (recomendado):** os 6 arquivos de produção são pequenos e autocontidos, com 0 infra nova; manter o runbook junto evita uma 2ª sessão/PR.
  - **Opção B — Fatiar em 2 slices:** Slice 1 com os 3 scripts + testes (7 arquivos) e Slice 2 com runbook + skills (3 arquivos).
- **Decisão do operador (2026-12-15):** **Opção A — Slice único.**

### Síntese
A leitura direta do código alterou pontos concretos em relação à posição inicial:
1. Descobriu **2 gates insatisfatíveis** na spec original (E1 `verify-split.sh` aposentado e E4 `reflect-test.sh` dependente do `dosiq`) e **1 armadilha de C4** (E2 `skill-comply.test.sh:25` exigindo `skills/` limpo).
2. Fechou **1 brecha de segurança real** no desenho original (E6: `.agent/reviews/` só recebe relatório quando `.agent` é ignorado ou symlink externo).
3. Definiu a assimetria correta de visibilidade desconhecida entre `ai-review.sh --post` (*fail-closed*) e `setup.sh` (preserva default privado sem remoto — E3).

*(Passo 0b opcional em Tier 2: o operador pode rodar `~/SKILLS/devflow/scripts/second-opinion.sh --artifact spec --spec-dir plans/specs/004-public-repo-security` se desejar voz fria independente antes do Planning.)*

---

## Ceremony: security-review (RC-SEC · 2026-12-15)

### Posição inicial — RC-SEC · 2026-12-15
- **Posição:** mesmo após a RC3, a superfície de segurança da Spec 004 ainda tinha vulnerabilidades locais e de contorno no código existente (`reflect-gate.sh` executando `.env.local` e expondo `service_role` em `ps`, glob `[0-9]*` aceitando path traversal em `PR`, symlink follow em `/tmp`, oráculo de `pre_existing` via contagens no `receipt` e vazamento de `summary` no `journal` quando `.agent` não é isolado).
- **Três razões mais fortes:** `reflect-gate.sh` manipula `SUPABASE_SERVICE_ROLE_KEY` (acesso irrestrito a PHI/PII sem RLS) sobre texto produzido por LLM a partir de diff não confiável · o comentário `receipt` vai a um repositório público monitorado por bots em minutos · arquivos em `/tmp` e symlinks `.agent`/`--private-vault` cruzam fronteira entre dados públicos e privados.
- **Maior risco do caminho que eu prefiro:** tornar o `receipt` restrito antes de confirmar o contrato do `ai-review-gate.yml` do `dosiq` poderia quebrar o gate de CI se ele exigir algum campo específico — por isso S2 foi levado a decisão do operador (aprovada a opção **2A**: só `introduced`, sem `total`/`pre_existing`/`selector.reason`).

### Classificação de dados e fronteiras de confiança

| Fluxo / Artefato | Classificação | Fronteira | Controle principal |
|---|---|---|---|
| Comentário `receipt` no PR público | **Público** | Local → GitHub público | Zero dados derivados de diff/LLM/regras/contagens `pre_existing` |
| `.agent/reviews/pr-<N>.md`, `JSON_OUT`, `journal/` | **Confidencial / Interno** | Worktree → Vault privado ou `/tmp` `0700`/`0600` | `realpath` + `git ls-files` + `O_NOFOLLOW` `0600` |
| PostgREST em `reflect-gate.sh` (`SUPABASE_SERVICE_ROLE_KEY`) | **Regulado (PHI/PII — LGPD)** | Banco produção/staging → script local | `limit=0` (minimização na fonte), header fora de argv, `--max-redirs 0`, sem `$body` |
| `.env.local` e argumento `$PR` | **Entrada / Config sensível** | Repo/CLI → shell/Python | Parser estático `KEY=VALUE` (sem `source`); `$PR` restrito a `^[0-9]+$` |

### Achados de segurança (lidos no código, não presumidos)

| # | Superfície · Risco específico | Sev | Controle concreto | Status |
|---|---|---|---|---|
| **S1** | `scripts/reflect-gate.sh:204-205, 241-257`: (a) `. "$env_file"` executa código shell arbitrário se `.env.local` contiver sintaxe/payload malicioso; (b) `curl -H "apikey: $key" -H "Authorization: Bearer $key"` expõe `SUPABASE_SERVICE_ROLE_KEY` em `ps aux`; (c) ausência de `--max-redirs 0` permite envio da chave em redirect 3xx; (d) ramos `400\|404/*` (`:253`) e `*` (`:256`) ainda despejam `$body` cru (até 200B) em `evidence`. | **Critical** | Parser estático `KEY=VALUE` em Python, headers via `-K -` ou arquivo `0600` em `$WORK`, `--max-redirs 0`, e remover `$body` cru de todos os ramos (`FR-017`, `PO-SEC-1`). | **Aprovado** (operador, 2026-12-15) |
| **S2** | `scripts/ai-review.sh:2442-2503` (modo `receipt`): publicar contagens `introduced` + `total` cria oráculo matemático (`total - introduced = pre_existing`) anunciando vulnerabilidades críticas em produção; `coverage.selector.reason` (`:2443`) despeja stderr do seletor (pode conter caminho/regra privada); e `gh repo view` vs `gh api repos/:owner/:repo` podem divergir sob múltiplos remotes. | **High** | No modo `receipt`, manter apenas contagens de `introduced`, omitindo `total`, `pre_existing` e `selector.reason`, e consultar visibilidade via `gh api repos/:owner/:repo --jq .visibility` em `REPO_ROOT` (`FR-019`, `PO-SEC-2`). | **Aprovado (opção 2A)** (operador, 2026-12-15) |
| **S3** | `scripts/ai-review.sh:174, 1423, 2555, 2580` e `engine-core.sh:444`: nomes previsíveis em `/tmp` (`rc6-<PR>.json`, `rc6_review_pr<N>.json`, `rc6_preamble.txt`, `rc6-status-$$.jsonl`) gravados com `open(dump, "w")` seguem symlinks pré-existentes em `/tmp` e criam janela `0644 → 0600`. | **High** | Escrita atômica / `O_NOFOLLOW` `0600` (e diretório privado `0700` em `/tmp` quando fallback) (`FR-020`, `PO-SEC-3`). | **Aprovado** (operador, 2026-12-15) |
| **S4** | `scripts/ai-review.sh:124` + guarda E6: (a) `case "$a" in [0-9]*) PR="$a"` casa `"1/../../evil"`, permitindo path traversal em `pr-<PR>.md`, `rc6-<PR>.json` e injeção de caminho na URL do `gh api`; (b) checar apenas `[ -L .agent ]` ou `git check-ignore` sem `realpath` e `git ls-files` falha se `.agent` for symlink apontando para dentro de `REPO_ROOT` ou se um arquivo em `.agent/reviews/` já estiver rastreado. | **High** | Validar `PR` como `^[0-9]+$` (`exit 2` caso contrário) e validar `realpath(.agent)` + `git ls-files` (`FR-018`, `FR-021`, `PO-SEC-2`, `PO-SEC-3`). | **Aprovado** (operador, 2026-12-15) |
| **S5** | `scripts/setup.sh` (`--private-vault <path>`): se `<path>` apontar para diretório dentro de `$PROJECT_PATH` (ou para um repositório Git público), os symlinks `.agent` e `plans` vazariam memória/specs no próprio repo público. | **Medium** | Validar `realpath` recusando vault dentro/igual a `$PROJECT_PATH` e alertar se `gh` reportar que o vault é `PUBLIC` (`FR-021`, `PO-SEC-3`). | Incorporado |
| **S6** | `scripts/ai-review.sh:2621-2654` (`journal/YYYY-WWW.jsonl`): mesmo quando E6 desvia `.agent/reviews/pr-<N>.md` para `/tmp/rc6-reports/` (porque `.agent` não está isolado/ignorado em repo público), o bloco de persistência ainda gravaria `merged["summary"][:500]` dentro de `.agent/memory/journal/` no worktree público. | **Medium** | Manter gravação do `journal` sempre ativa; apenas no caso residual de `.agent` não isolado/ignorado em repo público, redigir `summary` para `"(redacted — public repo without isolated .agent)"` (`FR-021`, `PO-SEC-3`). | **Aprovado (mantém journal; redige summary só no caso residual)** (operador, 2026-12-15) |

### Proof Obligations de segurança emitidas (RC-SEC)

```po PO-SEC-1
slice:    Slice 1
ac:       reflect-gate.sh lê .env.local sem executar shell, protege service_role fora de argv e sem redirects, e nunca grava corpo HTTP cru em 4xx/5xx
proof:    tests/reflect-schema-privacy.test.sh — .env.local com payload `$(touch ...)` não executado, inspeção da invocação do fake-curl (sem `-H ... key` em argv e com `--max-redirs 0`), e respostas 400/500 com PII sintética no corpo
expect:   arquivo canary do payload em .env.local NÃO é criado; argv do curl não contém a chave nem `-H Authorization`; `--max-redirs 0` presente; PII sintética ausente de evidence/refutation/stdout/stderr em 400/500
guard:    verify_schema continua refutando HTTP 200 e preservando 42703/42501/PGRST205
boundary: proibido usar `source`/`.` sobre `.env.local`; proibido passar tokens em argv do curl; proibido incluir `$body` cru em qualquer ramo de saída
audit:    leitura de credencial privilegiada e chamada PostgREST → quem (reflect-gate.sh verify_schema), o quê (parser estático + `-K -`/`0600` + `--max-redirs 0`), quando (finding classe schema), evidência (asserções em tests/reflect-schema-privacy.test.sh)
evidence_class: execution
evidence: tests/reflect-schema-privacy.test.sh (20 passaram, 0 falharam: canary .env.local não criado, chave via -K 0600 fora de argv, --max-redirs 0 presente, PII ausente em 200/400/500)
status:   [x] done
```

```po PO-SEC-2
slice:    Slice 1
ac:       ai-review.sh rejeita PR não estritamente numérico e modo receipt (opção 2A) publica apenas contagens de introduced, omitindo total, pre_existing e selector.reason
proof:    tests/rc6-public-post.test.sh — invocação com PR `1/../../evil` (espera exit 2) e cenário PUBLIC com findings introduced+pre_existing + selector.status=failed + selector.reason sensível
expect:   PR `1/../../evil` falha com exit 2 antes de tocar arquivos ou gh; em PUBLIC modo receipt, payload enviado ao gh contém apenas contagens de `introduced` e NÃO contém `total`, `pre-existing` nem `selector.reason`
guard:    tests/rc6-post-fallback.test.sh e modo PRIVATE full continuam verdes
boundary: proibido aceitar `[0-9]*` sem âncora `^[0-9]+$`; proibido expor `total` ou `pre-existing` (que formam oráculo com `introduced`) ou `selector.reason` no modo receipt
audit:    sanitização de parâmetro de entrada e saída pública → quem (ai-review.sh args + --post receipt), o quê (validação `^[0-9]+$` e supressão de oráculo/selector.reason mantendo apenas introduced), quando (toda invocação com PR e todo --post público), evidência (payload do fake-gh + exit code 2)
evidence_class: execution
evidence: tests/rc6-public-post.test.sh (22 passaram, 0 falharam: cenário G PR 1/../../evil -> exit 2; cenários A/C/D receipt apenas com introduced c/h/m/l e zero total/pre-existing/selector.reason) + 17/17 suítes verdes
status:   [x] done
```

```po PO-SEC-3
slice:    Slice 1
ac:       escritas em /tmp resistem a symlinks com 0600 atômico, guarda de .agent usa realpath+git ls-files (contendo summary no journal) e --private-vault recusa vault interno ao repo
proof:    tests/rc6-public-post.test.sh + tests/setup.test.sh — symlink pré-plantado em TMPDIR alvo (O_NOFOLLOW/atômico não segue nem corrompe alvo), .agent symlink apontando para dentro de REPO_ROOT em repo público (desvia relatório para /tmp e omite summary no journal), e setup.sh --private-vault apontando para subdiretório do projeto (falha com exit != 0)
expect:   arquivo-alvo do symlink em TMPDIR permanece intacto; quando .agent resolve dentro de REPO_ROOT sem ignore, relatório vai para /tmp/rc6-reports/ (0700/0600) e journal não contém summary; setup.sh --private-vault interno recusa com erro claro
guard:    todos os casos pré-existentes de tests/setup.test.sh e tests/rc6-post-fallback.test.sh continuam verdes
boundary: proibido abrir alvos em /tmp sem O_NOFOLLOW/escrita atômica; proibido confiar apenas em `[ -L .agent ]` sem `realpath` e `git ls-files`
audit:    isolamento de fronteira pública/privada em disco → quem (ai-review.sh e setup.sh), o quê (O_NOFOLLOW 0600, realpath+.agent/journal containment, validação de vault), quando (escrita em /tmp, --post público e --private-vault), evidência (asserções em rc6-public-post.test.sh e setup.test.sh)
evidence_class: execution
evidence: tests/rc6-public-post.test.sh (22 passaram, 0 falharam — cenários F e H) + tests/setup.test.sh (32 passaram, 0 falharam — recusa de vault interno/igual a PROJECT_PATH)
status:   [x] done
```

### Síntese — RC-SEC (divergências e complementos à RC3)
- **Onde concorda com a RC3:** o modelo *fail-closed* `receipt` + relatório privado `.md` + `limit=0` + `setup.sh` público/vault permanece a arquitetura certa e com 0 bytes no prompt.
- **Onde diverge/endurece em relação à RC3:**
  1. A RC3 mantinha contagens no `receipt` e só cobria `$body` no HTTP 200 do `reflect-gate.sh`; a RC-SEC bloqueia o oráculo `total - introduced` + `selector.reason` no `receipt` (**S2**) e fecha 3 falhas reais no `reflect-gate.sh` (`.env.local` exec, chave em `ps`, redirect e `$body` em 4xx/5xx — **S1**).
  2. A RC3 já tinha achado E6 (`.agent/reviews/` não ignorado), mas a RC-SEC mostrou que `ai-review.sh:2645-2654` continuaria vazando `summary[:500]` no `journal` (**S6**) e que `[0-9]*` em `ai-review.sh:124` aceita path traversal (**S4**).
- **Nota de impacto em arquivos:** os controles S1–S6 atuam nos **mesmos 6 arquivos de produção/docs e 4 arquivos de teste** já mapeados na RC3 (0 arquivos novos além dos 10 do Complexity Check).

---

## Próximo passo exato (handoff — sem `state.json` neste repo)

**Escrito em:** 2026-12-15 (pós-C5 `/devflow-code`).

**Nota de estado:** este repositório (`/Users/coelhotv/SKILLS/devflow`) não possui `.agent/state.json`, `.agent/sessions/events.jsonl` nem `.agent/memory/journal/` (mesma condição da spec `003`). Nenhum arquivo de estado artificial foi criado.

**Entrega concluída (`main`, commit `60500fa`):**
- **8/8 POs fechadas (`[x] done`, `evidence_class: execution`):** `PO-1..PO-5`, `PO-SEC-1..PO-SEC-3`.
- **18/18 suítes de teste verdes:** 17 suítes autônomas + `tests/ai-review-baseline.sh` / `tests/ai-review-paths.sh` + `tests/skill-comply.test.sh` (`10/10` pós-commit) + `shellcheck`/`bash -n` limpos + `RC6_INSTRUCTION = 7357` bytes (`delta = 0`, `SC-003`).

**Follow-ups externos (fora de `~/SKILLS/devflow`):**
1. Atualizar `/Users/coelhotv/git/dosiq/docs/standards/AI_REVIEW.md` com redação defensiva.
2. Habilitar *Private Vulnerability Reporting* em `dosiq-app/dosiq` (GitHub Settings) e validar `SC-004` em campo no próximo PR real.
3. Rodar `bash scripts/install-skills.sh` se desejar propagar as skills atualizadas para `~/.claude/skills` / `~/.gemini/config/skills`.
