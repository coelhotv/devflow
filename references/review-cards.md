# Review Cards — Destilação Normativa via Ollama Local (`R`, `AP`, `CON`, `ADR`)

> Carregado sob demanda. Não faz parte do bootstrap normal.
> Referência canônica de `scripts/review-cards.mjs` (Node 22 ESM puro, zero dependências externas).

---

## 1. Visão geral & escopo

**Review Cards** são resumos normativos compactos (em UTF-8) armazenados no sidecar opcional `.agent/memory/review_cards.json` para reduzir ruído e consumo de contexto em revisões automatizadas (`RC6`, `C6`, `select-rules.mjs`) sem perder invariantes, exceções e símbolos técnicos da fonte.

- **4 classes normativas cobertas:**
  - `R-NNN` — Regras operacionais (`.agent/memory/rules/<categoria>/R-NNN.md`)
  - `AP-NNN` — Anti-patterns (`.agent/memory/anti-patterns/<categoria>/AP-NNN.md`)
  - `ADR-NNN` — Decisões arquiteturais (`DECISIONS_INDEX.md` + `decisions/<categoria>/ADR-NNN.md`)
  - `CON-NNN` — Contratos de API/dados (`CONTRACTS_INDEX.md` + `contracts/<categoria>/CON-NNN.md`)
- **Fora do escopo (`K-NNN`):** itens de conhecimento em `KNOWLEDGE_INDEX.md` / `knowledge/` são fatos descritivos sem forma normativa (`bad -> fix`, `forbidden` ou `breaking`) e **não** geram Review Cards.

---

## 2. Contrato de formato & limites UTF-8

Validados empiricamente no piloto `I2_F1_v2` com `gemma4:12b-mlx` (`PROMPT_VERSION = "v2-ptbr-2shot-4class"`, sem `applies_to` do frontmatter no payload):

| Classe | Teto rígido | Alvo do prompt | Formato renderizado |
|---|---|---|---|
| `R` / `AP` | `<= 450 B` | `420 B` | `ID \| severity \| when: <applies_when> \| inv: <invariant> [(exc: <exception>)] \| bad: <violation_pattern> -> fix: <fix_pattern>` |
| `ADR` | `<= 650 B` | `550 B` | `ADR-NNN \| decision \| scope: <scope> \| decided: <decided> \| forbidden: <forbidden>` |
| `CON` | `<= 1200 B` | `850 B` | `CON-NNN \| contract \| surface: <surface> \| guarantees: <guarantees> \| breaking: <breaking>` |

### Schemas JSON esperados (`Ollama` e `--apply-json`)

1. **`R` / `AP`** (`required`: todos os 7 campos):
   - `id` (`string`, exato)
   - `severity` (`"critical" | "high" | "medium"`)
   - `applies_when` (`string`, `>= 6` chars)
   - `invariant` (`string`, `>= 12` chars)
   - `exception` (`string`, `""` quando não houver exceção explícita)
   - `violation_pattern` (`string`, `>= 6` chars)
   - `fix_pattern` (`string`, `>= 6` chars)
2. **`ADR`** (`required`: todos os 4 campos):
   - `id` (`string`, exato)
   - `scope` (`string`, `>= 6` chars — apenas módulo, tabela, fluxo ou subsistema)
   - `decided` (`string`, `>= 16` chars — decisão vigente)
   - `forbidden` (`string`, `>= 10` chars — alternativas rejeitadas, restrições e revogações)
3. **`CON`** (`required`: todos os 4 campos):
   - `id` (`string`, exato)
   - `surface` (`string`, `>= 6` chars — apenas APIs, funções, RPCs, tabelas, rotas ou módulo)
   - `guarantees` (`string`, `>= 16` chars — garantias vigentes)
   - `breaking` (`string`, `>= 10` chars — proibições, limites, falhas proibidas e revogações)

---

## 3. Guardrails determinísticos (`validateCard` & `writeSidecarAtomic`)

Todo card — gerado via Ollama (`--sync`) ou fornecido externamente (`--apply-json`) — passa pelo mesmo validador determinístico antes de ser gravado:

