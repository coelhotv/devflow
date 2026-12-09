# Handoff Técnico — Evolução do `RC6` (`ai-review.sh`) no `DEVFLOW` × `DosIQ`

> **Propósito:** Dar contexto completo e verificado para uma sessão *fresh* que vai avaliar e comparar o `RC6` atual com outras abordagens/ferramentas de code review, sem precisar re-investigar o histórico em 3 repositórios.
> **Data do handoff:** `2026-12-09`
> **Escopo das evoluções documentadas:** `DEVFLOW` `v3.4.1 → v3.5.0` (e `HEAD` atual `fdda0c5`, `v3.6.0`) + memória `dosiq-moat` (`612/612` Review Cards) + padrão `dosiq` (`AI_REVIEW.md v1.5.0`).

---

## 1. TL;DR

Após o sunset do `gemini-code-assist[bot]` (`2026-07-17`), o `RC6` (`scripts/ai-review.sh`) evoluiu de um script simples de diff em duas frentes:
1. **Engenharia de contexto e resiliência (`v3.4.1`–`v3.4.2`):** resolveu o truncamento silencioso do `agy` (`~79,6K` tokens no Turn 1), trocou chunking alfabético por grafo de imports (`B1`), adicionou slicing de callees externos (`B2`), numeração `RIGHT` (`B3`), contratos `CON/ADR` (`B4`), seleção por chunk (`A1/A5`), effort adaptativo (`C2`), gate de reflexão determinístico (`C4`) e `612/612` *Review Cards* destilados localmente (`gemma4:12b-mlx`, `$0`).
2. **Alinhamento à decisão de produto (`v3.5.0`):** como o operador do DosIQ é executivo de produto (não revisor linha a linha em tempo integral), o RC6 passou a entregar **Resumo Executivo (Produto & Risco)** no topo do PR, **Extensão #9 (Test Quality Audit)** comparando código + testes juntos, **alerta mecânico (`0` LLM)** de arquivos críticos sem teste, injeção opcional de `spec.md` no Pass B e **Regra de Desempate por prova verificável** no `devflow-code`.

**Resultado empírico preliminar em produção (`39` PRs mergeados com RC6 `#950`–`#997`):**
- Densidade de findings subiu de **`0,87 → 4,78` findings / 1k LOC (`5,5×`)** (`1,42 → 4,50` findings/PR).
- `introduced` Critical+High subiu **`3,5×`** (`0,11 → 0,38`/PR).
- **`13/13` (`100%`)** dos PRs com findings pós-`v3.5.0` geraram commits explícitos de correção citando o RC6, e apenas `1/16` sofreu truncamento (sinalizado pelo guarda `@core 1.3.0`).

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
  - `scripts/ai-review.sh` — orquestrador principal (`RC6`).
  - `scripts/lib/engine-core.sh` (`@core 1.3.0`) — invocação headless, retry/backoff/breaker, detecção de truncamento e egress guard PII.
  - `scripts/rc6_graph_context.py` — `B1` (`chunk` por grafo), `B2` (`callees`), `B3` (`annotate-diff`), `B4` (`contracts`).
  - `scripts/rank_chunks.py` — `C2` (`HOT`/`NORMAL`/`COLD`) e cap `RC6_MAX_CHUNKS=8`.
  - `scripts/reflect-gate.sh` — `C4` pós-processador determinístico (`compile` via `tsc`, `schema` via PostgREST, `comment_only`, `rule_id_warning`, `corroborated_by_tool` `tsc`/`eslint`).
  - `scripts/second-opinion.sh` — `C6` segunda opinião fria sobre `spec`/`plan`/`analysis` (`--tier2`, grounding limitado).
  - `skills/devflow-code/SKILL.md` — protocolo `C1` (inclui `REVIEW CARDS QUICK-REF`), `RC5`, `RC6` e *Regra de Desempate*.
- **Seletor & Compilação (`dosiq`):**
  - `scripts/select-rules.mjs` — seletor zero-deps (`--paths`, `--related-paths`, `--diff-file`, `--format card|full`, `--limit`, `--no-graph`).
  - `scripts/compile-review-cards.mjs` — validador e gerador de overlay de *Review Cards*.
  - `docs/standards/AI_REVIEW.md` (`v1.5.0`) — manual operacional e receitas para agentes coders.
- **Memória versionada (`dosiq-moat`, consumida via `.agent/memory` no `dosiq`):**
  - `agent/memory/review_cards.json` — `612/612` cards validados (`100%` das regras ativas).
  - `agent/memory/compiled_rules_index.json` — `612` regras compiladas (todas com `review_card` preenchido).

