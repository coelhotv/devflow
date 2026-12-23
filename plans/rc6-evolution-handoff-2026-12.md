# Handoff Técnico — Evolução do `RC6` (`ai-review.sh`) no `DEVFLOW` × `DosIQ`

> **Propósito:** Dar contexto completo e verificado para uma sessão *fresh* que vai avaliar e comparar o `RC6` atual com outras abordagens/ferramentas de code review, sem precisar re-investigar o histórico em 3 repositórios.
> **Data do handoff:** `2026-12-15`
> **Escopo das evoluções documentadas:** `DEVFLOW` `v3.4.1 → v3.8.0` + `Spec 004` (Public-Repo Security) + memória `dosiq-moat` (`612/612` Review Cards) + padrão `dosiq` (`AI_REVIEW.md v1.7.0`).

---

## 1. TL;DR

Após o sunset do `gemini-code-assist[bot]` (`2026-07-17`), o `RC6` (`scripts/ai-review.sh`) evoluiu de um script simples de diff em três frentes:
1. **Engenharia de contexto e resiliência (`v3.4.1`–`v3.4.2`):** resolveu o truncamento silencioso do `agy` (`~79,6K` tokens no Turn 1), trocou chunking alfabético por grafo de imports (`B1`), adicionou slicing de callees externos (`B2`), numeração `RIGHT` (`B3`), contratos `CON/ADR` (`B4`), seleção por chunk (`A1/A5`), effort adaptativo (`C2`), gate de reflexão determinístico (`C4`) e `612/612` *Review Cards* destilados localmente (`gemma4:12b-mlx`, `$0`).
2. **Alinhamento à decisão de produto (`v3.5.0`):** como o operador do DosIQ é executivo de produto (não revisor linha a linha em tempo integral), o RC6 passou a entregar **Resumo Executivo (Produto & Risco)** no topo do PR, **Extensão #9 (Test Quality Audit)** comparando código + testes juntos, **alerta mecânico (`0` LLM)** de arquivos críticos sem teste, injeção opcional de `spec.md` no Pass B e **Regra de Desempate por prova verificável** no `devflow-code`.
3. **Hardening para repositórios públicos (`Spec 004`, `2026-12-15`):** `ai-review.sh --post` consciente de visibilidade (*fail-closed* em modo `receipt` opção `2A`, compatível com `ai-review-gate.yml` sem alterar `dosiq`), relatório completo *append-only* em `.agent/reviews/pr-<N>.md` (validado em campo no `dosiq#1008`), `reflect-gate.sh` schema-only (`limit=0`, parser estático `.env.local`, `curl -K` `0600`, `--max-redirs 0`, zero corpo HTTP cru), `setup.sh` público/`--private-vault`, validação estrita de `PR` (`^[0-9]+$`) + `/tmp` `0600` anti-symlink (`0 B` adicionados a `RC6_INSTRUCTION` = `7357 B`), runbook operacional e matriz de triagem `pre_existing` (Segurança vs Funcional + regra anti-buraco-negro).

**Resultado empírico preliminar em produção (`39` PRs mergeados com RC6 `#950`–`#997`):**
- Densidade de findings subiu de **`0,87 → 4,78` findings / 1k LOC (`5,5×`)** (`1,42 → 4,50` findings/PR).
- `introduced` Critical+High subiu **`3,5×`** (`0,11 → 0,38`/PR).
- **`13/13` (`100%`)** dos PRs com findings pós-`v3.5.0` geraram commits explícitos de correção citando o RC6, e apenas `1/16` sofreu truncamento (sinalizado pelo guarda `@core 1.3.0`).

**Atualização `2026-12-15` — lote `#998`–`#1009` (`9` PRs com RC6; ver `§5.2.1`):** `74` findings (`8,22`/PR, `5,04`/1k LOC) em PRs `73%` maiores (`1.630` LOC), `9/9` com finding, `4` Critical+High *introduced* (`0,44`/PR). Truncamento subiu para `2/9` (`#1003`, `#1008`) e `#1008`/`#1009` já rodaram em modo `receipt`.

---

## 2. Arquitetura Atual & Mapa de Arquivos

### Camadas no DosIQ (`L0`–`L3`)
| Camada | O quê | Executor | Custo |
|---|---|---|---|
| **L0** | ESLint AST (`R-020`, `R-010`, `R-090`, `AP-299`, `R-204`, `AP-366`, `R-305`, `AP-216`, `ASI_MOCK_CAST_SELECTOR`) + `npm run lint:gates` (`lint:unit-label`, `lint:vigency`, `lint:stock-forecast`, `lint:migration-grants`) | Determinístico (pre-commit + CI) | `~0 ms` / `$0` |
| **L1** | **RC5** (*self-review* do agente antes do PR + quick-ref `select-rules.mjs --diff-file ... --format card --limit 10`) | Agente coder | Sessão do coder |
| **L2** | **RC6** (`scripts/ai-review.sh`) — processo frio headless, `--tools ""`, sem histórico do coder | Pass A: `agy` (`gemini-4-neon-medium` / `high` em `HOT`); Pass B (Tier 2): `claude` (`sonnet` default) | `~$0` marginal (OAuth) |
| **L3** | Humano (`R-060`) — único que aprova/mergeia e valida smoke em aparelho | Operador | Atenção humana |