1. **`id` exato:** deve corresponder exatamente ao ID do item ativo na memória (`id_mismatch` rejeita).
2. **Severidade (`R`/`AP`):** restrita a `critical | high | medium` (`invalid_severity` rejeita). Se a fonte contiver sinalizadores críticos (`🔴`, `[CRITICAL]`, `critical`, `severidade ... crítica/alta`) e o card vier como `medium`, emite warning `severity_downgraded`.
3. **Sem truncamento:** nenhum campo pode terminar em `...` ou `…` (`truncated_field_<campo>` rejeita).
4. **Teto UTF-8:** `Buffer.byteLength(rendered, 'utf8')` não pode exceder `CARD_LIMITS[kind]` (`450`, `650` ou `1200` bytes; `exceeds_max_bytes` rejeita).
   - No `--sync`, erros transitórios de transporte HTTP/socket do Ollama são retentados `1` vez por item (`Connection: close`, timeout `180s`, delay `RC6_RETRY_DELAY_MS`, default `1500ms`); se a 2ª tentativa falhar, apenas aquele item entra em `failed[]` (`exit 1`) sem abortar o restante do lote.
5. **Normalização de exceções (`R`/`AP`):**
   - Valores vazios/placeholders (`none`, `nenhum`, `nenhuma`, `n/a`, `na`, `null`, `nil`, `-`, `sem exceção`, `sem exceções`) são normalizados para `""`.
   - Prefixos `exc:` ou invólucros `(exc: ...)` redundantes dentro de `exception` ou `invariant` são removidos antes da renderização para evitar `(exc: (exc: ...))`.
   - Se o corpo da fonte citar marcadores de exceção (`exceto`, `salvo`, `except`, `unless`, `only when`, etc.) e o card não trouxer exceção nem ressalva equivalente, emite warning `exception_dropped`.
6. **Preservação de símbolos backtick da fonte:** `extractSourceSymbols` extrai identificadores reais entre `` `...` `` (ignorando tokens genéricos como `true`, `string`, `error`, `props`, `state`, `active`, `warm`, `cold`, `hot`, etc.). Quando a fonte possui símbolos técnicos, ao menos `>= 1` símbolo deve aparecer no card (`missing_source_symbols` rejeita se `0` hits).
7. **Regra cronológica bilateral e anti-inversão (`CON`/`ADR`):**
   - O prompt instrui comparar datas e emendas **tanto** na linha do índice **quanto** no final do `.md`, prevalecendo sempre o estado **vigente mais recente** (ex.: cumprimento posterior no `.md` de pendência do índice, ou extensão posterior no índice).
   - Comportamentos revogados por emendas vão exclusivamente para `breaking` (`CON`) ou `forbidden` (`ADR`) com prefixo **`REVOGADO:`**, nunca reaparecendo como vigentes.
   - **Anti-inversão de polaridade:** permissões explícitas ou negativas duplas não podem ser invertidas (ex.: `"X não recebe trava Y pois Z é permitido"` mantém `Z permitido`, nunca `"proibido Z"`).
8. **Tratamento de status inativos vs `parcialmente superado`:**
   - Itens com frontmatter `status: archived | superseded | retired` ou cujo prefixo no índice (`120` primeiros caracteres após o ID) contenha `retired`, `retirado`, `superseded` ou `⚰️` são tratados como inativos (elegíveis para `--prune`).
   - **Exceção explícita:** entradas marcadas como **`parcialmente superado`** / **`parcialmente superada`** nos primeiros `120` caracteres são mantidas **ativas**.
9. **Escrita atômica `0600` anti-symlink:**
   - `readSidecar` e `writeSidecarAtomic` verificam `lstatSync` e recusam symlinks (inclusive symlinks quebrados).
   - A gravação cria `.review_cards.<pid>.<hex>.tmp` em `realpathSync(memoryRoot)` com `openSync(..., 'wx', 0o600)`, ordena alfabeticamente `cards` e `source_hashes`, e finaliza com `renameSync` atômico.

---

## 4. Fontes e hashes anti-churn

