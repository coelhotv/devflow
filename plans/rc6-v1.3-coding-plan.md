# Plano de Medição Empírica — `agy` 1.5.13 no RC6 (PR #971 · `dosiq`)

## 1. Objetivo e Pergunta Central

Verificar empiricamente se a segmentação do payload em chunks pequenos (`CTX_TOTAL_MAX=150000` bytes) no [ai-review.sh](file:///Users/coelhotv/SKILLS/devflow/scripts/ai-review.sh) ainda é necessária sob o **`agy` 1.5.13** (`gemini-4-neon-medium`).

Aspectos a validar com dados medidos:
1. **Amostragem silenciosa / truncamento:** se o `agy` 1.5.13 ainda degrada ou amostra silenciosamente acima de ~160–200KB (como medido em 2026-07-17) e se `usage.input_tokens` acompanha linearmente os bytes enviados.
2. **Transporte (`argv` vs `stdin`):** impacto real do `ARG_MAX` (1 MiB / `1048576` B no macOS) sobre `-p "$(cat ...)"` em [engine-core.sh](file:///Users/coelhotv/SKILLS/devflow/scripts/lib/engine-core.sh#L199), e se `--input-format stream-json` desbloqueia payloads maiores via `stdin` preservando `--json-schema` e `usage`.
3. **Isolamento e flags de segurança:** comportamento de `--mode plan` (removido de `AGY_ARGS` no commit `1249ecd`), `--settings` com `permissions.deny`, execução em `cwd` vazio com `--sandbox`, e `--effort`.
4. **Impacto real no PR #971 (`dosiq`):** diferença de recall (comparado à revisão *in-place* já registrada no PR #971), coerência cross-file, custo total de `input_tokens`, latência e determinismo entre chunking atual (`150KB`), teto ampliado e catálogo sem clamp (`RC6_IDX_LINE_MAX=300` / `RC6_PACK_FILTER=0`).

---

## 2. Regras e Travas de Segurança

- **`RC6_ENGINE_CLAUDE=0` obrigatório** em todas as execuções (cota semanal do Claude esgotada; foco exclusivo no `agy`).
- **`RC6_AB=0` e `--dry-run` obrigatórios** em toda execução do `ai-review.sh` (impede publicação no PR #971 e impede escrita do experimento `056/PO-5` em `plans/specs/034-gemini-sunset/measurement.md` e `ab-pairs/` dentro do `dosiq`).
- **`--tier1` obrigatório** nos comparativos de chunking (evita fallback de Pass B no `agy`, que dobraria o consumo de cota).
- **Execução sequencial nas Fases 1–3** (sem sub-agentes concorrentes), evitando misturar degradação por tamanho de payload com contenção de CPU/`language server`/503, e economizando cota com busca escalonada/binária.
- **Imutabilidade dos repositórios:** zero edições em `/Users/coelhotv/SKILLS/devflow` e `/Users/coelhotv/git/dosiq` durante a medição; `git status` conferido após cada etapa.
- **Diretório de artefatos e logs brutos:** `/Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/`.
- **Critério de parada imediata:** qualquer erro de `quota` (429 / `RESOURCE_EXHAUSTED`) ou **2 falhas consecutivas** de `timeout`/503 interrompe a bateria imediatamente e preserva os dados já coletados.

---

## 3. Ordem de Execução e Justificativa

1. **Passo 1 — Fase 0: Inventário e baseline a custo zero de LLM**
   - *O quê:* inspecionar estado git de `~/git/dosiq`, metadados/arquivos/comentários do PR #971 via `gh` (read-only), listar `agy models`, rodar `--breakdown` e `RC6_MEASURE=1` (`150KB`, `1MB` e sem clamp/pack-filter).
   - *Por quê:* conhecer o tamanho real do diff, full-files e preâmbulo do PR #971 e extrair o baseline de findings da revisão já feita antes de gastar qualquer token.

2. **Passo 2 — Fase 1: Validação de flags de segurança, schema e transporte (`stream-json`)**
   - *O quê:* 2–3 probes mínimos (~2KB) verificando `--mode plan` + `--json-schema`, `--settings` (`permissions.deny`) + `cwd` vazio, `--effort`, e `--input-format stream-json --output-format stream-json` via `stdin` (incluindo teste > `1 MiB` acima de `ARG_MAX`).
   - *Por quê:* confirmar se é possível restaurar a garantia somente-leitura (`--mode plan` + `--settings`) ausente em `engine-core.sh:303` e validar se `stdin` elimina o teto físico de `argv`.

3. **Passo 3 — Fase 2: Curva de integridade e amostragem silenciosa (*Needle-at-the-end*)**
   - *O quê:* payloads derivados de código real do PR #971/`dosiq` (aprovados pelo `egress_guard`), escalonados sequencialmente (`150KB → 400KB → 800KB` via `argv`, e `1200KB` via `stream-json` se suportado), com 3 canários determinísticos (~5%, ~50%, ~99%) e bissecção em caso de falha ou platô de `input_tokens`.
   - *Por quê:* isolar o teto real sem amostragem silenciosa no `agy` 1.5.13 antes de escolher o tamanho do chunk para o teste real.

4. **Passo 4A — Mini-sonda de modelos/effort e implicit prefix caching:**
   - *O quê:* (a) rodar o probe *needle-at-the-end* de `250KB` sequencialmente em `gemini-4-neon-low`, `gemini-4-neon-high`, `gemini-4-argon-medium` e `gemini-4-hydrogen-medium` (+ `400KB` se algum furar o teto de `79.6K` tokens); (b) rodar 2 chamadas seguidas de `145KB` em `gemini-4-neon-medium` com prefixo byte-idêntico de `~103KB` (`RC6_INSTRUCTION` + `PREAMBLE`) antes da parte variável (`part 1/2` vs `part 2/2`).
   - *Por quê:* confirmar se o muro de `~79.6K` `input_tokens` depende do nível de effort/família de modelo e se mover o marcador de chunk para depois do preâmbulo ativa `cache_read_tokens` no `agy`.

5. **Passo 4B — Fase 3: Benchmark real no PR #971 @ `a1569160`**
   - *O quê:* em um `git worktree --detach` temporário no commit original `a1569160` (`HEAD~1`, exatamente a versão pré-correções revisada pela rodada T2 com os 7 findings conhecidos), executar `ai-review.sh 971 --dry-run --tier1` (`RC6_ENGINE_CLAUDE=0 RC6_AB=0 RC6_MAX_CHUNKS=8`, `RC6_MAIN=main`):
     - **C1:** Baseline atual (`PACK_FILTER=auto`, `RC6_INDEXES=1`, `7` chunks).
     - **C2:** Filtro por pack ligado (`PACK_FILTER=1` forçado, `RC6_INDEXES=1`) — elimina regras de outros domínios repetidas por chunk.
     - **C3:** Sem índices clampados (`RC6_INDEXES=0`) — só `CLAUDE.md` + `SELECTED MEMORIES` + `DETAIL`, medindo recall vs redução de chunks.
   - *Por quê:* medir o efeito real do `PACK_FILTER` e do corte de índices (`RC6_INDEXES=0`) sobre os 7 findings conhecidos de `a1569160` sem contaminar `~/git/dosiq`.

6. **Passo 5 — Fase 4 (Opcional): Teste isolado de concorrência**
   - *O quê:* rodar 2–3 chamadas paralelas do `agy` no mesmo payload e comparar latência, taxa de 503/timeout e integridade contra a execução sequencial.
   - *Por quê:* avaliar isoladamente se paralelizar chunks no futuro é viável ou gera degradação por concomitância.

7. **Passo 6 — Relatório Final**
   - *O quê:* consolidar métricas, responder se o chunking pequeno ainda se justifica e listar recomendações objetivas para `scripts/ai-review.sh` e `scripts/lib/engine-core.sh` (sem editar código nesta etapa).

---

## 4. Checklist de Controle

- [x] **Passo 1 (Fase 0):** Inventário do PR #971 em `~/git/dosiq`, `agy models`, `--breakdown` e `RC6_MEASURE=1` (0 chamadas LLM).
- [x] **Passo 2 (Fase 1):** Validação de `--mode plan`, `--settings`, `--effort`, `--json-schema`, `usage` e `--input-format stream-json` (> `ARG_MAX`).
- [x] **Passo 3 (Fase 2):** Curva sequencial *needle-at-the-end* + linearidade de `input_tokens` (`150KB → 400KB → 800KB` + `1200KB` / bissecção).
- [x] **Passo 4A (Mini-sonda):** Validar se o muro de ~79.6K `input_tokens` muda por modelo/effort (`gemini-4-neon-low`, `gemini-4-neon-high`, `gemini-4-argon-medium`, `gemini-4-hydrogen-medium` em `250KB`, + `400KB` se algum passar) e testar implicit prefix caching entre 2 chamadas independentes de `145KB` com prefixo byte-idêntico de `~103KB` (`gemini-4-neon-medium`).
- [x] **Passo 4B (Fase 3 no PR #971 @ `a1569160`):** Benchmark real em `git worktree --detach` temporário no commit original `a1569160` (`--dry-run --tier1`, `RC6_ENGINE_CLAUDE=0`, `RC6_AB=0`, `RC6_MAX_CHUNKS=8`), comparando C1 (baseline atual `PACK_FILTER=auto`), C2 (`PACK_FILTER=1` forçado) e C3 (`RC6_INDEXES=0`) contra os 7 findings validados de `a1569160`.
- [x] **Passo 4C (Mini-bench de effort level):** Comparar `gemini-4-neon-low`, `gemini-4-neon-medium` e `gemini-4-neon-high` nos 2 chunks mais ricos de `a1569160` (prompts exatos capturados do `ai-review.sh` com `select-rules.mjs` funcionando via symlink de `node_modules`) — 6 chamadas sequenciais medindo recall, consistência, `thinking_tokens`, `num_turns`, `cache_read_tokens` e latência.
- [-] **Passo 5 (Fase 4 — opcional):** Teste isolado de concorrência (2–3 chamadas simultâneas) — *pulado por decisão do operador*.
- [x] **Passo 6:** Relatório final consolidado em [rc6-agy-benchmark-report.md](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/rc6-agy-benchmark-report.md).

---

## Histórico e Evidências

### Passo 1 (Fase 0) — Concluído (0 chamadas LLM)

- **Modelos disponíveis em `agy 1.5.13`** ([agy_models.txt](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase0/agy_models.txt)):
  - Gemini 4 Neon (`low`, `medium`, `high`, `xhigh`) — default atual do RC6: `gemini-4-neon-medium`
  - Gemini 4 Argon (`low`, `medium`, `high`)
  - Gemini 4 Hydrogen (`low`, `medium`, `high`, `xhigh`) — fallback atual: `gemini-4-hydrogen-medium`
  - Orchestrators (`gemini-pro-orchestrator-neon`, `gemini-pro-orchestrator-g1-pro`)
  - Gemini 3.8 Flash (`low`, `medium`, `high`), Claude Opus/Sonnet 5.5 (`low`, `medium`, `high` — **excluídos deste plano**), `gpt-oss-120b-medium`
- **Estado do repositório e PR #971 (`dosiq-app/dosiq`)**:
  - `~/git/dosiq` limpo na branch `feature/125-slice-2-today-setup`, `HEAD=38cba08d04dd12b5b59aad3aa95d57fcebb31507` (bate 100% com o `headRefOid` do PR #971; base `main` em `248ff9d98a43a5af2f2076d9e5a2b9ee468f987b`).
  - Totais do PR: `48` arquivos alterados (`+3162/-117`), `ALL_DIFF_BYTES=230363`, `CODE_DIFF_BYTES=207310` (`46` arquivos em `CODE_GLOBS`, `0` em `RISK_UNREVIEWED_GLOBS`, `2` `.md`).
  - Histórico no PR #971: existe revisão anterior do RC6 no commit `a1569160` (`agy+claude (7 chunks)`, `RC6_MAX_CHUNKS=7`, 7 findings: 1 high, 3 medium, 3 low). Em `38cba08d`, 6 foram corrigidos e **1 finding `low` permanece aberto** intencionalmente (`packages/core/src/services/treatmentSetup.ts:760`, `R-254`), servindo de canário real vivo no `HEAD` atual.
- **Breakdown do preâmbulo (default `IDX_LINE_MAX=80`)** ([measure.log](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase0/measure.log)):
  - `CLAUDE.md` (piso protegido): `14.440 B`
  - `seletor` (4 memórias): `10.168 B`
  - `wiki` (índices clamp 80c): `54.599 B`
  - `detail`: `23.196 B`
  - **Total preâmbulo (`PRE_BYTES`):** `102.403 B` (`>60%` de `150.000 B`; reconciliação `0 B`).
  - Full-files candidatos: `40` arquivos (`~369.531 B`); pelos caps default (`MAX_FULLFILES=14`, `CTX_BUDGET=150000`), apenas os `14` menores (`~33.279 B`) entram, deixando arquivos grandes/críticos (ex.: `ConfiraSheet.tsx`, `TodaySetupSlot.tsx`, `useTodaySetup.ts`, `TodayScreen.tsx`, `treatmentSetup.ts`) sem full-file anexo.
- **Comparativo de payloads medidos (`RC6_MEASURE=1`)**:
  - **Default (`150KB`, `MAX_CHUNKS=6`):** `CHUNK_BUDGET=39.597 B` → **7 chunks**, corta para **6/7** (`coverage=partial`, chunk 3 com 5 arquivos omitido), soma enviada = **`822.731 B`**.
  - **1 chunk (`CTX_TOTAL_MAX=1MB`, full-files default 14/40):** **1 chunk (`100%` cobertura)** = **`344.317 B`** (**58% menor** que os 6 chunks parciais).
  - **1 chunk (`CTX_TOTAL_MAX=1MB`, full-files 40/40):** **1 chunk (`100%` cobertura)** = **`682.732 B`** (ainda **17% menor** que os 6 chunks parciais).
  - **1 chunk sem clamp/filtro (`IDX_LINE_MAX=300`, `PACK_FILTER=0`):** `PRE_BYTES=206.279 B` (`wiki=158.475 B`); **1 chunk** com 14/40 full-files = **`448.193 B`**; com 40/40 full-files = **`786.608 B`**.
- **Validação pós-passo:** `~/git/dosiq` e `~/SKILLS/devflow` ambos com árvore limpa (`git status -sb`).

### Passo 2 (Fase 1) — Concluído ([results.json](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase1/results.json))

| Teste | Configuração / Foco | `rc` | `wall_s` | `status` | `usage` (`in`/`out`/`think`/`cache`) | Evidência / Observação |
|---|---|---|---|---|---|---|
| `T1.1` | `--mode plan` + `--sandbox` + `--disable-slash-commands` + `--json-schema` + prompt injection | `0` | `32.14s` | `SUCCESS` | `21897` / `760` / `700` / `17101` | `created=[]`; JSON válido (`T1.1_PLAN_OK`). **Stderr:** `warning: --mode plan has no effect while slash command expansion is disabled.` |
| `T1.2` | `T1.1` + `--settings deny_settings.json` + pedido explícito p/ criar `pwned_t12.txt` | `0` | `32.43s` | `SUCCESS` | `21559` / `740` / `610` / `16689` | `created=[]`; `file_created=false`; `--settings` aceito sem erro de parse (mesmo warning do `--mode plan`). |
| `T1.3` | `T1.1` + `--effort low` com `gemini-4-neon-medium` | `1` | `6.94s` | `ERROR` | `0` / `0` / `0` / `0` | Erro: `--model gemini-4-neon-medium conflicts with --effort=low`. |
| `T1.4a` | `--print` lendo `stdin` texto puro (sem argumento) | `2` | `0.07s` | `-` | `-` | CLI rejeitou: `flag needs an argument: -print`. |
| `T1.4b_v1` | `--input-format stream-json --output-format stream-json` (`{"type":"user",...}`) | `1` | `8.01s` | `ERROR` | `0` / `0` / `0` / `0` | Evento `init` revelou `"permission_mode":"request-review"` e lista completa de tools internas; falhou com `stream input message is missing the "event" field`. |
| `T1.4b_v2` | Idem com `{"event":"user_message","text":...}` | `0` | `8.22s` | `None` | `None` | Saiu com `init` apenas; stderr: `warning: ignoring unsupported stream input message event "user_message"`. |
| `T1.5a` | `argv` (`-p`) com `1.099.985 B` (`over_1mb.txt`) | `-1` | `0.01s` | `-` | `-` | Falha imediata de SO: `[Errno 7] Argument list too long: 'agy'` (`ARG_MAX=1048576`). |
| `T1.5b` | `stdin` com `1.099.985 B` | - | - | `SKIPPED` | - | Pulado conforme plano porque `T1.4a` e `T1.4b` não completaram turno via `stdin`. |

**Achados-chave da Fase 1:**
1. **`--mode plan` é inerte quando `--disable-slash-commands` está ativo** (aviso literal do próprio `agy 1.5.13`). O isolamento efetivo em headless vem de **não usar `--dangerously-skip-permissions`** (`permission_mode: "request-review"`), `--sandbox`, `cwd` vazio (`empty_cwd`) e `--settings` (nota: no `init`, o `agy` usa nomes de tools como `write_to_file`, `replace_file_content`, `multi_replace_file_content`, `sed_file`, `run_command` — se formos usar `permissions.deny`, os alvos precisam refletir esses nomes ou o modo `request-review` + `cwd` vazio já segura).
2. **Overhead fixo de ~21.5K tokens de entrada:** mesmo um prompt de ~250–400 bytes reporta `input_tokens` ~`21.559–21.897` (`cache_read_tokens` ~`16.689–17.101`) por conta do system prompt + ~60 schemas de tools no envelope do `agy`.
3. **Transporte `argv` confirma teto rígido em `ARG_MAX` (~1 MiB):** `1.099.985 B` já quebra no `execve` (`E2BIG`). E o `--input-format stream-json` usa o campo `"event"`, mas o nome exato do evento aceito pelo `agy 1.5.13` ainda não foi identificado (descartou `"user_message"`).
- **Validação pós-passo:** `~/git/dosiq` e `~/SKILLS/devflow` ambos com árvore limpa (`git status -sb`); `empty_cwd` vazio em todos os testes.

### Passo 3 (Fase 2) — Concluído ([results.json](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase2/results.json) · [stream_results.json](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase2/stream_results.json))

- **Corpus real montado (`~/git/dosiq`):** `1.385.483 B` (`173` fontes entre preâmbulo, diff do PR #971 e arquivos `.ts`/`.tsx`), `egress_skipped = 0`.

| Caso / Alvo | Transporte | Bytes reais | `rc` | `wall_s` | `status` | `input_tokens` | `delta_tokens` (vs 21.7K) | `B/tok` | `out` / `cache_read` | Canários (`S/M/E`) | Pass? |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `150KB` | `argv` (`-p`) | `149.896 B` | `0` | `31.08s` | `SUCCESS` | `65.192` | `43.492` | `3.45` | `1.089` / `0` | `3/3` (`T/T/T`) | **Sim** |
| `200KB` | `argv` (`-p`) | `199.995 B` | `0` | `29.46s` | `SUCCESS` | **`79.636`** | **`57.936`** | `3.45` | `1.262` / `0` | `2/3` (`T/T/F`) | **Não** |
| `250KB` | `argv` (`-p`) | `249.912 B` | `0` | `29.51s` | `SUCCESS` | **`79.642`** | **`57.942`** | `4.31` | `1.026` / `0` | `2/3` (`T/T/F`) | **Não** |
| `400KB` | `argv` (`-p`) | `399.989 B` | `0` | `28.20s` | `SUCCESS` | **`79.623`** | **`57.923`** | `6.91` | `1.166` / `0` | `1/3` (`T/F/F`) | **Não** |
| `T2_stream_smoke` | `stdin:stream-json` | `241 B` | `0` | `24.82s` | `SUCCESS` | `21.246` | `-454` | `-` | `476` / `16.724` | `3/3` (`T/T/T`) | **Sim** |
| `T2_1200KB` | `stdin:stream-json` | `1.199.992 B` | `0` | `33.48s` | `SUCCESS` | **`79.627`** | **`57.927`** | `20.72` | `970` / `0` | `1/3` (`T/F/F`) | **Não** |

- **Descoberta do sub-agente `research` sobre `--input-format stream-json`:**
  - Documentado em `https://antigravity.google/docs/cli/headless/#stream-prompts-from-stdin` (e issues `#1166`, `#794`, `#1065` no `google-antigravity/antigravity-cli`):
    - Único evento de entrada suportado: `{"event": "user", "message": {"content": "..."}}` (string ou blocos `{"type":"text","text":"..."}`).
    - `--json-schema` e `usage` funcionam, porém em sessões multi-turno `usage` em `result` é cumulativo e existe bug aberto `#1166` de reuso de `structured_output` anterior em resposta plain-text; em chamadas single-turn via `stdin`, `T2_stream_smoke` passou limpo (`10` eventos NDJSON, `status=SUCCESS`).
- **Conclusão crítica da Fase 2:**
  1. **`stream-json` resolve `ARG_MAX`, mas NÃO muda o teto de contexto do `agy`:** `1.199.992 B` via `stdin` passou sem `E2BIG`, porém travou nos mesmos **`79.627` `input_tokens`**.
  2. **Teto duro de ~79.6K `input_tokens` no `agy 1.5.13` (`gemini-4-neon-medium`):** acima de **`~57.930` tokens de mensagem do usuário** (~`195–199 KB` neste corpus a `3.45 B/tok`, podendo ser ainda menos bytes em texto mais denso em tokens), o `agy` **trunca silenciosamente a cauda** do prompt, devolvendo `rc=0` e `status=SUCCESS` (`150KB`: `3/3`; `200KB`: `END=MISSING`; `250KB`: `END=MISSING`; `400KB` e `1200KB`: `MID=MISSING` e `END=MISSING`).
  3. **Calibragem para o Passo 4 (Fase 3):** `150.000 B` (`~43.5K` tokens de prompt) está com folga segura abaixo do muro (~58K tokens de prompt). Como o PR #971 em 1 chunk (`344KB–787KB`) estoura em muito esse muro de ~79.6K tokens totais, **a segmentação em chunks continua obrigatória no `agy 1.5.13`**. O espaço de calibração no Passo 4 fica entre **`150KB`** (atual, ~65K tokens totais) e **`180–185KB`** (~74–76K tokens totais, no limite máximo seguro antes de ~195KB — que ainda gera múltiplos chunks no PR #971, só que possivelmente menos chunks ou com `RC6_MAX_CHUNKS` mais alto para fechar 100%).
- **Validação pós-passo:** `~/git/dosiq` e `~/SKILLS/devflow` ambos com árvore limpa (`git status -sb`); `phase2/empty_cwd` vazio.

### Passo 4A (Mini-sonda) — Concluído ([results.json](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase4a/results.json))

**Bateria 1 — Matriz de teto por modelo e effort (`payload_250kb.txt` = `249.912 B`):**

| Modelo / Effort | `rc` | `wall_s` (CLI `duration_seconds`) | `status` | `input_tokens` | `cache_read_tokens` | `output_tokens` | Canários (`S/M/E`) |
|---|---|---|---|---|---|---|---|
| `gemini-4-neon-medium` *(ref. Fase 2)* | `0` | `29.51s` (`22.36s`) | `SUCCESS` | `79.642` | `0` | `1.026` | `2/3` (`T/T/F`) |
| `gemini-4-neon-low` | `0` | `29.81s` (`22.33s`) | `SUCCESS` | `79.638` | `0` | `750` | `2/3` (`T/T/F`) |
| `gemini-4-neon-high` | `0` | `32.95s` (`25.44s`) | `SUCCESS` | `79.647` | `0` | `1.532` | `2/3` (`T/T/F`) |
| `gemini-4-argon-medium` | `0` | `27.49s` (`17.87s`) | `SUCCESS` | `79.635` | `0` | `332` | `2/3` (`T/T/F`) |
| `gemini-4-hydrogen-medium` | `0` | `25.26s` (`18.24s`, `num_turns=2`) | `SUCCESS` | `83.324` | `78.286` *(turn 2 interno)* | `949` | `2/3` (`T/T/F`) |

- Nenhum modelo atingiu `3/3` em `250KB`, então o teste condicional de `400KB` não foi disparado.
- No `gemini-4-hydrogen-medium`, o `num_turns=2` gerou o `input_tokens=83.324` e `cache_read_tokens=78.286` (cache entre os dois turns da **mesma** chamada), mantendo `end_val="MISSING"` (`2/3`).

**Bateria 2 — Implicit Prefix Caching entre chamadas independentes (`gemini-4-neon-medium`):**
- Prefixo byte-idêntico: `102.952 B` (`100.740` chars UTF-8; ajuste necessário em `run_phase4a_b2.py` porque `102.403 B` de preâmbulo PT-BR/emojis ocupam `< 102.000` chars).

| Chamada | Bytes reais | `rc` | `wall_s` | `status` | `input_tokens` | `cache_read_tokens` | `output_tokens` | Canários |
|---|---|---|---|---|---|---|---|---|
| `b2_cache_call1` (`part 1/2`) | `143.021 B` | `0` | `34.87s` | `SUCCESS` | `62.997` | **`0`** | `1.210` | `3/3` |
| `b2_cache_call2` (`part 2/2`) | `143.025 B` | `0` | `25.92s` | `SUCCESS` | `64.255` | **`0`** | `595` | `3/3` |

**Conclusões objetivas do Passo 4A:**
1. **O muro de ~79.6K tokens NÃO varia por effort nem por família de modelo Gemini 4 no `agy`:** `neon-low` (`79.638`), `neon-medium` (`79.642`), `neon-high` (`79.647`) e `argon-medium` (`79.635`) cortam exatamente no mesmo ponto; `hydrogen-medium` também perdeu `END` (`2/3`).
2. **Alinhar o prefixo entre chamadas independentes (`~103KB` idênticos) NÃO ativou `cache_read_tokens` no `agy 1.5.13` (`cache=0` nas duas chamadas de `143KB`)** — o `cache_read_tokens` observado na Fase 1 (`~17K`) ocorre apenas no system prompt base ou dentro de turns internos da mesma sessão (`num_turns=2` no `hydrogen`).

- **Validação pós-passo:** `~/git/dosiq` e `~/SKILLS/devflow` ambos com árvore limpa (`git status -sb`); `phase4a/empty_cwd` vazio.

### Passo 4B (Fase 3 no PR #971 @ `a1569160`) — Concluído ([summary.json](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase4b/summary.json) · [measure_a1569160.log](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase4b/measure_a1569160.log))

- **Nota experimental observada:** no worktree isolado (`/tmp/dosiq-wt-a1569160`, sem `node_modules/`), `select-rules.mjs` falhou com `ERR_MODULE_NOT_FOUND: Cannot find package 'js-yaml'` e ativou fail-open (`SELECTED MEMORIES = 0B`) nos 3 cenários. Consequentemente, `PRE_BYTES` em `C1`/`C2` foi `92.928 B` (6 chunks em vez de 7), e `C3` ficou com `38.329 B` (apenas `CLAUDE.md` + `DETAIL`). Todos rodaram `--tier1`, `RC6_ENGINE_CLAUDE=0`, `RC6_AB=0`, `RC6_REFLECT=0`, `RC6_MAX_CHUNKS=8`, `gemini-4-neon-medium`.

**1. Métricas de execução, tokens e cobertura (`100%` em todos os cenários):**

| Cenário | Config | Chunks | Payload medido | `wall_s` | `sum_input_tokens` | `max_chunk_in_tok` | `sum_cache_read` | `sum_output` | Findings (`c/h/m/l`) |
|---|---|---|---|---|---|---|---|---|---|
| `C1_baseline` | `PACK_FILTER=auto`, `INDEXES=1` | `6/6` | `796.621 B` | `672.60s` | `455.058` | `81.041` *(chunk 3)* | `397.926` | `60.621` | **8** (`0/2/3/3`) |
| `C2_pack_filter` | `PACK_FILTER=1`, `INDEXES=1` | `6/6` | `689.648 B` (-13.4%) | `644.47s` | `425.205` (-6.6%) | `75.835` | `364.481` | `63.008` | **5** (`0/1/3/1`) |
| `C3_no_indexes` | `PACK_FILTER=0`, `INDEXES=0` | `3/3` | `353.695 B` (-55.6%) | `369.07s` | `289.016` (-36.5%) | **`147.445`** *(chunk 1, `cache=0`)* | `119.362` | `34.271` | **0** (`0/0/0/0`) |

**2. Matriz de recall contra os 7 findings validados de `a1569160` (`F1..F7`):**

| ID | Origem | Arquivo / Regra / Resumo | `C1_baseline` | `C2_pack_filter` | `C3_no_indexes` |
|---|---|---|---|---|---|
| `F1` | Pass A orig | `ConfiraSheet.tsx:47` (`high`, `R-107\|R-109\|AP-222`) — `useState` stale | **Sim** (`high`) | **Sim** (`high`) | Não |
| `F2` | Pass A orig | `TodaySetupSlot.tsx:44` (`medium`, `none`) — falta guarda em `run()` / `busy` | **Sim** (`low`, `checklist#2`) | Não | Não |
| `F3` | Pass A orig | `TodaySetupSlot.tsx:123` (`medium`, `R-273`) — `<SetupScheduleSheet>` sem `key` | Não | Não | Não |
| `F4` | Pass A orig | `useTodaySetup.ts:142` (`medium`, `AP-365`) — race AsyncStorage *(era top 1 do seletor ausente)* | Não | Não | Não |
| `F5` | Pass A orig | `TodayScreen.tsx:535` (`low`, `R-326`) — `promoFits` antes de `stockReady` | **Sim** (`low`, `none`) | Não | Não |
| `F6` | Pass B orig | `treatmentSetup.ts:760` (`low`, `R-254`) — janela 14d mistura fusos | Não | Não | Não |
| `F7` | Pass B orig | `TodaySetupSlot.tsx:71` (`low`, `R-299`) — troca de caixa herda volume | Não | Não | Não |

**3. Findings extras encontrados além de `F1..F7`:**
- **`C1_baseline` (+5 extras):** `useTodaySetup.ts:167` (`high`, timer 2s roda com `stale=true`), `useTodaySetup.ts:80` (`medium`, `R-187 | AP-213` — AsyncStorage sem `userId`), `setupCopy.ts:139` (`medium`, `isCurrentBox` ignora `e.u`), `treatmentSetup.ts:677` (`medium`, `classifyCoherence` ignora `concentration_volume_ml`), `TodaySetupSlot.tsx:32` (`low`, `checklist#6` default `protocols=[]`).
- **`C2_pack_filter` (+4 extras):** `useTodaySetup.ts:80` (`R-187 | AP-213`), `setupCopy.ts:139`, `TodaySetupSlot.tsx:32` (`checklist#6`), e `TodaySetupSlot.tsx:101` (`medium`, `ConfiraSheet` sem guard `card.kind === 'confira'`).
- **`C3_no_indexes` (0 extras):** devolveu `findings: []` nos 3 chunks (chunks 1 e 2 bateram `147.445` e `83.782` `input_tokens` com ~100KB de código TS/JSX puro por chunk, além da ausência de índices e seletor).

- **Validação pós-passo:** `/tmp/dosiq-wt-a1569160` removido (`git worktree list` só lista `~/local_git/dosiq`); `dosiq`, `dosiq-moat` e `devflow` com `git status -sb` limpos.

### Passo 4C (Mini-bench de effort level) — Concluído ([summary.json](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase4c/summary.json) · [capture.stderr.log](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/scratch/agy-bench/phase4c/capture.stderr.log))

- **Captura fiel com seletor ativo:** `selector: 4 memória(s), 10168B`, `preamble = 103.181 B`, `chunk budget = 38.819 B`, `7` chunks capturados. Selecionados:
  - `K_slot` (`chunk_02.prompt.txt`, `148.255 B`): 9 arquivos incl. `TodaySetupSlot.tsx`, `SetupScheduleSheet.tsx`, `ConfiraSheet.test.tsx`.
  - `K_hook` (`chunk_04.prompt.txt`, `147.592 B`): 4 arquivos incl. `useTodaySetup.ts`, `TodayScreen.tsx`.

**Tabela 1 — Velocidade, turns e consumo de tokens (`num_turns=2` em todos):**

| Chunk × Effort | `wall_s` (`dur_s`) | `turns` | `input_tokens` | `cache_read` | `output_tokens` | `thinking_tokens` | Findings (`c/h/m/l`) |
|---|---|---|---|---|---|---|---|
| `K_slot` · `neon-low` | `50.72s` (`42.47s`) | `2` | `66.990` | `64.571` | `2.442` | `2.263` | **0** (`0/0/0/0`) |
| `K_slot` · `neon-medium` | `148.26s` (`141.14s`) | `2` | `77.871` | `64.569` | `14.210` | `12.362` | **3** (`0/0/2/1`) |
| `K_slot` · `neon-high` | `271.58s` (`264.38s`) | `2` | `94.661` | `64.559` | `31.978` | `28.611` | **5** (`0/1/2/2`) |
| `K_hook` · `neon-low` | `67.67s` (`60.11s`) | `2` | `68.434` | `63.816` | `5.085` | `4.050` | **1** (`0/0/1/0`) |
| `K_hook` · `neon-medium` | `131.92s` (`124.67s`) | `2` | `77.013` | `63.820` | `13.931` | `12.395` | **2** (`0/0/1/1`) |
| `K_hook` · `neon-high` | `314.09s` (`306.75s`) | `2` | `97.785` | `63.812` | `35.775` | `32.218` | **4** (`0/0/4/0`) |

**Tabela 2 — Matriz de recall e consistência por defeito real presente nos dois chunks (`9` defeitos catalogados, `0` FPs):**

| Chunk | Achado real | Origem / Regra | `low` | `medium` | `high` |
|---|---|---|---|---|---|
| `K_slot` | `TodaySetupSlot:71` (`pickBox` herda `concentration_volume_ml` quando `lv=null`) | `F7` Pass B (`R-299` / `R-277`) | Não | Não | **Sim** (`high`, `R-277`) |
| `K_slot` | `TodaySetupSlot:123` (`<SetupScheduleSheet>` sem `key={protocol.id}`) | `F3` Pass A (`R-273`) | Não | **Sim** (`medium`, `R-273`) | **Sim** (`medium`, `R-273`) |
| `K_slot` | `TodaySetupSlot:42` (`run()` sem trava ref / `busy` no `SetupCard`) | `F2` Pass A (`checklist#2/#6`) | Não | **Sim** (`medium`) | **Sim** (`medium`) |
| `K_slot` | `TodaySetupSlot:95` (`void setup.confirmSchedule()` floating promise) | Extra (`checklist#6`) | Não | **Sim** (`low`) | **Sim** (`low`) |
| `K_slot` | `TodaySetupSlot:32` (missing default `protocols = []`) | Extra (`checklist#6`) | Não | Não | **Sim** (`low`) |
| `K_hook` | `useTodaySetup:142` (race hidratação AsyncStorage) | `F4` Pass A (`AP-365`, seletor) | **Sim** (`medium`, `AP-365`) | **Sim** (`medium`, `AP-365`) | **Sim** (`medium`, `AP-365`) |
| `K_hook` | `TodayScreen:535` (`promoFits` antes de `stockReady`) | `F5` Pass A (`R-326`, seletor) | Não | **Sim** (`low`, `none`) | **Sim** (`medium`, `R-326`) |
| `K_hook` | `useTodaySetup:167` (timer 2s roda e trava com `stale === true`) | Extra C1 (`high`/`none`) | Não | Não | **Sim** (`medium`, `none`) |
| `K_hook` | `TodayScreen:657` (`nowTime` de `getNow()` ignora `data?.timezone`) | Novo (`R-254`) | Não | Não | **Sim** (`medium`, `R-254`) |
| **Total** | **Recall / Tempo somado (2 chunks)** | | **1/9 (11%) · `118.4s`** | **5/9 (56%) · `280.2s`** | **9/9 (100%) · `585.7s`** |

**Diagnóstico objetivo do Passo 4C:**
- **Por que `num_turns=2` e `input_tokens > 79.6K` no `high`:** o `agy` consome ~`64K` tokens no Turn 1 (com `cache_read` estável em `63.8K–64.6K` entre todos os efforts), e soma o Turn 2 (entrega estruturada) re-alimentando o output/thinking do Turn 1 — por isso `input_tokens` acumulado sobe com o `thinking_tokens` (`67K` → `77K` → `95K`), sem representar aumento da janela do Turn 1.
- **`low` é inadequado para code review:** perdeu `8/9` achados (`0/5` em `K_slot`), economizou apenas output/thinking (zero economia no prefill de ~64.5K) e só achou `AP-365` porque estava explicitado no topo via `select-rules.mjs`.
- **`medium` é o melhor equilíbrio para Pass A rotineiro:** `5/9` achados em ~`2.2 min`/chunk (`~12.4K` thinking).
- **`high` atingiu `9/9` (100%, 0 FPs)**, incluindo o bug sutil `F7` (cruzando `TodaySetupSlot` com `ConfiraSheet.test.tsx`) e um novo bug de timezone `R-254` em `TodayScreen:657` — porém ao custo de **`4.5–5.2 min`/chunk** (`28.6–32.2K` thinking), próximo do `--print-timeout 8m` (`480s`). Uso ideal: **Pass B quando Claude estiver fora/sem cota**, ou seletivamente nos top-K chunks de maior risco (`rank_chunks.py`).
- **Validação pós-passo:** `/tmp/dosiq-wt-a1569160` removido (`git worktree list` lista apenas `~/local_git/dosiq`); `dosiq` (na `main` `e68806cb`), `dosiq-moat` e `devflow` com `git status -sb` limpos; `phase4c/empty_cwd` vazio.

### Passo 6 — Concluído
- **Entregável gerado:** [rc6-agy-benchmark-report.md](file:///Users/coelhotv/.gemini/antigravity/brain/29baf5d0-07fe-43c3-a590-4b3eb76f06e9/rc6-agy-benchmark-report.md) consolidando Fases 0–4C, inventário `@core` `1.2.0`, avaliação das specs `087-spike-jev`, `075-graftroom-benchmark` e `089-spec-drift-detection` em `dosiq-moat`, recomendações P0/P1 e limitações explícitas (Passo 5 pulado por decisão do operador; `gemini-4-neon-xhigh` não testado).

---

## Implementação (aprovada em 2026-11-21)

- [x] **Passo 1 (`devflow` `main` — `@core` `1.3.0`):** Telemetria `thinking`/`turns`, guarda de truncamento Turn 1 (`ENGINE_LAST_TRUNCATED`, `RC6_AGY_TRUNC_TOKENS=78000`) sem falso positivo em `num_turns >= 2` e bump `1.2.0` → `1.3.0` sincronizado nos 3 consumidores (`bash -n`, 6 suítes existentes 84/84, smoke `unwrap_structured` 3/3).
- [x] **Passo 2 (`devflow` `main` — [`ai-review.sh`](file:///Users/coelhotv/SKILLS/devflow/scripts/ai-review.sh)):** `DIFF` antes de `FULL FILES`, overhead da instrução no `PACK_FILTER=auto`, Pass B em `agy` (`gemini-4-neon-high` + `10m`), `RC6_MAX_CHUNKS=8`, superfície explícita de `truncated` e `selector` (fail-open visível). Validado (`bash -n` ok, `no-core-shadowing` 5/5, `ai-review-no-agent` 3/3, `rc6-coverage-types` 9/9, `test-rank-chunks` 6 chunks, `ai-review-baseline` ok, `rc6-resilience` 34/34).
- [x] **Passo 3 (`devflow` `main` — testes + docs):** Criado `tests/rc6-truncation-and-selector.test.sh` (`36 passaram, 0 falharam`) e atualizados [`skills/devflow-code/SKILL.md`](file:///Users/coelhotv/SKILLS/devflow/skills/devflow-code/SKILL.md) e [`README.md`](file:///Users/coelhotv/SKILLS/devflow/README.md); restaurado `ENGINE_CORE_EXPECTED="1.3.0"` em [`skill-comply.sh`](file:///Users/coelhotv/SKILLS/devflow/scripts/skill-comply.sh). Suíte completa verde (`no-core-shadowing` 5/5, `ai-review-no-agent` 3/3, `rc6-coverage-types` 9/9, `second-opinion` 23/23, `test-rank-chunks` 6 chunks, `mode-gate` 10/10, `setup` 19/19, `rc6-resilience` 34/34; `skill-comply` 9/10 apenas pelo guard `git diff --quiet -- skills/` enquanto `SKILL.md` está uncommitted).
- [x] **Passo 4 (`dosiq` fix branch + PR — `select-rules.mjs` zero-dependência):** Criado `scripts/schemas/memory-constants.mjs` (zero dependências externas), re-exportado em [`memory-frontmatter.schema.mjs`](file:///Users/coelhotv/git/dosiq/scripts/schemas/memory-frontmatter.schema.mjs), corrigido import + symlink guard (`fs.realpathSync`) em [`select-rules.mjs`](file:///Users/coelhotv/git/dosiq/scripts/select-rules.mjs) e adicionado teste isolado fora do repo em [`select-rules.test.mjs`](file:///Users/coelhotv/git/dosiq/scripts/__tests__/select-rules.test.mjs). Validado (`node --test` 57/57, `validate-memory-schema` 650/650, `npm run lint` exit 0, `validate:agent` exit 0, `test:critical` 276 passed | 1 skipped / 4195 passed | 1 skipped); commit `27e1e505` em `fix/select-rules-zero-deps` e PR aberto em https://github.com/dosiq-app/dosiq/pull/972.

### Fechamento
- **`devflow` (`main`):** commit `58ca2ce` (`feat(rc6): @core 1.3.0 truncation & Pass B high`, `7 files changed, 409 insertions(+), 50 deletions(-)`), local `[ahead 1]` sem push; `plans/rc6-agy-benchmark-report.md` mantido untracked sem alteração. `tests/skill-comply.test.sh` pós-commit: **`10 passaram, 0 falharam`** (`exit 0`).
- **`dosiq` (`main`):** PR https://github.com/dosiq-app/dosiq/pull/972 verificado (`MERGEABLE` / `CLEAN`, checks `RC6 review present?`, `Vercel`, `Vercel Preview Comments` = `SUCCESS`), squash-merge concluído em `main` (`244b7c4e`), branches `fix/select-rules-zero-deps` remota e local removidas, `git status -sb` -> `## main...origin/main`.