### Mapa de Arquivos Chave
- **Motor RC6 & Second Opinion (`devflow`):**
  - `scripts/ai-review.sh` — orquestrador principal (`RC6`: `--post` *fail-closed* modo `receipt`/`2A`, relatório `.md` append-only, guarda `realpath`/`git ls-files`, `PR` `^[0-9]+$`, `0600` anti-symlink).
  - `scripts/lib/engine-core.sh` (`@core 1.3.0`) — invocação headless, retry/backoff/breaker, detecção de truncamento, egress guard PII e `rc6_status_init()` anti-symlink (`umask 077`).
  - `scripts/rc6_graph_context.py` — `B1` (`chunk` por grafo), `B2` (`callees`), `B3` (`annotate-diff`), `B4` (`contracts`).
  - `scripts/rank_chunks.py` — `C2` (`HOT`/`NORMAL`/`COLD`) e cap `RC6_MAX_CHUNKS=8`.
  - `scripts/reflect-gate.sh` — `C4` pós-processador determinístico (`compile` via `tsc`, `schema` via PostgREST `limit=0` sem leitura de linhas/corpo HTTP + parser estático `.env.local` + `curl -K` `0600` + `--max-redirs 0`, `comment_only`, `out_of_diff_scope` / `Ground A`, `rule_id_warning`, `corroborated_by_tool` `tsc`/`eslint`).
  - `scripts/setup.sh` — instalador idempotente com detecção `PUBLIC`/`--public`/`--private`/`--private-vault <path>`, `.gitignore` sem barra final (`.agent`, `plans`) e alerta `git ls-files`.
  - `scripts/second-opinion.sh` — `C6` segunda opinião fria sobre `spec`/`plan`/`analysis` (`--tier2`, grounding limitado).
  - `references/lang-cards/*.md` — 6 *Language Rule Cards* condicionais (`sql`, `shell`, `python`, `swift`, `kotlin`, `github-workflows`; `0 B` de overhead em PRs JS/TS).
  - `references/public-repo-security-ops.md` — runbook dos 3 cenários, limitações *Temporary Private Fork*, *Private Vulnerability Reporting*, protocolo `.agent/reviews/`, redação defensiva e triagem `pre_existing`.
  - `skills/devflow-code/SKILL.md` e `skills/devflow-ceremony/SKILL.md` — protocolo `C1` (`REVIEW CARDS QUICK-REF`), `RC5`, `RC6` (modo `receipt` + triagem `pre_existing` Segurança vs Funcional), *Regra de Desempate* e alinhamento `RC-SEC`.
- **Seletor & Compilação (`dosiq`):**
  - `scripts/select-rules.mjs` — seletor zero-deps (`--paths`, `--related-paths`, `--diff-file`, `--format card|full`, `--limit`, `--no-graph`).
  - `scripts/compile-review-cards.mjs` — validador e gerador de overlay de *Review Cards*.
  - `docs/standards/AI_REVIEW.md` (`v1.7.0`) — manual operacional, receitas, modo `receipt`, `limit=0` e triagem `pre_existing`.
- **Memória versionada (`dosiq-moat`, consumida via `.agent/memory` no `dosiq`):**
  - `agent/memory/review_cards.json` — `612/612` cards validados (`100%` das regras ativas).
  - `agent/memory/compiled_rules_index.json` — `612` regras compiladas (todas com `review_card` preenchido).

### Defaults Importantes em Produção (`ai-review.sh`)
- `RC6_ENGINE_AGY=1` (Pass A no `agy`; `=0` força `claude`) · `RC6_ENGINE_CLAUDE=1` (Pass B Tier 2 no `claude`; `=0` cai para `agy` chunked).
- `RC6_CTX_TOTAL_MAX=150000` · `RC6_MAX_CHUNKS=8` · `RC6_AGY_TRUNC_TOKENS=78000` · `RC6_PACK_FILTER=auto`.
- `RC6_CHUNK_SCOPE=1` (`A1`) · `RC6_SELECTOR=1` · `RC6_SELECTOR_FORMAT=card` (`A2`) · `RC6_SELECTOR_RELATED=1` (`A5`).
- `RC6_GRAPH_CHUNK=1` (`B1`) · `RC6_CALLEES=1` (`B2`, cap `12000B`) · `RC6_DIFF_LINE_NUMS=1` (`B3`) · `RC6_CONTRACTS=1` (`B4`, cap `6000B`).
- `RC6_ADAPTIVE_EFFORT=auto` (`C2`) · `RC6_REFLECT=annotate` (`C4`) · `RC6_LANG=pt-BR` · `RC6_RULE_GRAPH=0` (opt-in) · `RC6_SPEC_FILE=auto` (Pass B only, cap `3000B`).
- `RC6_PR_MANIFEST=1` (`<=60` linhas / `3500B`) · `RC6_OLD_CONTEXT=1` (`<=4000B` chunk / `<=6000B` `CTXB`) · `RC6_POLYGLOT=1` (`.sql`, `.sh`, `.py`, `.swift`, `.kt`, `.kts`, `.github/workflows/*.{yml,yaml}` + `references/lang-cards/*.md`).
- `RC6_PASSB_RICH_CTX=1` (`<=15` chunk Review Cards / `<=6500B` + contratos `B4` no `CTXB`) · `RC6_CLAUDE_MODEL=sonnet` default · `executive_summary` obrigatório em `SCHEMA`/`SCHEMA_B` (`product_decisions` e `behavior_deltas` obrigatórios em `SCHEMA_B`).
- `RC6_POST_MODE=auto` (*fail-closed* `receipt` em `PUBLIC`/desconhecido; `full` em `PRIVATE`) · `RC6_PRIVATE_REPORT_DIR` (auto: `.agent/reviews/` quando isolado via `realpath` + `git ls-files`, ou `$TMPDIR/rc6-reports/` `0700`/`0600`).