### Defaults Importantes em Produção (`ai-review.sh`)
- `RC6_ENGINE_AGY=1` (Pass A no `agy`; `=0` força `claude`) · `RC6_ENGINE_CLAUDE=1` (Pass B Tier 2 no `claude`; `=0` cai para `agy` chunked).
- `RC6_CTX_TOTAL_MAX=150000` · `RC6_MAX_CHUNKS=8` · `RC6_AGY_TRUNC_TOKENS=78000` · `RC6_PACK_FILTER=auto`.
- `RC6_CHUNK_SCOPE=1` (`A1`) · `RC6_SELECTOR=1` · `RC6_SELECTOR_FORMAT=card` (`A2`) · `RC6_SELECTOR_RELATED=1` (`A5`).
- `RC6_GRAPH_CHUNK=1` (`B1`) · `RC6_CALLEES=1` (`B2`, cap `12000B`) · `RC6_DIFF_LINE_NUMS=1` (`B3`) · `RC6_CONTRACTS=1` (`B4`, cap `6000B`).
- `RC6_ADAPTIVE_EFFORT=auto` (`C2`) · `RC6_REFLECT=annotate` (`C4`) · `RC6_LANG=pt-BR` · `RC6_RULE_GRAPH=0` (opt-in) · `RC6_SPEC_FILE=auto` (Pass B only, cap `3000B`).

---

## 3. Linha do Tempo das Melhorias Implementadas

| Marco / Versão | Commits principais | O que foi entregue |
|---|---|---|
| **Benchmark & `v3.4.1`** | `devflow` `58ca2ce`, `91dc496` | Benchmark empírico `agy 1.5.13` (`dosiq#971`): parede de `~79,6K` tokens no Turn 1. Trouxe `DIFF` antes de `FULL FILES`, detecção de truncamento (`num_turns` + `cache_read`), `RC6_MAX_CHUNKS=8`, `RC6_AGY_PASSB_MODEL=gemini-4-neon-high` e `coverage.selector` visível. |
| **Ciclo pré-`jev` `v3.4.2`** | `devflow` `0f023a3`, `f6f64fb`, `49f7af1` | `A1/A5` (seletor/DETAIL por chunk + `--related-paths`), `A2` (`--format card` default), `B1/B2` (grafo + callees), `B3/B4` (linhas `RIGHT` + contratos), `C2` (`HOT/NORMAL/COLD`), `RC6_ENGINE_AGY=0`, `RC6_LANG=pt-BR`, `C4` (`reflect-gate.sh` expandido) e `C6` (`second-opinion.sh` com grounding). |
| **Review Cards (`499 → 612/612`)** | `dosiq-moat` `414582f` (`499`), `483f621` (`612`) | Destilação offline em Mac mini com Ollama `gemma4:12b-mlx` (`card_only`): `1.152.339 B → 202.935 B` (`-82,4%`, média `~331 B`/card, `0` regressão no `C7`). |
| **Virada de Produto `v3.5.0`** | `devflow` `39c8520` + `dosiq` `eff35d7c` | `executive_summary` opcional no schema + bloco **Resumo Executivo (Produto & Risco)** no PR (Pass B > Pass A); **Ext #9 (`Test Quality Audit`)**; alerta mecânico `test_coverage_alert` (`0` LLM); `RC6_SPEC_FILE` no Pass B (`<=3000B`); *Regra de Desempate* no `devflow-code`; receitas `C1`/`RC5` com `--format card` no `AI_REVIEW.md v1.5.0`. |
| **Pós-ciclo (`v3.6.0`)** | `devflow` `fdda0c5` | Higiene de código, C5 linter-first, deflação de `automated_by` e piloto pre-smoke (fora do escopo direto do RC6, mas é o `HEAD` atual do repo). |

> **Pendência técnica conhecida:** no `dosiq`, o commit `8038f93` que faz `scripts/compile-memory-index.mjs` ler automaticamente o sidecar `review_cards.json` ficou na branch `fix/128-a-fullscreen-sheet` (ainda não estava na `main` em `2026-11-26`). Na consolidação dos `612/612` cards em `dosiq-moat`, o merge do sidecar no `compiled_rules_index.json` foi aplicado logo após compilar.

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

---

## 5. Evidência Empírica Medida

