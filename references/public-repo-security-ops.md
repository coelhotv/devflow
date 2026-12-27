# Runbook Operacional — Segurança em Repositórios Públicos no DEVFLOW

> Carregado sob demanda. Não faz parte do bootstrap normal.
> Aplicável a repositórios públicos (`PUBLIC`) operando `/devflow`, tanto standalone quanto em *split-repo* (ex.: `my-app` público + `my-app-vault` privado).

---

## 1. Árvore de decisão — Os 3 cenários

Ao receber achados do RC6 ou relatos de segurança em um repositório público, classifique o contexto antes de agir:

```
Achado de segurança ou revisão em repositório PUBLIC
  ├─ Código novo do PR (introduced: true, ainda fora de produção)
  │    └─▶ Cenário 1: modo receipt no PR + resolução em .agent/reviews/pr-<N>.md
  ├─ Segurança pre_existing Baixa/Média (em produção, sem relato externo)
  │    └─▶ Cenário 2: STOP público + correção local-first + fast-merge com redação defensiva
  └─ Segurança pre_existing Crítica/Alta OU relato externo de vulnerabilidade
       └─▶ Cenário 3: GitHub Security Advisory + Temporary Private Fork
```

> Nota: bugs **funcionais** `pre_existing` (sem impacto de segurança/privacidade) **não** entram nos Cenários 2/3 de sigilo de vulnerabilidades — seguem a matriz de triagem em §3.

### Cenário 1 — Código novo do PR (`introduced: true`, fora de produção)
1. `ai-review.sh --post` detecta repositório `PUBLIC` (ou falha na consulta → *fail-closed*) e publica no GitHub apenas o recibo mínimo (`receipt`, opção `2A`), sem comentários inline, sem `total`/`pre_existing`, sem `manual_qa` e sem texto gerado pelo LLM.
2. Leia o relatório completo em `.agent/reviews/pr-<N>.md` (ou no caminho temporário indicado no log caso `.agent` não esteja isolado).
3. Aplique ou recuse cada achado localmente, registrando a disposição no próprio `.agent/reviews/pr-<N>.md`.
4. Ao rodar nova revisão no mesmo PR, `--post` preserva suas marcações anteriores e anexa `## Rodada <K>`.

### Cenário 2 — Segurança `pre_existing` Baixo/Médio (em produção, sem relato externo)
1. **STOP de divulgação pública:** nunca comente detalhes da falha no PR atual, não abra Issue pública e não mencione o caminho vulnerável em `CHANGELOG.md` antes do patch estar em produção.
2. Marque o achado no relatório privado como `[!] Pre-existing` (não bloqueia o PR de origem se não foi introduzido por ele, mas entra na fila imediata de correção).
3. Corrija e valide localmente (*local-first*): testes unitários/integração, lint e `reflect-gate.sh` antes de abrir o PR de correção.
4. Abra o PR de correção para *fast-merge* usando **redação defensiva** (veja §4) no título, descrição, commit e `CHANGELOG.md`.

### Cenário 3 — Segurança `pre_existing` Crítico/Alto ou relato externo (GitHub Security Advisory + *Temporary Private Fork*)
Use quando a falha já está em produção com impacto alto/crítico ou veio por relato externo privado:
1. No GitHub do repositório público, acesse **Security → Advisories → New draft security advisory**.
2. Preencha impacto, versões afetadas e severidade no rascunho privado (invisível ao público).
3. Dentro do Advisory draft, clique em **Start a temporary private fork** para criar o fork privado vinculado ao Advisory.
4. Desenvolva e valide o patch localmente no clone do *temporary private fork* (rode `lint`, `tsc`, testes e build localmente).
5. Abra o PR privado dentro do Advisory, revise e valide antes do merge.
6. Faça o **merge coordenado** quando o deploy de produção estiver pronto para receber a correção.
7. Só após o patch estar em produção (e clientes atualizados, se aplicável), publique o Security Advisory (e atribua CVE se necessário).

#### Limitações reais do *Temporary Private Fork* (não pular!)
- **GitHub Actions NÃO executa** em *temporary private forks*: nenhum workflow de CI (`lint`, testes, `ai-review-gate.yml`) rodará automaticamente no PR privado. Toda validação precisa rodar **localmente** antes do merge.
- **Deploy previews externos (Vercel, Netlify, bots de PR) NÃO executam** no *temporary private fork*.
- O diff e os commits só entram no repositório público no momento do merge final do Advisory — mantenha mensagens de commit neutras (redação defensiva) durante o desenvolvimento no fork privado.

---

## 2. Setup de *Private Vulnerability Reporting* e isolamento do repositório

### Habilitar *Private Vulnerability Reporting* (gratuito em repos públicos)
1. No repositório público do GitHub: **Settings → Code security → Private vulnerability reporting → Enable**.
2. Adicione/mantenha um `SECURITY.md` na raiz orientando pesquisadores a usar a aba **Security → Report a vulnerability** (nunca abrir Issue pública).