---

## 3. Linha do Tempo das Melhorias Implementadas

| Marco / Versão | Commits principais | O que foi entregue |
|---|---|---|
| **Benchmark & `v3.4.1`** | `devflow` `58ca2ce`, `91dc496` | Benchmark empírico `agy 1.5.13` (`dosiq#971`): parede de `~79,6K` tokens no Turn 1. Trouxe `DIFF` antes de `FULL FILES`, detecção de truncamento (`num_turns` + `cache_read`), `RC6_MAX_CHUNKS=8`, `RC6_AGY_PASSB_MODEL=gemini-4-neon-high` e `coverage.selector` visível. |
| **Ciclo pré-`jev` `v3.4.2`** | `devflow` `0f023a3`, `f6f64fb`, `49f7af1` | `A1/A5` (seletor/DETAIL por chunk + `--related-paths`), `A2` (`--format card` default), `B1/B2` (grafo + callees), `B3/B4` (linhas `RIGHT` + contratos), `C2` (`HOT/NORMAL/COLD`), `RC6_ENGINE_AGY=0`, `RC6_LANG=pt-BR`, `C4` (`reflect-gate.sh` expandido) e `C6` (`second-opinion.sh` com grounding). |
| **Review Cards (`499 → 612/612`)** | `dosiq-moat` `414582f` (`499`), `483f621` (`612`) | Destilação offline em Mac mini com Ollama `gemma4:12b-mlx` (`card_only`): `1.152.339 B → 202.935 B` (`-82,4%`, média `~331 B`/card, `0` regressão no `C7`). |
| **Virada de Produto `v3.5.0`** | `devflow` `39c8520` + `dosiq` `eff35d7c` | `executive_summary` opcional no schema + bloco **Resumo Executivo (Produto & Risco)** no PR (Pass B > Pass A); **Ext #9 (`Test Quality Audit`)**; alerta mecânico `test_coverage_alert` (`0` LLM); `RC6_SPEC_FILE` no Pass B (`<=3000B`); *Regra de Desempate* no `devflow-code`; receitas `C1`/`RC5` com `--format card` no `AI_REVIEW.md v1.5.0`. |
| **Pós-ciclo (`v3.6.0`)** | `devflow` `fdda0c5` | Higiene de código, C5 linter-first, deflação de `automated_by` e piloto pre-smoke (fora do escopo direto do RC6). |
| **Onda OCR × RC6 (`v3.6.1`–`v3.8.0`)** | `devflow` `ecdcfee`, `33a6d1d` | Fase 1 (`PR FILE MANIFEST`, `RelocateAcrossFiles`, `Ground A`), Fase 2 (`old-context`), Fase 3 (`RC6_POLYGLOT=1` + 6 `lang-cards`), Fase 4A/4B (síntese `B1 + Schema Product Decisions` em `sonnet` após spike de 32 runs). Ver **`§9`**. |
| **Public-Repo Security (`Spec 004`, `2026-12-15`)** | `devflow` `60500fa`, `c614d71`, `55ad689` + `dosiq` `3d3cbc9b` | `--post` *fail-closed* modo `receipt` (`2A`) + `.agent/reviews/pr-<N>.md` *append-only* + guarda `realpath`/`git ls-files` + `reflect-gate.sh` `limit=0`/`-K`/`--max-redirs 0` + `PR` `^[0-9]+$` + `0600` anti-symlink + `setup.sh` público/`--private-vault` + `references/public-repo-security-ops.md` + matriz de triagem `pre_existing` + `AI_REVIEW.md v1.7.0`. Ver **`§10`**. |

> **Sincronização `review_cards.json` (resolvida):** verificado em `dosiq` `main` via `node scripts/compile-memory-index.mjs --check` (`2026-12-09`): `compile-memory-index.mjs` (linhas `98–128`) já carrega e faz hash de `review_cards.json` automaticamente (`índice em dia (sourceHash a38be41c64f2…), 0 inválida(s)`, `612/612` cards).

---

## 4. Decisões `NO-GO` e Hipóteses Descartadas (Importante não re-testar sem motivo novo)

1. **Spike `2.1` (`A6`) — Embeddings locais + RRF (`NO-GO` em `2026-11-25`):**
   - Modelo: `embeddinggemma-2:440m-mxfp8-text-vision` via Ollama (`/api/embed`), `612` regras indexadas em `25,4s`, latência por chunk `321,3 ms` mediana (`<500 ms` PASS).
   - Resultado no `C7` (`17` PRs / `58` chunks / `28` regras): `dense_only` ficou em **`3/28 (10,7%)`** (`A1_s@5`); o melhor híbrido (`rrf_w0.20`) ficou em **`7/28 (25,0%)`** contra **`8/28 (28,6%)`** do seletor lexical `prod` (`+0` ganhos, `-1` regressão `recent-pr965:AP-288`).
   - Causa: cossenos comprimidos em `0,7681–0,8248` para diff TS/SQL ↔ regra PT-BR (baixa separação angular). **Decisão:** não adicionar dependência de Ollama em runtime no `select-rules.mjs`.
2. **Pass separado alimentado *apenas* por diffs de testes (`NO-GO`):**
   - Descartado por ter dois pontos cegos: (a) sem ver o código de produção alterado, um teste que só cobre caminho feliz parece bom; (b) PR crítico sem teste nenhum não acionaria o pass. Substituído por **Ext #9 no Pass B** (código + testes juntos) + **`test_coverage_alert` mecânico**.
