# Contrato — Modo `receipt`, Relatório Privado e Isolamento de `.agent` (Spec 004)

> **Spec:** `plans/specs/004-public-repo-security/spec.md` · **Tier:** 2 · **Slice:** Slice 1

---

## 1. `VisibilityDecision`

Entrada: `RC6_POST_MODE` (`auto` default | `receipt` | `full`) + consulta `gh api repos/:owner/:repo --jq .visibility` executada em `REPO_ROOT`.

| `RC6_POST_MODE` | Retorno do `gh` (normalizado) | `post_mode` | `source` | Comportamento |
|---|---|---|---|---|
| `receipt` | *(não consultado)* | `receipt` | `env_override` | Publica recibo mínimo + grava relatório privado |
| `full` | `public` / `private` / erro | `full` | `env_override` | Publica inline + body completo; se `public`, emite aviso alto em stderr |
| `auto` (ou inválido → *fail-closed*) | `private` (case-insensitive) | `full` | `gh` | Preserva comportamento atual |
| `auto` (ou inválido → *fail-closed*) | `public`, vazio, erro ou outro valor | `receipt` | `gh` (se `public`) / `fail_closed` (se erro) | Nunca falha aberto para `full` |

---

## 2. `ReceiptComment` (decisão `2A` + compatibilidade verificada com `ai-review-gate.yml`)

### Contrato verificado do consumidor (`dosiq-app/dosiq/.github/workflows/ai-review-gate.yml`, SHA `4f252a62`)
- **Linha 73:** filtra reviews via `pulls.listReviews` contendo a substring `'RC6 — Independent AI Review'`.
- **Linha 96:** extrai contagens via regex:
  `/\*\*Introduced:\*\*\s*(\d+)\s*critical\s*·\s*(\d+)\s*high/`

### Template exato do `ReceiptComment` (usado em `gh api .../reviews` com `comments: []` e no fallback `gh pr comment`)

```markdown
## 🤖 RC6 — Independent AI Review (`<engine>`)

**Coverage:** <chunks_reviewed>/<chunks_planned> chunks reviewed (<full|partial>)
**Introduced:** <introduced_critical> critical · <introduced_high> high · <introduced_medium> medium · <introduced_low> low

> 🔒 Repositório público (modo `receipt`): achados detalhados e resoluções gravados em destino privado (`<report_hint>`).
```

- **Nota de implementação:** `introduced_medium` e `introduced_low` são calculados no bloco Python do `--post` a partir de `merged["findings"]` (excluindo `refuted: True`), **sem alterar o schema JSON de `merged["counts"]`** (preserva `tests/ai-review-paths.sh` e `tests/ai-review-baseline.sh`).
- **Campos estritamente proibidos no `receipt`:**
  - `comments[]` inline (sempre `[]`);
  - `issue`, `causation`, `fix`, `summary`, `executive_summary` (`user_impact`, `product_risk`, `risk_reason`, `verdict`, `manual_qa`, `product_decisions`, `behavior_deltas`);
  - `test_coverage_alert` e lista de caminhos `not_reviewed`;
  - `coverage.selector.reason` (stderr do seletor pode vazar caminho/regra privada);
  - contagens `total` e qualquer marcador `pre-existing`.
- **`<report_hint>`:** caminho lógico curto sem vazar home do usuário (ex.: `.agent/reviews/pr-<N>.md` quando isolado, ou `relatório local temporário` quando desviado para `/tmp`).

---

## 3. `PrivateReviewReport` (`.agent/reviews/pr-<N>.md` ou `${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md`)

### Criação inicial
```markdown
# RC6 — PR #<N>

> Estados de resolução: `[ ] Pendente` · `[x] Aplicado` · `[-] Recusado` · `[!] Pre-existing`
```

### Append por rodada (`INV-4`: nunca sobrescreve resoluções anteriores)
Cada execução de `--post` em modo `receipt` (ou com `RC6_PRIVATE_REPORT_DIR`) acrescenta ao final do arquivo:

```markdown
## Rodada <K> · <short_sha> · <ISO_timestamp>

- **Engine:** `<engine>`
- **Coverage:** `<chunks_reviewed>/<chunks_planned>` (`<full|partial>`)
- **Counts (total):** `<c>c/<h>h/<m>m/<l>l` · **Introduced:** `<ic>c/<ih>h/<im>m/<il>l`
- **Not reviewed:** `<lista ou nenhum>`
- **Test coverage alert:** `<detalhe ou nenhum>`

### Resumo Executivo
<se presente>

### Summary
<merged["summary"]>

### Achados

#### R<K>-F1 · <sev_emoji> `<severity>` · `<file>:<line>` · [`<introduced|pre_existing>`]
- **Regra:** `<rule>`
- **Issue:** <issue>
- **Causation:** <causation>
- **Fix:** <fix>
- **Refutado:** <se refuted=True, refutation>
- **Status:** `[ ] Pendente` · commit: `—` · nota: `—`
```

---

## 4. Algoritmo de guarda de isolamento de `.agent` (`E6` / `S4b` / `S6` / `FR-021`)

Dado `REPO_ROOT`:
1. Se `<REPO_ROOT>/.agent` não existir → `isolated = False`.
2. Resolver `real_repo = os.path.realpath(REPO_ROOT)` e `real_agent = os.path.realpath(os.path.join(REPO_ROOT, ".agent"))`.
3. Verificar `git -C REPO_ROOT ls-files .agent` (saída vazia = nada rastreado no índice Git).
4. **Caso A (split-repo / vault externo, ex.: `dosiq` → `dosiq-moat`):** `real_agent` **não** é igual nem subdiretório de `real_repo` **E** `git ls-files .agent` vazio → `isolated = True`.
5. **Caso B (local ignorado no mesmo repo):** `real_agent` está dentro de `real_repo`, `git ls-files .agent` vazio **E** `git -C REPO_ROOT check-ignore -q .agent/reviews/probe.md` retorna `0` → `isolated = True`.
6. Qualquer outro caso → `isolated = False`:
   - o relatório privado desvia para `${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md` (diretório `0700`, arquivo `0600`) com aviso alto em `stderr`;
   - na persistência de `journal/YYYY-WWW.jsonl`, a entrada continua sendo gravada, mas com `summary: "(redacted — public repo without isolated .agent)"`.