### Setup do `/devflow` em repositório público (`scripts/setup.sh`)
- **Com repositório privado pareado (*split-repo*, ex.: `my-app` + `my-app-vault`):**
  ```bash
  bash scripts/setup.sh /caminho/repo-publico "meu-app" "stack" --private-vault /caminho/repo-privado
  ```
  Cria `.agent` → `<vault>/agent` e `plans` → `<vault>/plans` como symlinks, e adiciona `.agent` e `plans` **sem barra final** ao `.gitignore` do repo público.
- **Sem vault privado (`local-only`):**
  ```bash
  bash scripts/setup.sh /caminho/repo-publico "meu-app" "stack" --public
  ```
  Adiciona `.agent` e `plans` (sem barra final) ao `.gitignore` para impedir versionamento acidental no repositório público.
- **Por que sem barra final:** no Git, `.agent/` (com `/`) não casa symlinks (`120000`); apenas `.agent` e `plans` sem `/` ignoram tanto diretórios reais quanto symlinks.
- **Arquivos já rastreados:** o `.gitignore` não remove arquivos já no índice. Se `setup.sh` alertar sobre arquivos rastreados (`git ls-files .agent plans`), execute:
  ```bash
  git rm -r --cached .agent plans
  ```

---

## 3. Protocolo de resolução em `.agent/reviews/pr-<N>.md`

- **Destino privado:**
  - Quando `.agent` é isolado (symlink para vault externo fora do worktree ou diretório local devidamente ignorado e não rastreado), o relatório vai para `.agent/reviews/pr-<N>.md`.
  - Caso contrário (caso residual sem isolamento), `ai-review.sh --post` desvia para `${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md` (`0700`/`0600`) e redige `summary` no `journal`.
- **Por que não abrir PR automático no vault privado para cada PR público:** o vault (`my-app-vault`) não possui o diff de código nem ancoragem inline, e abrir um PR privado para cada PR público dobraria a cerimônia de merge. O histórico rotineiro fica em `.agent/reviews/pr-<N>.md`, e apenas `pre_existing` críticos/altos viram Advisory ou Issue privada.
- **Estados de resolução (`INV-4` — *append-only* entre rodadas):**
  - `[ ] Pendente` — aguardando triagem/correção.
  - `[x] Aplicado` — corrigido no código (registrar `commit:` e `nota:`).
  - `[-] Recusado` — falso positivo ou não aplicável (registrar `nota:` com prova verificável).
  - `[!] Pre-existing` — dívida pré-existente em produção (obrigatório registrar destino rastreável na `nota:`).

### Triagem obrigatória de `[!] Pre-existing` (Segurança vs Funcional)

| Tipo de `pre_existing` | Regra padrão | Exceção / Ação obrigatória |
|---|---|---|
| **Segurança — Crítico / Alto** | **NUNCA** no PR de feature; **STOP** público | Abrir *GitHub Security Advisory* + *Temporary Private Fork* (Cenário 3) e registrar ID do draft na `nota:`. |
| **Segurança — Baixo / Médio** | **NUNCA** comentar no PR público nem abrir Issue pública | Registrar em backlog privado (`my-app-vault`/vault) e executar Cenário 2 (*local-first + fast-merge* com redação defensiva); registrar referência privada na `nota:`. |
| **Funcional — Crítico / Alto** *(ex.: cálculo crítico de domínio)* | Não bloqueia tecnicamente o merge, mas exige **alerta explícito ao operador** | Operador decide entre hotfix imediato ou follow-up rastreável; nunca descartar silenciosamente. |
| **Funcional — Médio / Baixo** | **Adiar por padrão** (protege `git bisect`, escopo e rollback) | Correção no PR atual só é permitida se cumprir os **3 critérios juntos**: **(1)** mesmo arquivo/bloco já editado no PR; **(2)** fix cirúrgico de 1–5 linhas sem impacto arquitetural/performance (ex.: sem adicionar timers em itens de lista); **(3)** coberto pelos testes já rodados no PR. |

- **Regra anti-buraco-negro:** marcar `[!] Pre-existing` em `pr-<N>.md` sem destino vivo não é resolução. Todo item adiado exige destino rastreável registrado na `nota:` (ID/link de Issue ou item no backlog para funcional; referência privada/Advisory para segurança) — nunca uma nota vaga como `"fila Cenário 2"` para bug funcional.

---

## 4. Redação defensiva (PR público, commits e `CHANGELOG.md`)

Em repositórios públicos monitorados por bots e scrapers, a descrição do patch antes e logo após o merge deve descrever o **comportamento correto** sem entregar receita de ataque:

| Evitar (expõe vetor) | Usar (redação defensiva) |
|---|---|
| Payload PoC ou URL de exploração (`//evil.com/x`, SQLi, JWT forjado) | "Valida origem relativa de redirecionamento" / "Restringe parse de parâmetros" |
| Citar tabela/coluna/endpoint sensível sem necessidade ou bypass exato | "Reforça verificação de autorização no handler de perfil" |
| Citar IDs/textos internos de regras ou ADRs privados do vault (`my-app-vault`) | Descrever apenas a invariante técnica observável no código público |
| Passos de reprodução da falha no `CHANGELOG.md` ou título do PR | "Corrige validação de entrada no fluxo de autenticação" |