3. **`RC6_RULE_GRAPH=1` em produção (`opt-in`, mantido `0`):**
   - Mantido desligado por padrão para evitar viés de `docNeighbors`/histórico sem ganho comprovado acima de `A1/A5`.
4. **`inkling-2-mini:26b-a5b-nvfp4` no Mac mini (`16 GB` RAM):**
   - Descartado por exigir `32 GB+` de RAM (`20 GB` só de pesos).
5. **Expandir o corpus `C7` com os PRs `#978`–`#997` agora:**
   - Adiado para evitar **viés circular** (os novos PRs foram revisados pelo próprio RC6 otimizado) e para preservar comparabilidade histórica do `C7`. Só criar um `corpus v2` / `holdout` quando houver `5–10` falsos negativos reais (bugs que escaparam para QA/prod) ou novos FPs recorrentes.
6. **Restrição exclusivamente *cross-chunk* no `PASSB_FOCUS` (`NO-GO` em `2026-12-10`, spike `4A`):**
   - O braço `B2` (`PASSB_FOCUS_V2` pedindo para ignorar achados locais de 1 linha) derrubou o recall total de `17` (`B1`) para `11` findings (`-35%`) e colapsou no PR `#979` (`0` findings + `"summary": "placeholder"` vs `4` findings reais no `B1`).
   - **Decisão:** manter `PASSB_FOCUS` generalista (`B1`), adicionando apenas as cláusulas anti-FP de `PR FILE MANIFEST` e `SPEC -> product_decisions`.
7. **Promover `claude opus` como default do Pass B (`NO-GO` em `2026-12-10`, spike `4A`):**
   - O braço `B3` (`opus` sobre `B1`) custou `$7.2776` (`$0.9097/PR` = `2,00×` o `$3.6350` do `B1 sonnet`), média `53.98s` (`1,58×` vs `34.25s` do `B1`), e saturou a janela `session_5h` do `maestro` até `100%` após apenas `5` chamadas (`+53 pp` junto a `11` `sonnet`, ~`6×` mais pressão de cota 5h por chamada que `sonnet`). Trouxe ganhos pontuais (`#980` Variante A `high`, `#993` lacuna de teste auth), mas regrediu em `#979` (`1` vs `4`), `#989` (`0` findings), `#991` (`1` vs `3`) e `#983` (`2` ruídos `low`).
   - **Decisão:** manter `sonnet` como default do Pass B (`RC6_CLAUDE_MODEL=opus` apenas opt-in manual).
8. **Classificador heurístico/LLM de "achado de segurança?" no `--post` em repo público (`NO-GO` em `2026-12-15`, `Spec 004`):**
   - Um único falso negativo (ex.: authz, corrida, lógica de negócio ou citação de regra privada) vaza vulnerabilidade ou contexto privado no PR público. Substituído por modo `receipt` determinístico *fail-closed*.
9. **Regras de higiene de segurança no prompt `RC6_INSTRUCTION` (`NO-GO` em `2026-12-15`, `Spec 004`):**
   - Compete pelo budget perto do teto `~79,6K` tokens do `agy` e não é barreira determinística. `RC6_INSTRUCTION` foi mantido em exatos `7357 B` (`delta = 0`).
10. **PR automático no `dosiq-moat` para cada PR rotineiro do `dosiq` (`NO-GO` em `2026-12-15`, `Spec 004`):**
    - `dosiq-moat` não possui diff de código nem ancoragem inline, e abrir um PR privado por PR público dobraria a cerimônia de merge. Substituído por `.agent/reviews/pr-<N>.md` *append-only*.

---

## 5. Evidência Empírica Medida

### 5.1. Benchmark Offline no Corpus `C7` (`17` PRs reais, `28` regras esperadas, `078 n=6`)
- **`B1` (coesão de grafo):** coesão `prod ↔ prod` por chunk subiu de `26,7%` para **`57,5%`** (`52,2%` mesmo sem `.graftroom/`).
- **Seletor `prod` (`--no-graph --related-paths`) pós-`499` Review Cards:** `R@5 = 13/28 (46,4%)`, `A1_s@5 = 8/28 (28,6%)`, `nw_s@5 = 15/28 (53,6%)`, `R@20 = 16/28 (57,1%)`, `R@60 = 19/28 (67,9%)`, `078 R@5 = 4/6`.
- **Expansão `499 → 611` cards (`H`/`I`/`J`):** zero regressão em nenhuma métrica do `C7` (`078=4/6`), compressão total `-82,4%`.

### 5.2. Produção no DosIQ — Antes × Transição × Depois (`39` PRs mergeados com RC6 `#950`–`#997`, `2026-11-13` a `2026-12-06`; lote posterior em `§5.2.1`)