### 5.1. Benchmark Offline no Corpus `C7` (`17` PRs reais, `28` regras esperadas, `078 n=6`)
- **`B1` (coesão de grafo):** coesão `prod ↔ prod` por chunk subiu de `26,7%` para **`57,5%`** (`52,2%` mesmo sem `.graftroom/`).
- **Seletor `prod` (`--no-graph --related-paths`) pós-`499` Review Cards:** `R@5 = 13/28 (46,4%)`, `A1_s@5 = 8/28 (28,6%)`, `nw_s@5 = 15/28 (53,6%)`, `R@20 = 16/28 (57,1%)`, `R@60 = 19/28 (67,9%)`, `078 R@5 = 4/6`.
- **Expansão `499 → 611` cards (`H`/`I`/`J`):** zero regressão em nenhuma métrica do `C7` (`078=4/6`), compressão total `-82,4%`.

### 5.2. Produção no DosIQ — Antes × Transição × Depois (`39` PRs mergeados com RC6 `#950`–`#997`, `2026-11-13` a `2026-12-06`)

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

### 5.3. Suítes Offline do `RC6` (`devflow/tests/`, zero chamadas de LLM real)
Última execução completa antes do bump de docs (`v3.5.0`, `task-1841`, `exit 0`):
- `tests/rc6-executive-and-tests.test.sh`: `5/5`
- `tests/rc6-coverage-types.test.sh`: `9/9`
- `tests/rc6-resilience.test.sh`: `40/40`
- `tests/rc6-truncation-and-selector.test.sh`: `73/73`
- `tests/no-core-shadowing.test.sh`: `5/5`
- `tests/ai-review-no-agent.test.sh`: `3/3`
- (Também existem `tests/second-opinion.test.sh` `30/30` e `scripts/reflect-test.sh`, rodados na `v3.4.2`.)

---

## 6. Ganhos Implícitos & Propriedades Estruturais

Ao comparar o `RC6` contra alternativas externas (CodeRabbit, Copilot PR Review, BugBot, Greptile, `open-code-review` delegation, Claude/Codex GitHub Actions, etc.), estas propriedades costumam passar despercebidas se olhar só recall:

1. **Independência por construção (`NO TOOLS` + processo frio):** diferente de agentes de review que rodam no mesmo contexto ou com acesso a tools/bash sobre diff hostil, o RC6 isola o modelo (`--tools ""`, `--disable-slash-commands`, `--setting-sources ""`) e barra PII antes do egress.
2. **Diversidade de vendor em Tier 2 a custo marginal `~$0`:** Pass A (`agy`/Gemini) + Pass B (`claude`) via OAuth local evita ponto cego correlacionado de modelo único sem pagar API por token.
3. **Alavancagem dupla dos `Review Cards` (`612/612`):** o mesmo artefato compilado melhora o `RC6` e serve de referência rápida (`~4–5 KB`) para o coder em `C1` e `RC5`, prevenindo o bug antes do PR.
4. **Cobertura honesta e explícita:** o RC6 nunca diz "approved/clean" em silêncio quando pula `.sql`/`.kt`/`.sh`, estoura `RC6_MAX_CHUNKS`, trunca Turn 1 ou perde um pass — ele marca `partial=true` e exige declaração humana da lacuna.
5. **Interface calibrada para não-programador full-time:** o executivo de produto decide o merge com veredicto, risco de usuário e checklist de QA manual, apoiado pela *Regra de Desempate* (o coder não pode descartar `CRITICAL`/`HIGH` sem prova executável ou `arquivo:linha`).

---

## 7. Limitações Conhecidas & Eixos de Comparação para a Próxima Sessão

### Limitações em aberto no `RC6` atual
- **Tipos não-JS fora do loop principal:** `.sql`, `.swift`, `.kt`, `.py`, `.sh` continuam fora dos `CODE_GLOBS` do RC6 (dependem de gates L0 como `lint:migration-grants` e revisão humana).
- **Recall de catálogo `A1_s@5` em `28,6%` (`nw_s@5` `53,6%`):** regras ainda dependem de `paths` + `diff_triggers` + `keywords`; mudanças puramente semânticas sem trigger lexical podem não subir ao Top-5.
- **Tier 1 usa apenas Pass A (`agy`):** só Tier 2 tem diversidade `agy + claude` por padrão (e *Executive Summary* holístico sem consolidação por chunk).
- **Sem análise *cross-PR* ou execução em sandbox no review:** o `reflect-gate` valida `tsc`/`eslint`/PostgREST, mas o RC6 em si é análise estática sobre diff + arquivos + callees (`1-hop`), não roda a suíte nem faz fuzzing do PR.
- **Manutenção distribuída em 3 repos (`devflow`, `dosiq`, `dosiq-moat`):** exige disciplina de sincronização (ex.: `8038f93` ainda na branch do `dosiq`).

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