- **`R` / `AP`:**
  - Fonte lida de `.agent/memory/rules/**/<ID>.md` e `.agent/memory/anti-patterns/**/<ID>.md`.
  - **Hash anti-churn:** `sha256("${title}\n${body}")`. Metadados mutáveis de ciclo de vida no frontmatter (como `incident_count` e `last_referenced` atualizados no `D2` do `devflow-distill`) ficam fora do hash para evitar falso `stale`.
- **`CON` / `ADR`:**
  - Fonte híbrida: linha do índice (`CONTRACTS_INDEX.md` / `DECISIONS_INDEX.md`, limpa de links `-> [...](...)`) + arquivo `.md` correspondente (`contracts/**/<ID>.md` / `decisions/**/<ID>.md`, se existir).
  - **Hash:** `sha256("${cleanedLine}\n---\n${mdBody}")`.
  - **Corte inteligente para prompt:** quando o `.md` excede `10.000` caracteres, o prompt recebe os primeiros `4.000` caracteres + `\n[... miolo omitido ...]\n` + os últimos `6.000` caracteres, preservando cabeçalho/contexto inicial e emendas/decisões recentes no rodapé.

---

## 5. Schema do sidecar `.agent/memory/review_cards.json`

```json
{
  "version": 1,
  "model": "gemma4:12b-mlx",
  "prompt_version": "v2-ptbr-2shot-4class",
  "updated_at": "2026-12-27T04:50:00.000Z",
  "cards": {
    "ADR-001": "ADR-001 | decision | scope: ... | decided: ... | forbidden: ...",
    "AP-001": "AP-001 | critical | when: ... | inv: ... | bad: ... -> fix: ...",
    "CON-001": "CON-001 | contract | surface: ... | guarantees: ... | breaking: ...",
    "R-001": "R-001 | high | when: ... | inv: ... (exc: ...) | bad: ... -> fix: ..."
  },
  "source_hashes": {
    "ADR-001": "<sha256-hex>",
    "AP-001": "<sha256-hex>",
    "CON-001": "<sha256-hex>",
    "R-001": "<sha256-hex>"
  }
}
```

- **Retrocompatibilidade:** `compile-memory-index.mjs`, `rc6_graph_context.py` e `second-opinion.sh` aceitam tanto o envelope v1 (`{ version: 1, cards: {...}, source_hashes: {...} }`) quanto mapas legados `{ "R-001": "..." }` na raiz. Para migrar um sidecar legado sem chamar LLM, execute `--stamp-hashes`.

---

## 6. Setup Ollama local (`$0` de quota OAuth)

```bash
ollama pull gemma4:12b-mlx
```

- **Requisitos de referência:** `gemma4:12b-mlx` (~`7.7 GB` em disco, confortável em Apple Silicon com `16 GB` RAM).
- **Parâmetros fixos da chamada `/api/chat`:**
  - `think: false`
  - `stream: false`
  - `options: { temperature: 0.1, num_ctx: 16384 }`
  - `format: <json_schema>` (strict JSON schema específico por classe)
  - **Retry:** máximo de `1` retry (`2` tentativas por item). Se a 1ª tentativa falhar na validação determinística, a 2ª recebe a contagem exata de bytes UTF-8 e a lista de erros para correção.
- **`NO-GO` de embeddings locais:** avaliação empírica com `embeddinggemma-2:440m-mxfp8-text-vision` + RRF piorou `A1_s@5` (`7/28` vs `8/28` do matching lexical puro). Portanto, o uso do modelo local fica restrito à **destilação offline de Review Cards** — não usar embeddings locais no `select-rules.mjs` nem no roteamento do RC6.

---

## 7. Operação CLI (`scripts/review-cards.mjs`)

### Exemplos de uso