| Métrica | **ANTES (`<=#971`, `n=19`)** | **TRANSIÇÃO (`#973`–`#977`, `n=4`)** | **DEPOIS (`#978`–`#997`, `n=16`)** | Variação (Antes → Depois) |
|---|---:|---:|---:|---|
| Tamanho médio do PR | `1.629 LOC` (`29,3` arqs) | `1.540 LOC` (`26,8` arqs) | `942 LOC` (`23,0` arqs) | PRs `42%` menores |
| **Findings / PR** | **`1,42`** (`27` total) | **`6,50`** (`26` total) | **`4,50`** (`72` total) | **`3,2×`** |
| **Densidade (findings / 1k LOC)** | **`0,87`** | **`4,22`** | **`4,78`** | **`5,5×`** |
| **PRs com ≥1 finding** | `11/19` (`57,9%`) | `3/4` (`75,0%`) | **`13/16` (`81,2%`)** | `+23,3 pp` |
| **`introduced` Critical+High / PR** | `0,11` (`2` total) | `0,25` (`1` total) | **`0,38`** (`6` total) | **`3,5×`** |
| **Regras do projeto citadas / PR** | `1,16` (`22` total) | `3,75` (`15` total) | **`2,00`** (`32` total) | **`1,7×`** |
| **PRs c/ findings que geraram commit pós-RC6** | `10/11` (`90,9%`) | `3/3` (`100%`) | **`13/13` (`100%`)** | **100% acionável** |
| **Ancoragem inline (`inline / orphan`)** | `32/0` (`100%`) | `26/0` (`100%`) | `72/0` (`100%`) | `100%` estável |
| **Truncamento Turn-1 (`agy`)** | não medido | `0/4` | `1/16` (`#992`) | Sinalizado pelo guarda |
| **`Resumo Executivo (Produto & Risco)`** | `0/19` | `0/4` | **`16/16` (`100%`)** | Ativo em `100%` |
| **PRs c/ achados de qualidade de teste (`Ext #9`)** | `0/19` | `0/4` | **`8/16` (`50,0%`)** | Novo em `v3.5.0` |

**Destaques qualitativos no lote `DEPOIS` (`#978`–`#997`):**
- `#978` (alarme crítico): `14` findings (`2 high introduced`, `0` refutados) → corrigidos (`3fd82856`).
- `#979` (refactor): pegou 2 mudanças silenciosas de semântica + helpers sem teste → corrigidos antes do merge.
- `#980` (push reativação): `16` findings (`1 high introduced`, `11` regras citadas) — `uid` maiúsculo quebrava dedupe de envio único + opt-out → corrigidos com teste negativo (`20b2fd35`).
- `#982`, `#988`, `#989`, `#990`, `#996`: `Ext #9` gerou commits endurecendo testes (spies/gates em `finally`, isolamento de limiares, retry da DLQ).
- `#983`: pegou quebra de layout em fonte grande de acessibilidade.
- `#991` (spec 135): `5` findings (`1 high introduced`) → corrigidos antes do merge.
- `#992` (liberação de token, spec 136 A): `7` findings (`2 high introduced`, `4` regras citadas) → corrigidos; único caso com truncamento Turn-1 no `agy`, detectado pelo guarda `@core 1.3.0`.
- `#993` (analytics web): pegou vazamento de evento de analytics no callback de auth antes do `replaceState` → corrigido antes do merge.
- `#985`, `#986`, `#997` (limpos): `✅ Aprovar · Risco Baixo`, sem fabricar achados (`#996` e `#997` também validaram o fallback simétrico `claude` chunked quando o `agy` esteve fora).
- `7/16` `partial` no `DEPOIS`: todos por tipos não-JS (`.kt`, `.sh`, `.sql`) + o truncamento sinalizado no `#992`.

**Ressalvas obrigatórias para qualquer comparação:**
1. Amostra pós-`v3.5.0` de `n=16` PRs (`39` PRs no total ao longo de ~3,5 semanas), com PRs médios `42%` menores (`942` vs `1.629 LOC`).
2. `test_coverage_alert` disparou `0/16` porque todos os PRs críticos de `#978`–`#997` já incluíram testes (alerta validado offline, ainda não exercitado em campo).
3. A auditoria acima mede ação no nível do PR (`13/13` com commit de fix citando RC6), não precisão/FP individual de cada um dos `72` findings.

### 5.2.1. Lote novo `#998`–`#1009` (atualização `2026-12-15`)

**Fontes:** `prs`/comentários do `dosiq` (gravados em `scratch/raw/`), `gh api` (`additions`+`deletions`, `changed_files`), `dosiq-moat/agent/memory/journal/2026-W50|W51.jsonl` (`type: ai_review`), `dosiq-moat/agent/memory/events.jsonl` (`ai_review_complete`, cobertura/truncamento) e `dosiq-moat/agent/reviews/pr-{1008,1009}.md`. Dos `12` PRs mergeados, `9` tiveram RC6; `#999`, `#1006` e `#1007` não têm RC6 (só `delivery`).

| Métrica | **DEPOIS (`#978`–`#997`, `n=16`)** | **NOVO (`#998`–`#1009`, `n=9`)** |
|---|---:|---:|
| Tamanho médio do PR | `942 LOC` (`23,0` arqs) | `1.630 LOC` (`56,0` arqs) |
| Findings totais (inclui `pre_existing`) | `72` (`4,50`/PR) | `74` (`8,22`/PR) |
| Findings só *introduced* | n/d (baseline só inline) | `71` (`7,89`/PR, `4,84`/1k LOC) |
| Densidade (findings / 1k LOC) | `4,78` | `5,04` |
| PRs com ≥1 finding | `13/16` (`81,2%`) | `9/9` (`100%`) |
| `introduced` Critical+High / PR | `0,38` (`6`) | `0,44` (`4`: `#1003` 1C+2H, `#1008` 1H) |
| Regras citadas (únicas por PR no journal) | `32` (`2,00`/PR) | `32` (`3,56`/PR) |
| Truncamento (`agy`) | `1/16` (`#992`) | `2/9` (`#1003`, `#1008`, 1 chunk cada) |
| `partial` | `7/16` (tipos `.kt/.sh/.sql`) | `3/9` (`#998`, `#1003`, `#1008`; `not_reviewed_by_type` vazio) |
| Commits de correção pós-RC6, `Resumo Executivo`, `Ext #9` | `13/13`, `16/16`, `8/16` | não medido |

**Destaques:**
- `#1003` (lembretes/alertas no fuso da usuária): único `critical` desde `v3.5.0` (`OLD` NULL em `INSERT`), corrigido em `13f061e4` + `1d3e0b4e`.
- `#1008` (agenda no fuso, `234` arqs, `12` chunks `agy+claude`): primeiro PR em modo `receipt` (`SC-004`); `30` achados (`0c/1h/19m/10l`, *introduced* `0c/1h/18m/8l`, `3` `pre_existing`), `1 high` recusado com prova, `26` aplicados; triagem só em `dosiq-moat/agent/reviews/pr-1008.md`.
- `#1009` (follow-up, `receipt`): `2` lows de higiene de teste, aplicados em `6513c971`; fechou os `3` `pre_existing` do `#1008`.
- `#998` rodou só com `claude` (`agy` indisponível).

**Ressalvas desta coluna:**
1. `n=9` e PRs `73%` maiores que o `DEPOIS`; densidade é comparável, findings/PR não.
2. O `DEPOIS` foi contado só por comentários inline (sem separar `pre_existing`); o lote novo usa totais do journal, que incluem `pre_existing` (`#1008`: `1m+2l`). Regras citadas também usam contagens diferentes (únicas/PR vs. citações nos comentários).
3. Baseline exclui `#981`, `#984`, `#994`, `#995` (sem RC6; confirmado: LOC total `15.067`).
4. Dados do `#1008`/`#1009` vêm do vault privado (modo `receipt` não publica findings).

### 5.3. Suítes Offline do `RC6` (`devflow/tests/`, zero chamadas de LLM real)
Última execução completa (`Spec 004`, `2026-12-15`, **`18/18` suítes `exit 0`** + `shellcheck`/`bash -n` limpos):
- `tests/rc6-public-post.test.sh`: `22/22`
- `tests/reflect-schema-privacy.test.sh`: `20/20`
- `tests/setup.test.sh`: `32/32`
- `tests/rc6-post-fallback.test.sh`: `12/12`
- `tests/rc6-executive-and-tests.test.sh`: `8/8`
- `tests/rc6-coverage-types.test.sh`: `17/17`
- `tests/test-rank-chunks.sh`: `10/10`
- `tests/rc6-old-context.test.sh`: `5/5`
- `tests/rc6-phase1-manifest-relocate.test.sh`: `6/6`
- `tests/rc6-truncation-and-selector.test.sh`: `73/73`
- `tests/rc6-resilience.test.sh`: `40/40`
- `tests/no-core-shadowing.test.sh`: `5/5`
- `tests/ai-review-no-agent.test.sh`: `3/3`
- `tests/mode-gate.test.sh`: `10/10`
- `tests/second-opinion.test.sh`: `30/30`
- `tests/ai-review-baseline.sh`: `872 B` (`exit 0`) · `tests/ai-review-paths.sh`: `5898 B` (`exit 0`)
- `tests/skill-comply.test.sh`: `10/10` (em worktree limpo pós-commit)

---

## 6. Ganhos Implícitos & Propriedades Estruturais

Ao comparar o `RC6` contra alternativas externas (CodeRabbit, Copilot PR Review, BugBot, Greptile, `open-code-review` delegation, Claude/Codex GitHub Actions, etc.), estas propriedades costumam passar despercebidas se olhar só recall:

1. **Independência por construção (`NO TOOLS` + processo frio):** diferente de agentes de review que rodam no mesmo contexto ou com acesso a tools/bash sobre diff hostil, o RC6 isola o modelo (`--tools ""`, `--disable-slash-commands`, `--setting-sources ""`) e barra PII antes do egress.
2. **Diversidade de vendor em Tier 2 a custo marginal `~$0`:** Pass A (`agy`/Gemini) + Pass B (`claude`) via OAuth local evita ponto cego correlacionado de modelo único sem pagar API por token.
3. **Alavancagem dupla dos `Review Cards` (`612/612`):** o mesmo artefato compilado melhora o `RC6` e serve de referência rápida (`~4–5 KB`) para o coder em `C1` e `RC5`, prevenindo o bug antes do PR.
4. **Cobertura honesta e explícita:** o RC6 nunca diz "approved/clean" em silêncio quando pula tipos fora dos globs (`.java`/`.m`/`.mm`), estoura `RC6_MAX_CHUNKS`, trunca Turn 1 ou perde um pass — ele marca `partial=true` e exige declaração humana da lacuna.
5. **Interface calibrada para não-programador full-time:** o executivo de produto decide o merge com veredicto, risco de usuário e checklist de QA manual, apoiado pela *Regra de Desempate* (o coder não pode descartar `CRITICAL`/`HIGH` sem prova executável ou `arquivo:linha`).
6. **Fronteira público × privado *fail-closed* (`Spec 004`):** reviews detalhadas sobre código opensource + memória privada não expõem findings, payloads ou `pre_existing` em PR público, mantendo compatibilidade com `ai-review-gate.yml` e histórico *append-only* no vault privado.

---

## 7. Limitações Conhecidas & Eixos de Comparação para a Próxima Sessão