```bash
# Auditar drift (missing, stale, orphan, unhashed)
node scripts/review-cards.mjs --check --json

# Selar source_hashes em sidecar legado sem chamar LLM
node scripts/review-cards.mjs --stamp-hashes

# Remover apenas cards órfãos/inativos
node scripts/review-cards.mjs --prune

# Sincronizar delta incremental (prune + missing/stale) via Ollama local
node scripts/review-cards.mjs --prune --sync

# Processar lote limitado de uma classe específica
node scripts/review-cards.mjs --sync --classes r,ap --limit 10

# Regenerar IDs específicos
node scripts/review-cards.mjs --sync --only CON-012,ADR-045

# Aplicar cards manualmente via JSON (stdin ou arquivo), com validação fail-closed
node scripts/review-cards.mjs --apply-json - < cards.json
```

### Variáveis de ambiente

| Variável | Default | Efeito |
|---|---|---|
| `RC6_CARDS_MODEL` | `gemma4:12b-mlx` | Modelo Ollama usado pelo `--sync` (sobrescrevível por `--model`). |
| `RC6_OLLAMA_URL` | `http://127.0.0.1:11434` | Endpoint base do Ollama local (sobrescrevível por `--ollama-url`). |
| `RC6_RETRY_DELAY_MS` | `1500` | Delay em ms antes do retry `1x` em erro transitório de transporte do Ollama. |

### Flags principais

- `--root <dir>` — diretório da memória (default: `.agent/memory`)
- `--classes r,ap,con,adr` — restringe às classes informadas (default: todas)
- `--only ID1,ID2` — restringe aos IDs informados
- `--limit N` — limita quantos itens pendentes o `--sync` processa por execução
- `--json` — imprime saída estruturada em JSON

### Tabela de exit codes

| Exit code | Significado |
|---|---|
| `0` | Sucesso (`--check` sem drift; `--sync`, `--prune`, `--stamp-hashes` ou `--apply-json` concluídos sem falhas). |
| `1` | Drift detectado (`missing`, `stale` ou `orphan` no `--check`) ou falha de validação/retry (`--sync` ou `--apply-json`). No `--apply-json`, rejeita atomicamente sem gravar nenhum card. |
| `2` | Erro de uso/CLI, diretório `--root` inexistente, JSON de entrada inválido ou recusa por symlink inseguro. |
| `3` | Ollama offline ou inacessível em `RC6_OLLAMA_URL` durante `--sync`. |

---

## 8. Fallback sem Ollama & consumo *fail-open*

### Fallback quando o Ollama está offline (`exit 3`)

- **Delta `<= 5` (`missing + stale`):** o agente (ou operador) gera o array JSON (ou `{ "cards": [...] }`) seguindo os schemas da §2 e aplica via `node scripts/review-cards.mjs --apply-json -`. A gravação é **atômica e fail-closed**: qualquer erro de schema/bytes/símbolos aborta o lote inteiro com exit `1`.
- **Delta `> 5`:** no passo `D5.5` do `devflow-distill`, o agente **não falha silenciosamente** nem improvisa geração em massa na sessão principal — registra `pending_review_cards: [<IDs>]` no journal da destilação e exibe os IDs pendentes + comando `--sync` no relatório de fechamento (`D6`). Também é possível drenar em lotes depois com `--sync --limit N`.

### Consumo *fail-open*

Todos os consumidores tratam `.agent/memory/review_cards.json` como aceleração opcional: se o arquivo estiver ausente, malformado ou sem o ID procurado, caem de volta para o `.md` / linha do índice sem quebrar a execução:

- **`select-rules.mjs --format card`:** usado por `ai-review.sh` (`RC6_SELECTOR_FORMAT=card`, default) e pelo `devflow-code` (`--paths` / `--diff-file`) para injetar cards `R`/`AP` compactos (`<= 450 B`) com fallback automático para o `.md` completo.
- **`scripts/rc6_graph_context.py` (`B4`):** `cmd_contracts` lê `review_cards.json` e substitui o resumo bruto de `CONTRACTS_INDEX.md`/`DECISIONS_INDEX.md` pelo card `CON`/`ADR` quando disponível.
- **`scripts/second-opinion.sh` (`C6`):** ao ancorar `CON-NNN`/`ADR-NNN` citados no artefato, usa o card correspondente de `review_cards.json` quando presente, caindo para a linha do índice caso contrário.