### Limitações em aberto no `RC6` atual
- **Recall de catálogo `A1_s@5` em `28,6%` (`nw_s@5` `53,6%`):** regras ainda dependem de `paths` + `diff_triggers` + `keywords`; mudanças puramente semânticas sem trigger lexical podem não subir ao Top-5.
- **Tier 1 usa apenas Pass A (`agy`):** só Tier 2 tem diversidade `agy + claude` por padrão (e *Executive Summary* holístico sem consolidação por chunk).
- **Sem análise *cross-PR* ou execução em sandbox no review:** o `reflect-gate` valida `tsc`/`eslint`/PostgREST, mas o RC6 em si é análise estática sobre diff + arquivos + callees (`1-hop`), não roda a suíte nem faz fuzzing do PR.
- **Manutenção distribuída em 3 repos (`devflow`, `dosiq`, `dosiq-moat`):** exige disciplina de sincronização entre motor (`devflow`), seletor (`dosiq`) e memória (`dosiq-moat`).

### Matriz sugerida para comparar o `RC6` com outras abordagens
Ao avaliar qualquer alternativa na nova sessão, pontuar os mesmos `7` eixos no mesmo conjunto de PRs reais (ex.: amostra de PRs do DosIQ com `real_bugs` e regras do catálogo):
1. **Taxa de captura de bugs de domínio DosIQ** (timezone, unidades, `org_id`/RLS, invariantes clínicas) — não apenas lint de sintaxe.
2. **Qualidade de auditoria de testes** (pega teste tautológico, mock excessivo e branch sem teste?).
3. **Taxa de falsos positivos e ancoragem** (quantos achados refutados vs corrigidos; âncora no diff sem 422).
4. **Independência e segurança** (isolamento de prompt-injection em diff, proteção de PII/health data).
5. **Transparência de cobertura** (sinaliza quando trunca, pula `.sql`/`.kt` ou falha parcialmente?).
6. **Usabilidade para decisão de merge** (dá veredicto de risco de produto + QA manual ou só spam de micro-comentários?).
7. **Custo total (TCO em $ + tempo/cota OAuth + esforço de manutenção).**

---

## 8. Ponteiros para Artefatos & Fixtures Relevantes

- Corpus congelado (`C7`, `17` PRs): `fixtures/rc6-corpus/manifest.json` + avaliador `scripts/eval-rc6-corpus.py`.
- Benchmark empirico `agy 1.5.13`: `plans/rc6-agy-benchmark-report.md`.
- Planos e relatórios desta rodada (em `<appDataDir>/brain/7b4bdef1-b23b-44c1-94ce-fe20a89f97d3/`):
  - `scratch/phase2_1_a6_spike_report.md` (spike `NO-GO` de embeddings).
  - `scratch/overnight_review_cards_report.md` (scorecard `611/612` + `C7`; `612/612` fechado após recuperação de `R-170`).
- Case sheet executivo para comunicação externa: `/Users/coelhotv/Documents/linkedin-dosiq/case-sheet-rc6-ai-review-2026-12.md`.

---

## 9. Onda OCR × RC6 (v3.6.1 → v3.8.0, 2026-12-10)

### Fases 1–3 (Infraestrutura de Escopo, Contexto Antigo & Cobertura Poliglota)
- **Fase 1 (`v3.6.1`):**
  - `PR FILE MANIFEST` (`RC6_PR_MANIFEST=1`, cap `60` linhas / `3500B`) lista todos os arquivos alterados (incluindo docs/SQL/não-código) como contexto somente-leitura para impedir FPs de "arquivo ausente do PR".
  - `RelocateAcrossFiles` estrito no `--post` (`len(snip) >= 12` + unicidade exata em `(1 arquivo, 1 linha)` no diff do PR).
  - `Ground A` (`out_of_diff_scope`) no `reflect-gate.sh` refuta deterministicamente achados em arquivos fora do diff auditado, com veto para `prompt injection`/`review manipulation` e resgate por ocorrência única no diff.
- **Fase 2 (`v3.7.0`):**
  - `rc6_graph_context.py old-context` (`RC6_OLD_CONTEXT=1`, cap `<=4000B`/chunk e `<=6000B` no `CTXB`): injeta `BASE DEFINITION` (`<=45` linhas) em `drops > 0`/renames/refactors `>=15` linhas + callers em `HEAD` de `REMOVED EXPORT`.
- **Fase 3 (`v3.7.1`):**
  - `RC6_POLYGLOT=1` (default ativo; `=0` restaura legado) inclui `.sql`, `.sh`, `.py`, `.swift`, `.kt`, `.kts` e `.github/workflows/*.{yml,yaml}` nos `CODE_GLOBS`, com `6` *Language Rule Cards* condicionais em `references/lang-cards/*.md` (`sql`, `shell`, `python`, `swift`, `kotlin`, `github-workflows`; `0 B` de overhead em PRs JS/TS).
  - Pareamento `B1` estendido (`*.sql ↔ *.test.sql`, `py`, `kt`, `swift`) e ranking `HOT` em `rank_chunks.py`.
  - Validação com `RC6_MEASURE=1` nos `5` PRs históricos do DosIQ: `#978` (`.kt`, `3` chunks `HOT`, `73.2–146.3 KB`), `#979` (`.sh`, `3` chunks `HOT`, `88.7–127.8 KB`), `#992` (`.sql`, `2` chunks `HOT`, `72.3–105.9 KB`), `#995` (`.sql`-only, `1` chunk `HOT`, `26.9 KB`) e `#997` (`.sql`, `2` chunks `HOT`, `101.3–113.2 KB`), todos `<= 150 KB`.

### Fase 4A/4B (`v3.8.0`): Spike Fatorial de `32` Runs & Síntese Híbrida
Spike fatorial offline em `8` PRs congelados (`#978`, `#979`, `#980`, `#983`, `#989`, `#991`, `#992`, `#993`) × `4` braços = `32` chamadas `claude` (com checkpoint idempotente e pacing via `~/git/maestro`):

| Braço | Config | Sucesso | Findings (`c/h/m/l`) | FPs | Hits | Latência média | Custo total | Observação |
|---|---|---|---|---:|---:|---:|---:|---|
| **`B0`** | Baseline `sonnet` | `8/8` | `13` (`0C/0H/4M/9L`) | `1` (`#983` `R-295`) | `8` | `34.69s` | `$2.9863` | Base comparativa |
| **`B1`** | `+CTXB` rico + `PASSB_FOCUS` V1 `sonnet` | `8/8` | **`17`** (`0C/0H/7M/10L`) | **`0`** | `9` | `34.25s` | `$3.6350` | `#983` limpo; `#979` `3→4`; `1` escape `"placeholder"` em `#989` (pré-schema obrigatório) |
| **`B2`** | `+CTXB` rico + `PASSB_FOCUS_V2` + `SCHEMA v2` `sonnet` | `8/8` | `11` (`0C/0H/5M/6L`) | `0` | `9` | `29.46s` | `$3.6442` | Colapsou no `#979` (`0` findings + `"placeholder"`); `product_decisions` e `behavior_deltas` precisos em `6/6` PRs c/ `spec.md` e `[]` no `#992` |
| **`B3`** | `B1 + opus` | `8/8` | `15` (`0C/1H/8M/6L`) | `1` (`#983` `R-314` + `2` ruídos `low`) | `10` | `53.98s` | `$7.2776` | Delta `maestro` até pausa automática: `session_5h` `5% → 100%`, `weekly` `26% → 34%` |

- **Rollout (`v3.8.0`):** promovida a síntese híbrida **`B1 + Schema Product Decisions` (`sonnet`)** em `scripts/ai-review.sh`: `RC6_PASSB_RICH_CTX=1` (união deduplicada `<=15` Review Cards / `<=6500B` + contratos `B4` no `CTXB`), `PASSB_FOCUS` generalista (`B1`) + cláusulas anti-FP de manifesto/spec, `executive_summary` obrigatório em `SCHEMA`/`SCHEMA_B` (com `product_decisions` e `behavior_deltas` obrigatórios em `SCHEMA_B` e renderizados no `--post`), filtro anti-`"placeholder"` no merge e suíte `rc6-executive-and-tests.test.sh` ampliada para `8/8`.

---

## 10. Hardening para Repositórios Públicos (`Spec 004`, `2026-12-15`)

- **Modo `receipt` (*fail-closed*, opção `2A`) e relatório privado:**
  - `ai-review.sh --post` consulta `gh api repos/:owner/:repo --jq .visibility` em `REPO_ROOT` (`RC6_POST_MODE=auto|receipt|full`). Em `PUBLIC`, erro de consulta ou `RC6_POST_MODE` inválido, entra em `receipt`: publica apenas cabeçalho `RC6 — Independent AI Review`, cobertura e `**Introduced:** X critical · Y high · Z medium · W low` (compatível com `ai-review-gate.yml` no `dosiq` sem alterações no workflow), com `comments: []` e zero `total`, `pre_existing`, `selector.reason`, `manual_qa` ou prosa LLM.
  - O relatório completo vai para `.agent/reviews/pr-<N>.md` (*append-only* por rodada: `## Rodada K`, `R<K>-F<N>`, bloco `Status`) quando `.agent` passa na guarda `realpath` + `git ls-files` + `git check-ignore`; caso contrário desvia para `${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md` (`0700`/`0600`) e redige `summary` na persistência do `journal`.
- **Hardening de `reflect-gate.sh`, `ai-review.sh`, `engine-core.sh` e `setup.sh`:**
  - `verify_schema()` (`reflect-gate.sh`) consulta PostgREST com `limit=0`, lê `.env.local` via parser estático (sem `source`), envia credenciais via `curl -K` (`0600`, fora de `argv`) com `--max-redirs 0` e nunca despeja corpo HTTP cru em `evidence`/`refutation`.
  - `PR` validado estritamente como `^[0-9]+$` (`exit 2`); escritas em `/tmp` (`JSON_OUT`, fallback dumps, preamble keep, `rc6_status_init`) usam escrita atômica `0600` anti-symlink.
  - `setup.sh` detecta repos públicos (`--public`/`--private`/`--private-vault <path>`), adiciona `.agent` e `plans` **sem barra final** no `.gitignore` (cobrindo diretórios e symlinks), alerta sobre `git ls-files` e recusa vaults internos ou diretórios reais pré-existentes.
- **Operação e triagem `pre_existing`:**
  - Runbook `references/public-repo-security-ops.md` (3 cenários, limitações reais do *Temporary Private Fork* sem GitHub Actions/Vercel, *Private Vulnerability Reporting*, redação defensiva) alinhado a `skills/devflow-{code,ceremony}/SKILL.md` e `dosiq/docs/standards/AI_REVIEW.md` (`v1.7.0`).
  - Triagem obrigatória **Segurança vs Funcional** com **regra anti-buraco-negro**: todo `[!] Pre-existing` adiado exige destino rastreável na `nota:` (Issue/backlog para funcional; referência privada/Advisory para segurança).
- **Validação em campo (`SC-004`):** exercitado em produção no `dosiq#1008` (`12/12` chunks, `30` achados gravados e triados em `dosiq-moat/agent/reviews/pr-1008.md` sem exposição de findings no PR público).
