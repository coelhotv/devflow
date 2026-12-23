---
name: devflow-code
description: >-
  Executa a entrega e a revisão pré-PR: checklist pré-código, gate de contrato, ordem de implementação, gates de qualidade, fechamento das Proof Obligations e o protocolo pós-código. Invocada pelo operador (`/devflow-code`). Não auto-invocar: escolher o modo é do operador, não do agente (R-065).
compatibility: Designed for Claude Code (or similar products)
---

# Modo Coding (C0–C5) e Reviewing (R0–R5, RC5/RC6) do DEVFLOW

> ⚠️ **Ordem obrigatória.** Se você não leu o `.agent/state.json` nesta sessão, **invoque `/devflow` primeiro** — o núcleo carrega o bootstrap, o HARD STOP e a R-065. Esta skill é um modo do DEVFLOW, não um processo autônomo: ela **lê e escreve o `state.json`**, que é a única transição válida entre modos (contexto herdado não conta).

> Referências e scripts vivem na raiz do repositório da skill `devflow`:
> `~/SKILLS/devflow/references/` e `~/SKILLS/devflow/scripts/`.

<!-- devflow-split:code:begin -->
## Mode: Coding

**Purpose:** Implement features following memory constraints and contracts.

### C0 — State Transition to Analysis

**⚠️ MANDATORY FIRST STEP — DO NOT SKIP**

Upon entering Coding mode, **IMMEDIATELY** update state.json BEFORE proceeding to C1:

```json
{
  "session": {
    "mode": "coding",
    "status": "analysis",
    "goal": "<from planning or user input>",
    "goal_type": "<feature|fix|refactor|docs|chore>"
  }
}
```

Checklist: Read current state.json → update mode/status/goal/goal_type → write to disk → verify write (check mtime changed) → proceed to C1.

Existe `session.handoff` no state.json que você acabou de ler? MOSTRE-O antes do C1: next_step,
cada `failed` com seu `reason`, e `not_tried`. Um item de `failed` que o plano desta sessão repete
EXIGE nova evidência de que a causa mudou; sem ela, não repita. Um item de `not_tried` nunca é
tratado como feito. Handoff de outra spec (campo `spec` diferente do goal): mostre e ignore.
[PILOTO 2026-09 · origin: proactive · MP-006]

### C1 — Pre-Code Checklist
```
Verify before writing any code (do not skip):
  [ ] BRANCH SYNC RITUAL — before creating a new branch OR spawning a sub-agent
      that touches files in shared packages (`packages/*`, `apps/*/src/features/*`):
        1. git fetch origin
        2. git status — confirm current branch is up-to-date with origin
        3. IF base branch (main/develop) drifted from local → git pull (or
           `git reset --hard origin/<base>` when local has no committed work)
        4. ONLY THEN create the new feature branch or spawn the sub-agent
      RATIONALE: an outdated local branch causes sub-agents to "port" files
      that already exist in origin, generating duplicates that explode at
      `git push` (lint clash, merge conflict). Cost: 15+ min reset hard per
      incident. Detected in retro Fase 2 (D7); documented as AP-169 in dosiq.
  [ ] RULES_INDEX.md loaded and relevant rules identified
  [ ] REVIEW CARDS QUICK-REF (when `scripts/select-rules.mjs` exists in repo):
      After resolving Target Files below, run:
      `node scripts/select-rules.mjs --paths <target_files...> --format card --limit 15`
      Use the compact `when | inv | bad -> fix` cards (~4–5 KB) as your active
      do/don't checklist during coding rounds instead of scanning full indexes;
      fall back to RULES_INDEX.md / ANTI_PATTERNS_INDEX.md when absent.
  [ ] R-221 SQP loaded for any code-changing work
      Extract and record before implementation:
        - affected platform(s): Web/PWA, Mobile, Shared/Core, Backend/Infra
        - SemVer impact: patch, minor, major, or no-user-impact
        - version source(s) to update, if any
        - CHANGELOG.md [Unreleased] target section
        - store-note relevance for mobile changes
  [ ] ANTI_PATTERNS_INDEX.md loaded and relevant APs identified
  [ ] Target file exists: find src -name "*TargetFile*" (verify single result)
  [ ] No duplicate files: same find command, count == 1
  [ ] Path aliases confirmed (check vite.config.js / tsconfig.json / equivalent)
  [ ] Relevant contracts identified from CONTRACTS_INDEX.md
  [ ] RUNNERS RESOLVIDOS E REGISTRADOS — antes de qualquer gate ou `po.proof:`.
      Resolva test / lint / typecheck / build nesta ordem de precedência, parando na primeira que responde:
        1. state.json (.knowledge) — comandos já resolvidos em sessão anterior
        2. manifesto do projeto — package.json:scripts | Cargo.toml | pyproject.toml | Makefile | go.mod
        3. PERGUNTE ao operador. Não chute.
      REGISTRE os 4 comandos resolvidos no transcript, citando a fonte de cada um
      (ex.: `test: bun test — package.json:scripts.test`). Comando não resolvido = `NONE (ausente)`,
      e quem depende dele fecha `[!] unavailable`, nunca `[x]`.
      PROIBIDO escrever em `po.proof:` (aqui, no S4 ou no C4) comando que não veio desta resolução.
      Em monorepo, resolva POR WORKSPACE-ALVO — nunca assuma que o runner da raiz vale
      (Jest vs Vitest; NUNCA misture vi.fn()/jest.fn() ou imports vitest/jest entre workspaces).
      [PILOTO 2026-09 · origin: proactive · remoção: ver DEVFLOW-META.md, MP-001]

  [ ] Spec exists in plans/ for this task (or created in P3) — AND read it COMPLETELY:
      ⚠️  Do NOT skim — read the entire spec from start to finish before proceeding.
      Extract and record ALL of the following before writing a single line of code:

        DELIVERABLES (core + peripheral):
          - List every file to create or modify, including schemas, migrations, contracts,
            test files, config changes, and documentation updates.
          - "Peripheral" items (new CON-NNN contracts, DB migrations, feature flags,
            route registrations) are as mandatory as core features — do not omit them.

          ⚠️ TARGET FILES COMPLETENESS CHECK (R-267) — when plan.md has a Target Files table:
            Before accepting the list as complete, validate both paths for every new/changed field:

            WRITE PATH (typically in Target Files):
              doseInstanceGenerator, repository, migration SQL — usually present in plan.md

            READ PATH (frequently missing from Target Files — source of silent bugs):
              1. Zod schema (packages/core or apps/*/src/schemas/) — `safeParse()` strips
                 unknown fields silently; field absent from schema = field never persisted (AP-214)
              2. All service `.select()` calls that fetch the entity — grep `from('<table>')` across
                 apps/ packages/ server/; a select without the field = always `undefined` downstream,
                 causing derived logic (e.g. `hasCriticalProtocol`) to produce wrong results (AP-215)
              3. Detail/edit screens — field saved but not displayed = confusing UX
              4. Migration SQL — field absent in DB = insert/update silently fails

            IF any read-path file is absent from plan.md Target Files:
              → ADD it before proceeding. Do NOT assume the plan is complete because the
                write-path looks correct. Lint and tests will NOT catch this class of error.

            RATIONALE: sprint-010 (`critical_alarm`) had a complete write-path spec but missed
            the Zod schema and two service selects from Target Files. Sub-agents implemented
            exactly what was listed — both gaps caused production bugs (AP-214, AP-215).

          ⚠️ MANDATORY CANONICAL PATH VERIFICATION — for EVERY file listed in deliverables:
            Step 1: Run `find . -name "*FileName*" -type f` to locate the actual file on disk.
            Step 2: If the spec names a function/enum/class, grep for its definition:
                    `grep -rn "function targetFn\|const targetEnum\|class TargetClass" .`
            Step 3: Distinguish DEFINITION from CALLER:
                    - The file that DEFINES a symbol is the correct target.
                    - The file that IMPORTS and CALLS it is NOT the target.
                    - Verifying the caller does NOT count as verifying the definition.
                    - If spec says "update X in file A" but grep shows X is defined in file B:
                      → file B is the correct target. Document the discrepancy before proceeding.
            Step 4: Record the canonical path for each deliverable BEFORE writing any code.
                    A deliverable with an unverified path is BLOCKED — do not proceed.

            RATIONALE: Specs written by humans frequently name the wrong file (caller vs.
            definition). Automated quality gates (lint, tests) will NOT detect this error
            because the code compiles correctly — the missing change simply silences output.
            Path verification is the only reliable method to catch this class of error.

        ACCEPTANCE CRITERIA / DoD:
          - Copy every DoD item and acceptance criterion verbatim into a checklist.
          - Each criterion must be verified at C4 before proceeding to C5.
          - If a criterion is untestable, flag [DEVFLOW: UNVERIFIABLE CRITERION] and
            ask the human how to verify it before proceeding.

        LEGACY SPEC — LAZY PO BACKFILL (pre-v2.1 specs without `po` blocks):
          - Do NOT proactively rewrite the whole spec. Migration is opportunistic, not big-bang
            (strangler fig — the same incremental principle RC3 prescribes for code).
          - Tier 0 legacy spec: never backfill.
          - Tier 1+ legacy spec: for ONLY the AC(s) this session's task actually touches,
            generate a `po` block before C2. AC outside this task's scope stay as-is (leave them
            marked `legacy — no PO`; do not derive proofs for AC nobody will re-execute now).
          - Rationale: a proof is worth writing only if it will be PAID at this session's C4.
            Token cost (your bottleneck) is spent on live work, not dead history.

        RISK FLAGS:
          - Note contracts to create/update, ADRs required, migrations needed.

      A spec read that misses any section is incomplete. Re-read until all sections
      are accounted for. Only proceed to C2 when the full extraction is done.
```

### C1.5 — Artifact Coverage Analysis (Tier 2 MANDATORY; Tier 1 only if risk; Tier 0 skip)

> **The hard-won lesson (liquid-meds 022/023/024, 2026-06):** an `analysis.md` that validates
> the spec's *narrative* instead of the *real repo* is worse than no analysis — it stamps "PASS /
> 100%" on top of critical bugs (an enum that didn't exist, a cap in the wrong file, an insert that
> bypassed the canonical RPC). The format is not the safety; **running it against the code is**.
> An analysis without code evidence is a self-fulfilling rubber stamp. This section is the gate
> that makes the artifact earn its place.

```
Run BEFORE C2 and BEFORE writing code. Tier 2: always. Tier 1: only when C1.5 spots a real risk
(then write a focused analysis.md for it). Tier 0: skip.

Inputs: spec.md, plan.md, tasks.md, checklists/requirements.md, contracts/ (if any),
  .agent/constitution.md, CONTRACTS_INDEX.md, DECISIONS_INDEX.md, rules/APs from bootstrap,
  AND THE REAL REPOSITORY (find / grep / MCP / Read — not memory, not the spec's own claims).

Write output to plans/specs/NNN-feature-name/analysis.md — or, when the epic is SLICED (see
  *Tier 2 slicing* in the core), to analysis-<slice>.md, scoped to THIS slice's target
  files. A root analysis.md from Planning is a skeleton: re-verify against the repo, never
  inherit its PASS. An earlier slice probably moved what it validated.
```

**REALITY CHECK (the non-negotiable core of this gate):**
```
1. EVIDENCE TABLE — required, populated, no PASS without it. For every target file/symbol:
   | Spec claim | Real repo (file:line) | Verified? | Note |
   - "Verified?" = ✅ only after find/grep/Read confirmed it ON DISK. ❌ or UNVERIFIED blocks.
   - The file that DEFINES a symbol is the target, not a caller (re-confirm at C4).
   - Examples of claims that MUST be verified against the repo, not assumed:
       * an enum/CHECK includes a value the spec depends on (e.g. `dosage_unit` has `mg/ml`)
       * a cap/limit lives in the file the spec names (grep the actual `.max(...)`)
       * an RPC/function has the signature the plan calls (read its definition)
       * a column exists with the type/precision the plan assumes (information_schema/MCP)
       * a "new" helper/contract isn't already defined elsewhere (no duplication)

1b. OBTAINABILITY OF THE PROMISED OUTPUT — the table above proves a symbol EXISTS; it does NOT
   prove the deliverable can be PRODUCED. A plan can be 100% ✅ on every symbol it names and still
   promise an output the data cannot yield, because the gap is a capability nobody wrote down.
   For every FR / SC / PO of THIS slice that reads, joins, aggregates or reports data, answer:
   | Promise | Granularity/field it needs | Does the real schema yield it? | Evidence |
   - Is the promised output obtainable from the real schema, AT THE GRANULARITY PROMISED?
     (a per-occurrence alert needs a per-occurrence key: if the table only has a parent id, or
     one row covers N occurrences, the promise is not implementable as written)
   - Does the join the promise needs actually exist — FK, or a column to join ON?
   - Does absence of a row mean what the promise assumes? (early returns, swallowed inserts and
     deliberate skips all produce "no row" without meaning "did not happen")
   A promise that fails here is NOT a task to code: it is a DECISION to take back to the operator
   (approximate, or migrate the schema) and the FR/PO must be rewritten to promise what the chosen
   option delivers. Shipping the query anyway ships a number that answers a different question.

1c. CONDIÇÃO DE PARADA — a Evidence Table diz o que verificar, não quando parar. Sem isto o agente
   lê de menos (e o PASS vira carimbo) ou espirala. PARE de buscar quando UMA destas disparar, e
   DECLARE qual foi, no analysis.md:
     (i) BOUNDARY — a cadeia de chamadas alcançou uma fronteira externa (SDK, rede, DB, binário).
    (ii) SATURAÇÃO — 3 arquivos expandidos consecutivos sem nenhuma asserção comportamental nova.
   (iii) TETO — 15 arquivos lidos para esta capacidade (3 arquivos de alta relevância batem 10 medíocres).
   Sobrou arquivo por ler? REGISTRE no fim do analysis.md:
     <!-- deferred: path/a.ts, path/b.sql — motivo: teto atingido; retomar por aqui -->
   O marcador `deferred:` é ponto de retomada da próxima sessão — não é dívida silenciosa.
   Parada NÃO afrouxa o gate: o PASS continua exigindo Evidence Table populada (item 1). Parar com
   linha ❌/UNVERIFIED na tabela é BLOQUEIO, não parada.
   [PILOTO 2026-09 · origin: proactive]

1d. REGISTRE A IGNORÂNCIA EM VEZ DE PREENCHÊ-LA. O `1c` diz quando PARAR; este diz o que fazer com
   o que sobrou sabendo. Toda linha da Evidence Table que não fechou `✅`, e toda promessa do `1b`
   cuja obtenibilidade você não conseguiu decidir, vai para `uncertainty:` — no bloco `po` da AC
   correspondente quando existe, ou numa lista `## Uncertainty` no fim do `analysis.md` quando não.
   Uma linha por item: o que você não sabe · o que faria para saber · o que assumiu enquanto isso.
   REGRA DURA: é PROIBIDO transformar ignorância em conteúdo plausível. Um `uncertainty:` populado
   NUNCA bloqueia o PASS; uma linha ❌/UNVERIFIED na Evidence Table continua bloqueando (item 1).
   Os dois não se confundem: `UNVERIFIED` é uma afirmação da spec que você não conferiu — dívida de
   verificação; `uncertainty` é algo que você conferiu e segue sem resposta — dívida de conhecimento.
   `uncertainty:` vazio significa "nada a declarar", NUNCA "verifiquei tudo".
   ⚠️ Isto NÃO é um canal novo de pergunta ao operador: o limite de 3 marcadores
   [NEEDS CLARIFICATION] do S4 permanece intacto e continua sendo o único caminho para ambiguidade
   que muda escopo, UX, segurança, arquitetura ou modelo de dados. `uncertainty:` é registro, não
   pergunta — se o item PRECISA de decisão do operador, ele é um marcador do S4, não uma linha aqui.
   [PILOTO 2026-09 · origin: proactive · remoção: ver DEVFLOW-META.md, MP-004]

1e. SEGUNDA OPINIÃO INDEPENDENTE (Tier 2, opcional; Tier 0/1: NÃO chame). Com o analysis.md
   escrito e ANTES de declarar PASS, você pode pedir um leitor que não é você:
     ~/SKILLS/devflow/scripts/second-opinion.sh --artifact analysis \
       --spec-dir plans/specs/NNN-feature --file plans/specs/NNN-feature/analysis[-<slice>].md
   Processo frio: o motor vê o analysis, a spec e o plano — nada desta sessão. Recomendado quando a
   análise achou ZERO gaps num Tier 2 (a regra de honestidade abaixo já chama isso de suspeito).
   Cada finding devolvido vira UMA linha no analysis.md, e só uma de duas:
     acolhido — com a evidência (file:line) que você foi buscar por causa dele; ou
     recusado — com o motivo, citando o trecho que o contradiz.
   A opinião é INSUMO, não veredito: não altera sozinha a severidade nem o gate. Um HIGH acolhido
   bloqueia porque VOCÊ o acolheu com evidência, não porque o script o emitiu.
   Saída "unavailable" (nenhum motor) é fail-open: anote no analysis.md e siga — a ausência da
   segunda opinião nunca bloqueia o C1.5.
   [PILOTO 2026-09 · origin: proactive · remoção: ver DEVFLOW-META.md, MP-005]

1f. AFIRMAÇÕES SOBRE CÓDIGO — a Evidence Table confere o que a spec NOMEIA; não confere frases do
   próprio analysis/plan do tipo "X lê/escreve/chama Y". Toda frase assim cita `arquivo:linha` LIDO
   nesta sessão; sem a leitura, vai para `uncertainty:` (1d) — inferência não fecha ✅. Premissa
   carregada sem leitura é a que o C3 desmente (dosiq 097: "o PDF lê a lista viva em todos os
   períodos"; só o atalho de 7d lia — 30/90d já usavam a view).

1g. ESCRITORES DO PRIMITIVO — para cada RPC/tabela/canal que o slice toca, inventarie TODOS os
   escritores por grep do primitivo de ESCRITA (ex.: o nome do upsert), não pelo consumidor que a
   spec cita. Uma linha por escritor: | Primitivo | Escritor (file:line) | Coberto pelo slice? |.
   Escritor fora do escopo vira decisão do operador ou item declarado, nunca surpresa do smoke
   (dosiq 091: o 2º canal de push, `apns_liveactivity`, só apareceu no smoke).
   Achado que corrige o PLANO antes do código vai na seção própria `## Correções ao plano` do
   `analysis-<slice>.md` — achado · evidência medida · correção a aplicar em plan.md/tasks.md —
   referenciada pelo C5/4b. Não improvise subseção dentro de outra (dosiq 085: §4a/§4b dentro de
   Obtainability).
   [origin: reactive · MP-2026-10-03-C15 · 3 observações / 3 specs (085, 091, 097); agregação por
   família C1.5, declarada na proposta]

1h. MATRIZ DE CAMINHOS — quando a MESMA ação do usuário entra por mais de uma superfície (botão de
   notificação, widget/Live Activity, tela cheia, app aberto, job do servidor, outra plataforma),
   liste TODAS numa tabela antes do C2:
   | Ação | Entrada | Plataforma | App (fechado · background · aberto) | Rede (on · off) | Quem executa | Dados disponíveis | Resultado esperado |
   - A mesma ação termina num PONTO ÚNICO (uma função); efeito colateral escrito em um caminho só é o
     farol do bug ("esconder a superfície" existia só no Android; o "Adiar" offline perdia a ação).
   - Cada célula vira um caso de PO MANUAL/smoke (C4). Célula "não sei" = spike, não suposição.
   [PILOTO 2026-10 · origin: proactive (reactive single-spec) · MP-2026-10-11-C15M · dosiq 101: 10 de
   32 achados eram entrada esquecida (C-1, 12, 17, 22, 24, 25, 28, 31, 32). Assinatura de atrito
   prevista: `no-slot` em C1.5 ou C4/PO MANUAL citando "caminho/entrada não listada". Falsificação: 5
   slices com matriz preenchida e zero célula que virou PO ou achado ⇒ REMOVER]

1i. CONTRATOS DE PLATAFORMA — todo comportamento de SDK/SO nativo que o desenho ASSUME (ciclo de vida
   em background, formato de data no fio, quem recebe token/evento, quando a UI redesenha, o que roda
   sem abrir o app) cita a fonte VERIFICADA (doc de contratos do projeto, `file:line` de teste em
   device, ou spike desta sessão). Sem fonte ⇒ vira TASK de spike no device ANTES do C2, e o resultado
   entra no doc de contratos do projeto. "O SO deve…" sem fonte vai para `uncertainty:` (1d).
   [PILOTO 2026-10 · origin: proactive (reactive single-spec) · MP-2026-10-11-C15M · dosiq 101: 6
   achados de comportamento de plataforma descobertos só no device (C-13, 15, 16, 19, 30, 31) — Date em
   segundos desde 2001, `request` falha em background, token só por `activityUpdates`. Assinatura
   prevista: `wrong_premise` em C1.5 citando plataforma. Falsificação: 5 slices nativos com 1i e
   nenhum spike gerado nem premissa corrigida ⇒ REMOVER]

2. CROSS-FILE CONSISTENCY — spec.md ↔ plan.md ↔ tasks.md ↔ analysis.md must AGREE.
   Flag any contradiction (e.g. plan says "insert direct" while analysis says "via RPC").
   Contradiction between artifacts = HIGH at minimum.

3. DATA-MIGRATION COMPLETENESS — if a schema/enum/format/unit changes, there MUST be an
   explicit migration deliverable for existing rows (and a verification query). A format change
   without a data migration is a CRITICAL gap (legacy rows silently orphaned).

4. COVERAGE — every FR→task; every SC→C4 check; every P1/P2 story→independent test;
   every deliverable→task; every touched interface→CON-NNN (or new ADR if breaking).

5. BEHAVIORAL FAILURE MODES — required table for every NEW or CHANGED function/RPC/handler.
   Structure verification (items 1-4) proves a symbol EXISTS and matches the repo; it does NOT
   prove the symbol is ROBUST. An external reviewer catches the second class by instinct — encode
   it so the gate catches it without one. For each function, enumerate the degenerate inputs and
   the expected behavior BEFORE coding:
   | Input / condition | Degenerate value | Expected behavior | Covered (test)? |
   - every nullable arg → NULL
   - every divisor / denominator → 0 and NULL
   - quantities/amounts that round or truncate → 0 (silent no-op risk)
   - every optional JOIN/FK/lookup → missing row (e.g. parent id NULL)
   - every finite-domain field → out-of-set / wrong-case value (needs CHECK/enum guard)
   - boundaries → min / max / empty / negative
   - every monetary/ratio split (`total / n`) → cent-limit where rounding-up exceeds the total
     → truncate (floor), make the last slice absorb a non-negative residue (never a negative price)
   - every optional numeric form field with coercion (`z.coerce.number`) → empty string `''`
     (cleared field) → preprocess `'' => null`; coercion must NOT turn `''` into `0` and fail `.positive()`
   - every localized numeric string → decimal comma (`'1,0'`) → normalize `,`→`.` before `Number()`
     (else `NaN` breaks comparisons/plural)
   - language footguns → e.g. SQL 3-valued logic (`col != x` excludes NULL), float rounding,
     off-by-one. (Stack-specific checklist lives in a project rule, e.g. dosiq R-270 for DB+Zod.)
   A NEW function with an empty failure-mode table is suspect — re-derive it.
   Each row's "Covered?" MUST map to a negative-path test at C4 (not just happy-path).

   USE THE PROJECT'S OWN FAILURE-MODE MANAGEMENT IF IT HAS ONE: if the project maintains an
   internal catalog of failure modes / degenerate inputs / change-preflight (a dedicated rule,
   an AP catalog, a preflight template, a checklist), LOAD IT and treat it as the authoritative
   source for this table — extend the rows above with the project's documented modes rather than
   only the generic ones. This generic list is the floor when the project has no such catalog;
   the project's catalog is the ceiling when it does. (Same principle RC-SEC applies to security.)
```

**Honesty rules (anti-rubber-stamp):**
```
- NEVER write "PASS / 100% / perfeito / nenhum gap" unless the Evidence Table is fully ✅
  AND cross-file consistency holds. A confident PASS over unverified claims is a CRITICAL
  PROCESS FAILURE, not a pass.
- Prefer finding gaps. A first-pass analysis that finds zero gaps on a Tier 2 epic is
  suspect — re-run against the repo before declaring PASS.
- Record resolved gaps with IDs + the evidence that resolved them (don't delete history).
```

```
Severity:
  CRITICAL: constitution conflict; breaking contract w/o accepted ADR; missing task for a
            baseline FR; format/enum/schema change without data migration; target path
            unverified/wrong; cross-file contradiction on a core flow.
  HIGH: ambiguous security/perf requirement; acceptance criterion without verification;
        cap/limit/contract targeted at the wrong file; checklist blocker.
  MEDIUM: terminology drift; weak NFR coverage; task-ordering risk.
  LOW: wording/style/process.

Gate behavior:
  CRITICAL or HIGH present → STOP before C2, report `[DEVFLOW: ARTIFACT ANALYSIS BLOCKED]`.
  Only MEDIUM/LOW → continue to C2 with risks listed in analysis.md.
```

### C2 — Contract Gateway
```
For each file to be modified:
  Grep CONTRACTS_INDEX.md for the file name or its exports.
  IF a contract covers this interface:
    IF change is breaking → HALT
                         → Draft ADR-NNN in DECISIONS_INDEX.md (status: "proposed")
                         → Create decisions/[category]/ADR-NNN.md
                         → Report to human: "Breaking change on CON-NNN. ADR-NNN drafted. Awaiting approval."
                         → Do NOT proceed until ADR status = "accepted"
    IF change is non-breaking (additive, optional fields only) → continue to gate below

[CEREMONY COVERAGE CHECK — audit, do NOT auto-run anything (R-065 HITL invariant)]
This enforces ceremonies by *surfacing a gap*, never by executing them. Two triggers:

  A. TIER AUDIT (static): read state.json.session.ceremonies_run.
     - Tier 2 with zero ceremonies run → WARN: "Tier 2 with no engineering review — run /devflow eng-review before C3?"
     - Plan touches a security/data surface (auth, schema/migration, RLS/policy, grant, secret, PII,
       external input, privileged function) AND RC-SEC not in ceremonies_run → WARN: "Security surface
       touched, no security-review — run /devflow security-review?"
     - UI surface + no design-review, or dev-facing surface + no devex-review → WARN likewise.

  B. DIVERGENCE TRIGGER (dynamic — reality diverged from the plan): if, since the spec/ceremonies were done,
     any of these emerged → HALT and suggest re-running the matching ceremony before continuing:
       - Tier upgraded (e.g. a "small fix" revealed a needed migration → 1→2) → suggest eng-review (+ security-review if data).
       - A contract broke that the spec didn't anticipate → suggest eng-review on the contract change.
       - A new security/data surface appeared that wasn't in scope → suggest security-review.
       - Blast radius exceeded what the spec assumed (files/systems beyond plan) → suggest ceo-review/eng-review.

  Enforcement = mandatory STOP + suggestion; the operator decides whether to run the ceremony or proceed.
  Do NOT trigger on Tier 0/1 work proceeding as planned — that is bloat. Triggers fire on gap or divergence only.

[C2 GATE — always fires after contract check passes, breaking or non-breaking]
Output this summary, then STOP and await go-ahead:

  ╔══ DEVFLOW C2 GATE ══════════════════════════════╗
  ║ Tier              : [0 / 1 / 2] (slice's own)    ║
  ║ Spec dir          : [plans/specs/... or "none"]  ║
  ║ Slice             : [id + scope (FR/tasks), n/a] ║
  ║ Artifact analysis : [file · date · PASS/risks/BLOCKED] ║
  ║                     (a verdict from another slice is n/a, not PASS) ║
  ║ Reality check     : [evidence table ✅ / n/a]    ║
  ║ Files to modify   : [list of files]             ║
  ║ Contracts touched : [CON-NNN list or "none"]    ║
  ║ Rules to apply    : [top R-NNN relevant to task]║
  ║ Watch-for AP-NNN  : [top AP-NNN relevant]       ║
  ║ Ceremony coverage : [ok / gaps / divergence]    ║
  ║ Tasks source      : [tasks.md / TodoWrite only] ║
  ║ C3 order          : [brief implementation seq]  ║
  ║ C4 quality gates  : [lint / test / build cmds]  ║
  ╚═════════════════════════════════════════════════╝

  → Awaiting go-ahead. Options:

      "go" → Update state.json: session.status = "coding"
             IF tasks.md exists:
               - Read tasks.md as the durable task source
               - Mirror tasks into TodoWrite before writing code
               - Update tasks.md at persistent checkpoints
             ELSE:
               IMMEDIATELY create a TodoWrite task list before writing any code:
                 - One task per deliverable from the C1 spec extraction (core + peripheral)
                 - One task per acceptance criterion / DoD item to verify at C4
                 - One task per C4 quality gate (lint, test, build)
                 - One task per C5 post-code step (AP/R/ADR memory update, journal, state.json)
             Mark each task complete immediately when finished — never batch completions.
             TodoWrite is runtime context; tasks.md is durable context when present.
             Then DEVFLOW proceeds to C3 → C4 → C5

      /deliver-sprint → Update state.json: session.status = "coding"
                        Create TodoWrite task list from tasks.md when present; otherwise same
                        structure as "go" above.
                        Hand off C3/C4 to /deliver-sprint; DEVFLOW resumes at C5

      "stop" → Update state.json: session.status = "halted"
               Abort session, preserve all changes in state.json and git working tree
```

### C3 — Implementation Order
```
Follow this order when touching multiple layers:
  1. Schemas (src/schemas/ or equivalent) — define data contracts first
  2. Services (feature services, shared services) — business logic
  3. Components (feature components) — UI
  4. Views / pages — orchestration
  5. Tests — coverage
  6. Styles — isolated last

Apply all relevant R-NNN rules during implementation.
Check anti-patterns before each significant operation.

A ordem acima é de DEPENDÊNCIA, não cronograma: schemas antes de services porque services
dependem deles, não porque a semana começa no schema.
Tier 1+: quando o `proof:` de uma PO é um teste, escreva o teste ANTES da implementação e cole a
falha esperada no campo `red:` do bloco. Vale se a falha for por asserção ou símbolo ausente;
falha por sintaxe/import é teste quebrado, não teste vermelho. Tier 0 pula (anti-bloat).
Após CADA arquivo, rode o `Validate:` da task (comandos resolvidos no C1). Não avance com erro
pendente. O `guard:` NÃO migra para cá — o C4 segue sendo o portão único de fechamento.
[PILOTO 2026-09 · origin: proactive]

Falhou o gate? ORDENE os erros por dependência antes de corrigir: imports/resolução de módulo →
tipos/schemas → lógica → estilo. Corrigir lógica antes do tipo gera retrabalho e mascara a causa.

Higiene de contexto e zero escape hatches:
  - PROIBIDO escrever comentários de arqueologia de entrega no código-fonte (`// spec 125:`,
    `// fatia 2:`, `// Smoke 20/11:`, `// RC6 #845:`). Histórico de entrega pertence ao commit/PR;
    comentário no código só é permitido para documentar invariante atemporal de domínio, SO ou
    hardware que o tipo ou nome não expresse.
  - PROIBIDO adicionar `eslint-disable` para `react-hooks/exhaustive-deps`,
    `react-hooks/set-state-in-effect` ou `no-restricted-syntax` para calar o linter — ataque a
    causa raiz ou extraia o hook/primitiva canônica.
```

### C4 — Quality Gates
```
CRITICAL: Run lint BEFORE each git commit during C3 implementation, not only as a final gate.
  A commit with lint errors forces a fixup commit that pollutes git history and breaks CI.
  Sequence: implement → lint → fix lint → commit. Repeat per logical unit.

Run project-specific quality commands (from state.json or knowledge.json):
  Lint:   [project lint command]
  Tests:  [project test command for changed files]
  Build:  [project build command if applicable]

LOOP DE CORREÇÃO — CONDIÇÕES DE ABORTO (só se aplica quando um gate falhou):
  PARE, não tente de novo, e ESCALE ao operador citando QUAL condição disparou:
    (a) DELTA LÍQUIDO — a correção introduziu mais erros do que resolveu (conte antes e depois; o
        sinal é o delta, não o número de tentativas).
    (b) REPETIÇÃO IDÊNTICA — o MESMO erro (mesma mensagem/stack) persiste após 3 tentativas.
        Critério observável; "escale se estiver travado" não é, porque o agente sempre acha que a
        próxima tentativa resolve.
    (c) RECLASSIFICAÇÃO DE ESCOPO — o conserto exige mudança arquitetural, não conserto de build.
        Isto deixou de ser C-mode: volta para Planning. Não é apelo à disciplina, é condição.
  Ao abortar: NÃO commite, NÃO push, NÃO marque PO como `[x]`. Registre o estado e pare a resposta
  (R-065: sem mais tool calls após o STOP).
  [PILOTO 2026-09 · origin: proactive]

Verify R-221 SQP release evidence independently from lint/tests:
  - platform(s) identified
  - SemVer impact recorded
  - version source(s) updated when impact is not no-user-impact
  - CHANGELOG.md [Unreleased] updated in Portuguese
  - mobile store-note relevance recorded when Mobile is affected

CLOSE EVERY PROOF OBLIGATION (Tier 1+). For each `po` block of the task whose status is `[ ] open`:
  1. Run its `proof:` command (or perform the `MANUAL —` action).
  2. Paste the actual output into the transcript.
  3. Confirm the output shows `expect:`.
  4. Run the `guard:` check and confirm no regression at the tier's required level.
  5. ONLY THEN flip `status: [x] done`.
  The turn does NOT close while any PO is still `[ ] open`. `[x]` without pasted evidence is a
  protocol violation — it is the exact prematurely-"done" failure POs exist to prevent.
  MANUAL POs require concrete pasted evidence too (screenshot/curl/output), not just a claim.

  SMOKE EM DEVICE POR MATRIZ (quando o slice tem 1h): o roteiro de smoke é a matriz de caminhos;
  rode-a INTEIRA num build antes de corrigir. Cada achado entra no `analysis-<slice>.md` na hora
  (`## Correções ao plano`), e as correções saem em LOTE — um PR, um build novo, matriz de novo. O
  operador pode segurar o PR até a matriz fechar. Corrigir-e-buildar por achado é o padrão a evitar.
  [PILOTO 2026-10 · origin: proactive (reactive single-spec) · MP-2026-10-11-C15M · toca o C4 COM
  incidente real: dosiq 101 = 8 builds iOS por 1 achado por vez; as 2 rodadas em lote fecharam 7
  achados em 2 builds. 2ª observação: dosiq 092 (`no-slot`, como forçar condições de smoke). Assinatura
  prevista: `no-slot` em C4/PO MANUAL. Falsificação: 5 slices com smoke em device em que o lote não
  reduziu builds (builds ≥ achados) ⇒ REMOVER]

  PRÉ-VOO MECÂNICO ANTES DE `awaiting_smoke`: antes de estacionar qualquer sessão em
  `awaiting_smoke` para o operador humano:
    1. Sanidade de manifesto/env em worktree: se mobile/OTA, rode `npx expo config --type public`
       no worktree atual e confirme variáveis públicas obrigatórias preenchidas (`supabaseUrl`,
       `supabaseAnonKey` — previne tela preta estilo `096 A`).
    2. Compilação da plataforma tocada: se tocou `apps/web`, `npm run build:web` exit 0; se tocou
       código nativo (`android/`/`ios/`/módulo Expo), compilação nativa local exit 0.
    3. Roteiro enxuto ao operador: separe explicitamente o que já foi provado por teste/build do
       que requer julgamento humano de produto/UX (com o estado exato de conta/dados exigido).
  [PILOTO 2026-11 · origin: proactive · MP-2026-11-26-PRESMOKE · assinatura prevista: `no-slot` ou
  `stale` em C4 pré-smoke · falsificação: 5 slices mobile/web sem nenhum defeito mecânico barrado
  antes do smoke ⇒ REMOVER]

  DECLARE `evidence_class:` ao fechar e confronte com o que o `proof:` prometia:
    proof: era comando executável → `execution` ou `reconciliation`. Fechar com `static-read` ou
      `inference` um proof que prometia execução é REJEITADO no Pass 0.
    proof: MANUAL — → `execution` (ação feita, evidência colada) ou `[!]` com motivo.
  Não pôde rodar? `status: [!] unavailable — <motivo>`. NÃO invente saída, NÃO marque `[x]`,
  NÃO trave a sessão. `[!]` é dívida visível e o Pass 0 a reporta como gate desarmado.
  Fechou com `execution` mas sobrou algo que você não sabe — um caminho que a prova não cobriu, um
  ambiente que não pôde exercitar? Declare em `uncertainty:` no MESMO bloco, ao fechar. Prova forte
  com ponto cego declarado é honesta; prova forte com ponto cego calado é como o `[x]` sem evidência
  se parece por dentro. `uncertainty:` NÃO rebaixa a `evidence_class` nem reabre a PO.
  [PILOTO 2026-09 · origin: proactive · INV-5: sem incidente real ⇒ piloto]
  [PILOTO 2026-09 · origin: proactive]

Verify every acceptance criterion and DoD item extracted in C1 spec read.
All gates must pass AND all DoD items must be checked before proceeding to C5.

⚠️ DoD VERIFICATION IS MANDATORY AND INDEPENDENT FROM LINT/TESTS.
  "Tests pass and lint is clean" does NOT mean DoD is complete. Both conditions
  must be satisfied independently. Lint passing with a missing implementation is
  still a failed DoD.

  FILE-BY-FILE DoD VERIFICATION — for EACH file listed in spec deliverables:
    1. Open the file with the Read tool (not grep, not memory, not assumption).
    2. Locate the specific function, schema, enum, switch-case, or class from the spec.
    3. Confirm the change is present at the DEFINITION file (see C1 canonical path).
       Confirming the caller is NOT sufficient.
    4. Cite the exact line number and code excerpt that satisfies the criterion.
       Example: "targetEnum at line 12 now includes 'new_value' ✓"
    5. If the change is NOT present: HALT. Do not proceed to C5.
       Implement the missing change, re-run quality gates, then re-verify.

  WHY FILE-BY-FILE MATTERS:
    Silent failure patterns (try/catch returning {success:false}, enum rejection,
    missing case in switch) will NOT surface in lint or unit tests when mocks are used.
    The only way to confirm a change was made is to read the file and see it.
    "I checked the file and it looked OK" is not verification — cite the line.
```

### RC5 no fluxo Coding — entre o C4 e o C5 (Tier 1+; Tier 0 pula)

Com os gates do C4 verdes, rode o RC5 (seção *R1*, abaixo) sobre o diff, antes do C5 e de qualquer push.

- É a forma avulsa do RC5, não uma troca de modo: `session.mode` continua `coding` e não é preciso novo comando do operador.
- Se o RC5 alterar código, repita os gates do C4 antes de seguir.
- Se houver item ASK, PARE e aguarde a decisão do operador antes do C5.

### C5 — Post-Code Protocol (mandatory — do not skip)

Execute this checklist IN ORDER:

```
  [ ] 0. FILTRO LINTER/TEST-FIRST, PROSE-LAST (obrigatório ANTES de cunhar AP-NNN ou R-NNN):
      a. Padrão sintático/AST repetível em qualquer arquivo → codifique regra `error` em
         `eslint.config.js` com mensagem prescritiva (por que falha + qual primitiva usar).
         PROIBIDO criar prosa nova para o que cabe em AST. Se a regra substituir memória
         existente, marque a antiga com `status: "superseded"`, `layer: "cold"` e `automated_by`.
      b. Bug de cálculo ou transição de estado pura → codifique teste unitário ou de propriedade
         (`fast-check`) no pacote `core`. PROIBIDO narrar bug de cálculo como `AP-NNN` genérico.
      c. Somente contratos cross-camada, banco/RLS, migrações ou comportamento de plataforma
         nativa não-verificáveis estaticamente viram `AP-NNN` ou `R-NNN` nos passos 1 e 2 abaixo.
  [ ] 1. New bug found and fixed?
      → FIRST search for an EXISTING pattern of the same CLASS, then decide increment-vs-coin:
          a. Run the project's class search over the memory index (e.g. dosiq:
             `node scripts/recount-memory.mjs --find-similar "<one-line description of the bug>"`).
             No such tool in this project? Then `grep` the index for the words that name the
             MECHANISM, not the surface (search "gate reports success without running", not the
             file name).
          b. Vary the terms at least once. These searches match TERMS over title/summary/keywords —
             they are NOT semantic. Measured on dosiq 2026-09-04: the paraphrase
             "fixture written by the author carries the premise" did NOT return AP-346, the exact
             parent, coined the day before, because its title says "paired patterns" and not
             "fixture". NOT MATCHING IS THEREFORE NOT PROOF OF A NEW CLASS — it is a first pass.
          c. Matched? → INCREMENT: append a dated amendment to the existing AP (what THIS instance
             adds to the rule) + update its index line. Do NOT coin a sibling ID.
          d. No match after varying terms? → coin AP-NNN in ANTI_PATTERNS_INDEX.md +
             anti-patterns/[cat]/AP-NNN.md, checking the ID against the index ON DISK (AP-343).
      → The journal entry MUST record the TERMS used and the outcome (matched <ID> / no match).
        A new AP with no such line in the journal is a GATE VIOLATION, not an oversight: without
        the terms nobody can tell a real search from a claimed one — and "searched, found nothing"
        is exactly the shape of a step that never ran (AP-325 family).
      ⚠️ PREREQUISITE — the search is only as fresh as the compiled index. If the project keeps a
        compiled memory index, re-run its freshness gate (dosiq:
        `node scripts/compile-memory-index.mjs --check`; exit != 0 means recompile) and recompile
        BEFORE searching. Memory coined in THIS session is the most likely to match the next bug
        and is precisely what a stale index cannot see (R-289 class: the source moved, the derived
        artifact did not). Note that a legitimate gap remains after recompiling: entries with
        status archived/superseded are excluded BY DESIGN (dosiq 2026-09-04: 611 on disk, 573 in
        the index, the 38 being archived) — that difference is not staleness, do not "fix" it.
  [ ] 1b. SOMETHING TRIED, MEASURED AND REVERTED? → append an entry to the attempts ledger.
      This is the SYMMETRIC step to item 1: the protocol has a path for what WORKED (AP / R / ADR /
      CON) and, until now, none for "I tried it, I measured it, it did not work, I reverted it".
      Without it the next session re-implements the same rejected intervention under another name,
      measures it again, reverts it again — and no gate complains (measured on dosiq: the two
      rejected rankings of spec 060 produced ZERO AP and ZERO R, and lived only in a `state.json`
      note whose own header orders it deleted).
        a. One line per INTERVENTION (not per defect), with the NUMBER measured, the BASELINE it was
           measured against, the CAUSE it fell, the SHA (or an explicit `trace` when the revert never
           became a commit — declaring absent provenance beats inventing it), and `terms` written on
           purpose so someone else's search actually finds it. `verdict` also admits `accepted`:
           without the denominator of accepted attempts the rejection rate means nothing.
        b. If the project ships a ledger tool, use it (dosiq:
           `node scripts/attempts.mjs --add '<json>'`, then `--check`, whose exit code MUST be read
           WITHOUT a pipe). Otherwise append to `.agent/memory/attempts.jsonl` by hand.
        c. Write the entry in a commit SEPARATE from the intervention itself. An entry born in the
           same commit dies in that commit's `git revert` — the memory would roll back together with
           the code, which is exactly what this step exists to prevent.
      ⚠️ Where a gate can and cannot help: `--check` cross-references the `git log` reverts and
      fails on any that has no entry, so REVERTING BY COMMIT without registering is impossible. A
      revert done in the WORKING TREE, before any commit, leaves no trace in git — for that case
      this checklist step is the only mechanism. Declared limit, not an oversight.
  [ ] 1c. DID THE DEVFLOW ITSELF GET IN THE WAY? → append ONE line to
      `.agent/memory/process-friction.jsonl`. Sibling of items 1 and 1b: same shape, same cost,
      different subject — 1 records what the CODE taught, 1b what a REVERTED attempt taught, 1c
      what THIS PROCESS taught. Without it the third lesson has nowhere to go and dies in the
      directory where it was learned.
      Append a line when a gate could not be satisfied as written, when the model had no slot for
      an artifact the work needed, when you invented a convention the skill does not provide, when
      two skill files disagreed, or when an instruction described a reality that had changed:
        {"ts":"<ISO>","skill":"devflow-code","section":"<C1.5 | RC5 Pass 0 | S4 | ...>",
         "kind":"unsatisfiable|no-slot|reinvented|contradiction|stale",
         "what":"<what the instruction says vs what the work needed — one line>",
         "workaround":"<what you did INSTEAD; this field is the payload>",
         "spec":"<NNN or task ref>","promoted":null}
      `kind` is a CLOSED vocabulary on purpose: free text cannot be counted, and counting is the
      whole point — the mutation bar is "3+ independent observations from ≥2 distinct specs".
      ⚠️ **The `workaround` is the value, not the complaint.** A previous session invents the fix
      (a per-slice analysis file, a heading the template lacks, a scope the gate forgot) and writes
      it inside its own spec directory, where nobody will ever count it. This line is how the fix
      leaves that directory.
      This step is SELF-CONTAINED: one line, no knowledge of `DEVFLOW-META.md` required, and you
      do NOT open it. Observing is C5; APPLYING a mutation stays behind the operator's command and
      human approval (R-065).
      A session that hit no friction writes nothing — silence is the expected default, and a line
      invented to look diligent poisons the count.
      📅 **Falsification clause:** if after 10 coding sessions this ledger holds fewer than 3
      lines, the step is NOT working — REMOVE it, do not enforce it harder. Friction with a process
      is constant; an empty ledger means detection does not fit the flow. Same verdict D4 got.
  [ ] 2. New pattern discovered (and not enforceable by lint/test per step 0)? → Add R-NNN to RULES_INDEX.md + rules/[cat]/R-NNN.md
  [ ] 3. Contract updated? → Update CONTRACTS_INDEX.md (CON-NNN) + contracts/[cat]/CON-NNN.md
  [ ] 4. Architectural decision made? → DECISIONS_INDEX.md ADR-NNN (status: "accepted") + detail file
  [ ] 4b. ARTIFACT TRUTH RECONCILIATION (Tier 1+) — what the implementation DISPROVED gets fixed
      where it is USED, in THIS commit. Implementation is the only thing that can refute a
      planning artifact; when it does, the artifact becomes a trap for whoever reads it next.
      ⚠️ An appendix of corrections with the body left contradicting it is NOT this step. It is
      worse than nothing: it forces the next reader to hold two versions and pick, and a
      "the appendix wins" note is a patch, not a design. The body is the canonical doc — fix it.
        a. Rewrite the premise AT ITS POINT OF USE: the FR/SC/PO in spec.md, the section in
           plan.md, the row in the Target Files table, the task in tasks.md. A requirement that
           became unachievable is REWRITTEN to promise what IS achievable, or marked blocked on a
           NAMED decision. It is never left asserting the impossible.
        b. Annotate the artifact that asserted it, IN PLACE, with the date — including a
           **ceremony finding**. Ceremony sections are append-only by design, so a refuted finding
           stays wrong forever unless the correction sits next to it. The dangerous case is the
           finding whose CONCLUSION was right and MECHANISM wrong: verifying the conclusion
           CONFIRMS it, so nobody re-derives the mechanism, and the fix lands on the wrong line.
        c. Keep a short record-of-corrections section: what was wrong or missing · how it was
           verified · where the correction now lives. Its header must say it is HISTORY, not the
           source of truth.
        d. Re-validate `checklists/requirements.md`: UN-CHECK every item that stopped being true
           and name why. An all-green checklist over a requirement that became unachievable
           asserts a review that did not happen (AP-325 class) — a stale ✅ outranks an open box
           in how much damage it does.
      A slice that refuted nothing writes nothing here. Silence is valid; a stale ✅ is not.
  [ ] 5. Acquire lock → update relevant index files → release lock (see Locking Protocol)

  [ ] 6. Append to events.jsonl:
      {timestamp, event: "coding_complete", files: [...], rules_applied: [...], aps_triggered: [...]}

  [ ] 7. Write journal entry to memory/journal/YYYY-WWW.jsonl
      Include R-221 SQP release log for code-changing work:
        - affected platform(s)
        - SemVer impact
        - old/new version(s), or no-user-impact justification
        - CHANGELOG.md entry summary
        - store-note relevance for mobile changes

  [ ] 7b. HANDOFF — o que a PRÓXIMA sessão precisa saber, onde ela lê sem o operador pedir.
      O journal (7) é lido só pelo distill e o attempts.jsonl (1b) só pela busca do C5: nenhum dos
      dois chega à sessão seguinte. O state.json chega (Bootstrap, passo 1). Grave nele, no mesmo
      write do item 8, o bloco `session.handoff` — SOBRESCREVE o da sessão anterior:
        {"written_at":"<ISO>","spec":"<NNN ou null>",
         "next_step":"<a próxima ação concreta, uma linha>",
         "failed":[{"what":"<abordagem>","reason":"<motivo EXATO: mensagem, saída, file:line>",
                    "attempt":"<id/terms no attempts.jsonl, ou null>"}],
         "worked":[{"what":"...","evidence":"<comando+saída ou file:line DESTA sessão>"}],
         "not_tried":["<ideia ou item sem evidência>"]}
      REGRAS DURAS:
        - `reason` é o erro ou a saída literal. "não funcionou", "deu problema", "falhou" sem o
          porquê é PROIBIDO: sem o motivo exato a próxima sessão tenta de novo.
        - DEMOÇÃO: um item vai em `worked` só com evidência colada NESTA sessão. Sem evidência, ele
          vai para `not_tried`, mesmo que você "tenha certeza". Isto vale para o que foi herdado
          do handoff anterior: evidência de outra sessão não conta como evidência desta.
        - Falha que foi uma intervenção REVERTIDA: primeiro registre no attempts.jsonl (1b) e
          aponte para ela em `attempt`. O histórico durável fica no ledger; o handoff pode ser
          sobrescrito sem perder nada. Journal e attempts.jsonl continuam APPEND-ONLY.
        - Nada falhou? `failed: []`. Lista vazia é um resultado válido. Não invente falha.
      SEM state.json (repo com .agent/ parcial, como o próprio devflow): escreva o mesmo conteúdo
      na seção "Próximo passo exato" da spec. Sem spec, escreva no fim da resposta final.
      [PILOTO 2026-09 · origin: proactive · remoção: ver DEVFLOW-META.md, MP-006]

  [ ] 8. UPDATE state.json (FINAL STEP — DO NOT SKIP):
      ✅ Set session.status = "completed"
      ✅ Increment memory.journal_entries_since_distillation
      ✅ Update quality_gates.index_loaded_at = now
      ✅ Write to disk and verify

  [ ] 9. IF journal_entries_since_distillation >= genes.memory_distillation_threshold
      → avise o operador que está na hora do `/devflow-distill` e PARE. NÃO inicie o modo
        Distillation: quem inicia modo é o operador (R-065).
```

### Integration with /deliver-sprint
```
BEFORE /deliver-sprint: run DEVFLOW Bootstrap (phases 0 + C1 + C2)
DURING /deliver-sprint: follow C3 + C4 as implementation constraints; run RC5 before the push (Tier 1+)
AFTER /deliver-sprint:  run DEVFLOW C5 (Post-Code Protocol — memory update)

If /deliver-sprint is not available, follow C1-C5 directly.
```

---

## Mode: Reviewing

**Purpose:** Analyze code changes against memory constraints. Update memory with findings.

### R0 — State Transition to Reviewing

Immediately update state.json:

```json
{
  "session": {
    "mode": "reviewing",
    "status": "reviewing",
    "goal": "<PR number or branch name being reviewed>"
  }
}
```

### R1 — Load Review Context & RC5 Pre-Landing Code Review

**Context:** The Gemini Code Assist GitHub reviewer is being retired. RC5 absorbs its checklist and fix-first protocol as a local, pre-push ceremony to prevent regressions. The advantage: the agent that wrote the code already has the full context — no cold-start, no repo re-read. Review the diff only.

```
Load: RULES_INDEX.md, ANTI_PATTERNS_INDEX.md, CONTRACTS_INDEX.md, DECISIONS_INDEX.md
For rules/APs:
  - always include `hot`
  - include `warm` matching the PR scope, changed files, tags, and stack
  - exclude `cold` unless the review requires historical investigation
For rules/APs/contracts relevant to the PR scope: load their detail files
```

**RC5 Execution (Tier 1+ only; skip on Tier 0):**

Compute the diff against the base branch (`git diff $(git merge-base HEAD main)`) and run Pass 0 (PO audit) then the Pass 1 CRITICAL checklist. Pass 2 (Informational) remains reserved for a future version — do NOT run it even on Tier 2 (it was NOT enabled in v2.1).

RC5 is also invocable standalone: `/devflow code-review` (runs without requiring the full Reviewing mode cycle).

#### Pass 0 — Proof Obligation Audit (Tier 1+, run FIRST)

Before judging quality, verify the proofs exist. This is mechanical and cheap — a weak model can
do it without architectural judgment:

```
0. Establish the SCOPE first: the POs this slice OWNS (`slice:` field, or the slice's row in the
   spec's slice table). POs owned by a later slice are OUT of scope here — auditing them would
   reject every slice of every sliced epic, which is how a gate teaches the agent to skip it.
   Unsliced spec ⇒ scope is every PO.
1. `rtk grep '```po' <spec files>` → list the POs IN SCOPE.
2. For each in-scope PO: is status `[x] done`? If any is still `[ ] open`, the work is INCOMPLETE — reject, return to C4.
3. For each `[x]`: is there pasted evidence in the transcript showing `expect:`? A `[x]` with no
   evidence is "affirmed, not demonstrated" — treat as a critical finding, return to C4.
3b. Confronte `evidence_class:` com o que o `proof:` prometia. Comando executável fechado com
   `static-read` ou `inference` = "afirmado, não demonstrado" → rejeite, volte ao C4.
3c. `[!] unavailable` NÃO é `[x]`: conte-o à parte e REPORTE cada um como gate desarmado, com o
   motivo. Um slice pode landar com `[!]`; o que não pode é o `[!]` passar despercebido.
4. MANUAL POs: scrutinize harder — the evidence is human-judged, so confirm it actually shows the claim.
5. Confirm each PO's `guard:` ran and showed no regression at the tier level.
```

Only after every IN-SCOPE PO is demonstrated (not merely claimed) proceed to Pass 1 quality review.

#### Pass 1 — CRITICAL Checklist

> **Checklist is stack-agnostic BY DESIGN.** The bullets below name bug CLASSES with
> illustrative examples from various stacks — the examples teach the shape of the bug, they
> are NOT an allowlist of what to look for. Concrete, project-specific instances come from
> item 6 (Domain Rule Conformance), which materializes them from the PROJECT's own catalogs
> loaded in R1. Do not hardcode any single project's stack here.
> Quando o projeto possuir `scripts/select-rules.mjs`, rode `node scripts/select-rules.mjs --diff-file <diff> --format card --limit 10` como checklist rápido de `bad -> fix` sobre os hunks do diff durante o RC5.

**1. SQL & Data Safety:**
- String interpolation in SQL (even if values look numeric — use parameterized queries)
- TOCTOU races: check-then-set patterns that should be a single atomic conditional write
- Bypassing the project's validation/service layer for direct DB writes (e.g. Rails `update_column`, Prisma raw queries, calling the DB client directly from UI code when a service owns that table)
- N+1 queries: missing eager loading / batched fetch for associations used in loops/views

**2. Race Conditions & Concurrency:**
- Read-check-write without uniqueness constraint or duplicate key error handling
- find-or-create without unique DB index — concurrent calls can create duplicates
- Status transitions that don't use atomic `WHERE old_status = ? UPDATE SET new_status`
- Unsafe HTML rendering (`dangerouslySetInnerHTML`, `v-html`, `.html_safe`) on user-controlled data (XSS)

**3. LLM Output Trust Boundary:**
- LLM-generated values (emails, URLs, names) written to DB without format validation — add guards (`EMAIL_REGEXP`, `URI.parse`, `.strip`)
- Structured tool output (arrays, hashes) accepted without type/shape checks before database writes
- LLM-generated URLs fetched without allowlist — SSRF risk if URL points to internal network
- LLM output stored in knowledge bases without sanitization — stored prompt injection risk

**4. Shell Injection:**
- `subprocess.run()` / `Popen()` with `shell=True` AND f-string interpolation — use argument arrays
- `os.system()` with variable interpolation — replace with `subprocess.run()` + argument arrays
- `eval()` / `exec()` on LLM-generated code without sandboxing

**5. Enum & Value Completeness:**
When the diff introduces a new enum value, status string, tier name, or type constant:
- **Trace it through every consumer.** Read (don't just grep — READ) each file that switches on, filters by, or displays that value. If any consumer doesn't handle the new value, flag it.
- **Check allowlists/filter arrays.** Search for arrays containing sibling values and verify the new value is included.
- **Check `case`/`if-elsif` chains.** If existing code branches on the enum, does the new value fall through to a wrong default?

**6. Domain Rule Conformance (project-sourced — this is where the project's stack enters):**
The catalogs loaded in R1 (project `CLAUDE.md` critical-rules section, `hot`/`warm` R-NNN and
AP-NNN, contracts) ARE the concrete checklist for this project. For EACH changed hunk:
- Map it against the loaded rules/APs and **cite the id** (`R-NNN`/`AP-NNN`/`CON-NNN`) when
  flagging — a finding grounded in the project's own catalog outranks a generic hunch.
- Pay special attention to the classes that generic linters/reviewers miss because they are
  project contracts, not language errors: domain value semantics (units, enum values that must
  match DB CHECK constraints verbatim), mandated call order between operations, date/timezone
  handling rules, and which layer is allowed to write which table.
- If a hunk touches a domain the catalog covers, review it AGAINST the catalog, not from
  first principles.

Optional per-project overlay: if `.agent/memory/rc5-domain.md` exists, load it as additional
Pass 1 items — projects use it for worked examples too verbose for their rule index. Absence
is normal (the indexes alone are sufficient).

#### Verification of Claims (Anti-Rationalization Rules)

These prevent the agent from rationalizing away real issues:
- If claiming "this pattern is safe" → cite the specific line proving safety
- If claiming "this is handled elsewhere" → read and cite the handling code
- If claiming "tests cover this" → name the test file and method
- NEVER say "likely handled" or "probably tested" — verify or flag as unknown

#### Pre-Report Gate (Tier 1+; antes de escrever qualquer achado)

Um achado que não passa nos três testes abaixo NÃO é reportado. Isto é o simétrico do
*Verification of Claims*: aquele impede descartar bug real, este impede inventar bug irreal.

1. **LIMIAR.** Reporte apenas o que você sustentaria numa aposta — acima de ~80% de confiança de
   que é defeito real neste código, não uma preferência sua. Abaixo disso, CALE. Não é uma nota
   numérica a registrar: é o teste verbal "eu apostaria que isto quebra?".
2. **PROVA OBRIGATÓRIA para HIGH e CRITICAL.** Severidade alta sem as três partes é rebaixada a
   MEDIUM ou descartada:
     (a) o snippet exato (`file:line`) onde o defeito mora;
     (b) input / estado concreto → desfecho errado (o mesmo par do `failure_scenario`);
     (c) **por que as guardas atuais não pegam** — qual teste, tipo, schema ou lint deveria ter
         barrado e não barra. Sem (c) o achado é uma hipótese, e hipótese não é CRITICAL.
3. **ZERO ACHADOS É RESULTADO CORRETO E ESPERADO.** `Pre-Landing Review: No issues found.` é uma
   saída válida e frequente. NÃO fabrique achado para justificar a execução do RC5 — inventar um
   MEDIUM para a revisão "render algo" é a falha que este gate existe para impedir, e custa mais
   caro que não revisar, porque ensina o operador a ignorar a saída.

O catálogo de falsos positivos NÃO se repete aqui: ver *Suppressions — DO NOT flag*, abaixo.
[PILOTO 2026-09 · origin: proactive · remoção: ver DEVFLOW-META.md, MP-004]

#### Fix-First Protocol

This heuristic determines what is auto-fixed vs what requires operator judgment:

```
AUTO-FIX (agent fixes without asking):     ASK (needs human judgment):
├─ Dead code / unused variables            ├─ Security (auth, XSS, injection)
├─ N+1 queries (missing eager loading)     ├─ Race conditions
├─ Stale comments contradicting code       ├─ Design decisions
├─ Magic numbers → named constants         ├─ Large fixes (>20 lines)
├─ Missing LLM output validation           ├─ Enum completeness
├─ Version/path mismatches                 ├─ Removing functionality
├─ Variables assigned but never read       └─ Anything changing user-visible
└─ Inline styles, O(n*m) view lookups        behavior
├─ Delivery-archaeology comments (// spec, // RC6, // smoke date) → remove or rewrite as timeless invariant
```

**Rule of thumb:** If the fix is mechanical and a senior engineer would apply it without discussion → AUTO-FIX. If reasonable engineers could disagree about the fix → ASK.
**Critical findings default toward ASK** (they're inherently riskier).
**Informational findings default toward AUTO-FIX** (they're more mechanical).

#### Suppressions — DO NOT flag

- Redundancy that is harmless and aids readability
- "Add a comment explaining why this threshold was chosen" — thresholds change, comments rot
- "This assertion could be tighter" when it already covers the behavior
- Consistency-only changes (e.g., wrapping a value in a conditional to match another constant)
- Regex edge cases on constrained inputs where the edge case never occurs in practice
- Tests that exercise multiple guards simultaneously — that's fine
- Eval threshold changes tuned empirically
- Número mágico cujo significado é óbvio no contexto imediato (`* 1000` para ms, `/ 100` para %)
- Falta de try/catch sob um error boundary, middleware ou supervisor que já captura — cite o
  captador ao suprimir; sem citá-lo, isto não é supressão, é suposição
- ANYTHING already addressed in the diff being reviewed — read the FULL diff before commenting

#### Specialists Dispatch (Conditional on /cavecrew)

```
IF `/cavecrew` skill exists in the local environment:
  → Spawn cavecrew-investigator for each specialist:
    1. Testing specialist: detect coverage gaps that CI doesn't catch
    2. Security specialist: deeper analysis complementing Pass 1 CRITICAL
    3. Performance specialist: bundle impact and N+1 in views
  → Output comes back compressed (~60% smaller via caveman compression)
  → Consolidate findings into the RC5 output
ELSE:
  → List the 3 categories as reference for operator manual review
  → Do NOT block RC5 — primary review continues normally
```

#### RC5 Output Format

```
Pre-Landing Review: N issues (X critical)

**AUTO-FIXED:**
- [file:line] Problem → fix applied

**NEEDS INPUT:**
- [file:line] Problem description
  Recommended fix: suggested fix
```

If no issues found: `Pre-Landing Review: No issues found.`
Be terse. For each issue: one line for the problem, one line for the fix. No preamble, no summaries, no "looks good overall."

#### RC5 State & Events

- Update `state.json`: `"code_review": {"status": "clean|issues_found", "critical": N, "auto_fixed": N, "ask_items": N}`
- Append to `events.jsonl`: `{"event": "code_review_complete", "critical": N, "auto_fixed": N, "ask_items": N, "specialists_dispatched": bool}`
- If findings are recurrent (>2x in same project) → propose AP-NNN to operator
- Write journal entry with review summary

If there are ASK items → STOP and await operator decision. (Do not proceed to R2).

### RC6 — Independent AI Review (`/devflow ai-review`)

**Context:** RC5 is the *author* reviewing their own diff — strong for fix-first cleanup, but it is **not independent** (same agent, same context, same blind spots). When the Gemini GitHub reviewer retires, the property that disappears is the *independent second opinion on the PR*. RC6 restores exactly that property and nothing else. **RC5 and RC6 are complementary, not redundant:** RC5 = self-check before PR (in-context, fix-first); RC6 = independent gate on the PR (fresh context, flag-only).

**Invocation:** Solo, forceable at any time: `/devflow ai-review [<PR#>]`. Recommended trigger: after the PR is opened (manual `rtk ai-review <PR#>` or a local `post-push` hook). Tier 1+ (skip Tier 0).

**Independence is the whole point — enforce it by construction:**
- Run in a **fresh headless process**, NOT in the coding agent's session. Do **not** pass the coder's chat history, reasoning, or "what I intended" — only the diff + the rule catalogs. Cold-start is the feature, not a cost.
- Engine (OAuth quota, **$0 marginal** — no metered API):
  - **Primary: `agy -p` (`gemini-4-neon-medium` base, escalando chunks `HOT` para `gemini-4-neon-high` via `C2`; fallback `gemini-4-hydrogen-medium`)** — larger weekly quota, absorbs routine volume. Notas empíricas de CLI (`agy 1.5.13`): `--mode plan` é no-op com `--disable-slash-commands`; `--effort` conflita com nomes de modelo sufixados (o esforço vai no próprio sufixo do modelo); teto real de ~`79.6K` `input_tokens` no Turn 1 mesmo via `--input-format stream-json`. Se a cota do `agy` estiver curta, `RC6_ENGINE_AGY=0` desliga o `agy` e executa o Pass A (Tier 1 e Tier 2) no `claude`.
  - **Pass B (`tier2` / migration / architectural): `claude -p` (`RC6_CLAUDE_MODEL`, default `sonnet`)** — stronger reasoning; se `RC6_ENGINE_CLAUDE=0` ou `claude` falhar, faz fallback chunked para `agy -p` escalado via `RC6_AGY_PASSB_MODEL` (default `gemini-4-neon-high`, `RC6_AGY_PASSB_TIMEOUT` default `10m` quando `RC6_AGY_TIMEOUT` não está definido, rebaixando chunks `COLD` para `neon-medium`).

**Execution:**
```
1. Diff:    git diff $(git merge-base HEAD main)...HEAD, filtered to code files (.js/.jsx/.mjs/.cjs/.ts/.tsx);
            risk files outside those globs are listed as NOT reviewed (see "Saída e cobertura").
            Chunks are packed by import-graph cohesion (B1, rc6_graph_context.py) and capped by rank_chunks.py.
2. Context: attach, in this order:
              a. CLAUDE.md — HOIST its "Regras Críticas" section to the TOP; the per-hunk rule mapping
                 in the Extensions (step 3) depends on the reviewer seeing these rules first.
              b. RULES_INDEX.md + ANTI_PATTERNS_INDEX.md + per-chunk SELECTED MEMORIES (select-rules.mjs
                 with --related-paths / --format card) + per-chunk DETAIL files (A1/A5).
              c. DIFF vs base (annotated with RIGHT-side HEAD line numbers when RC6_DIFF_LINE_NUMS=1, B3) —
                 placed BEFORE full files so any silent tail truncation at the ~79.6K Turn-1 limit cannot
                 clip the target diff before the surrounding reference context.
              d. FULL file content (NOT just the diff hunk) + surgical EXTERNAL CALLEES (B2) + touched
                 CONTRACTS & DECISIONS (CON-NNN/ADR-NNN, B4), all bounded under RC6_CTX_TOTAL_MAX (150KB).
              <=150KB total per chunk (~58K prompt tokens + ~21.5K CLI/tool base < ~79.6K Turn-1 ceiling).
              Above that limit, `agy` truncates the tail silently; `@core` 1.3.0 flags it via `truncated=N`.
3. Prompt:  REUSE the RC5 "Pass 1 — CRITICAL Checklist" + "Verification of Claims (Anti-Rationalization)"
            + "Suppressions" verbatim, THEN append the "RC6 Reviewer Extensions" below. Enforce `RC6_LANG`
            (default `pt-BR`) on prose fields while keeping JSON keys, `file`, and `snippet` verbatim.
4. Spawn:   TIER-SCALED (see "RC6 Passes" below) — not always a single pass. Parse JSON → merge/dedupe →
            deterministic `reflect-gate.sh` (`compile`, `schema`, `comment_only`, `rule_id_warning`, `corroborated_by_tool`).
5. Publish: post inline comments on the PR via `gh api` (reuse the gemini-review.yml ingestion pipeline
            with GEMINI_BOT_LOGIN swapped). Severity tags as Gemini did (critical/high/medium/low).
```

#### RC6 — Saída e cobertura (v3.3.0 · MP-2026-10-11-RC6)

- **Leia o ARQUIVO, nunca o stdout.** O veredito vai para `--json-out=PATH` (ou `RC6_JSON_OUT`;
  default `${TMPDIR:-/tmp}/rc6-<PR|local>.json`, e o script loga o caminho). Com `2>&1`, log e
  mensagens do `--post` dividem o stream e o `json.load` quebra (dosiq 082 D1, 101 #878).
- **`coverage=full` só quando TUDO que é de risco foi revisado.** Arquivo de risco fora dos globs de
  código (`.sql` `.swift` `.kt` `.kts` `.java` `.m` `.mm` `.py` `.sh`) entra em
  `coverage.not_reviewed_by_type` e torna o veredito `partial` (dosiq 098: PR de migração SQL saía
  `full` revisando só remoções triviais). PR só com esses arquivos sai `partial` com 0 chunks — nunca
  "limpo". O autor declara no PR quem revisou o que ficou de fora.
- **Teto de chunks:** `RC6_MAX_CHUNKS` (default 8). Passou do teto, ficam os chunks de maior risco. Se
  o arquivo que mais importa caiu, **suba o teto antes de fatiar o PR** (dosiq 069 A2 / #971: teto 8 ⇒
  cobertura full).
- **Resumo executivo & alerta de testes (v3.5.0):** o JSON pode incluir `executive_summary` (`user_impact`, `product_risk`, `risk_reason`, `verdict`, `manual_qa`, priorizando o Pass B em Tier 2), renderizado no topo do comentário do PR (`--post`). Quando arquivos críticos (`core/`, `services/`, `schemas/`, `shared-data/`, `storage/`, `api/`, `server/`) mudam sem nenhum arquivo de teste no PR, o merge emite `test_coverage_alert` (0 LLM) e exibe aviso no PR.
- **Repositórios públicos — modo `receipt` *fail-closed* e relatório privado:** em repositórios `PUBLIC` (ou quando `gh api repos/:owner/:repo --jq .visibility` falhar em `RC6_POST_MODE=auto`), `ai-review.sh --post` publica no PR apenas o recibo mínimo (cabeçalho RC6, cobertura, contagens `introduced` `c/h/m/l`, zero inline, sem `total`/`pre_existing`/`selector.reason`/`manual_qa`) e grava o relatório completo em `.agent/reviews/pr-<N>.md` (*append-only* por rodada com bloco `Status`; desvia para `${TMPDIR:-/tmp}/rc6-reports/pr-<N>.md` `0700`/`0600` se `.agent` não estiver isolado). Resoluções e triagem ficam no `.md` privado — nunca copiar payloads ou memórias do vault para PR público.

#### RC6 Reviewer Extensions (append to the reused RC5 checklist)

These close the gaps found when RC6 was benchmarked against the retiring Gemini reviewer (PR #721, 2026-07).

**6. Language & Framework Footguns** — do NOT suppress these as "style"; they are correctness:
- **ASI (Automatic Semicolon Insertion) hazards:** a line beginning with `(` or `[` after a mock cast —
  e.g. `(x as jest.Mock)` / `(x as unknown as Mock)` — can silently merge with the previous statement.
  Require `jest.mocked(x)` instead.
- **Floating promises** — an un-awaited async call whose rejection is silently lost.
- **`as any` on an I/O or parse boundary** (Supabase `{ data, error }`, `JSON.parse`, network response) —
  hides the AP-216 null-destructure crash class. Flag and suggest a typed guard, not a blanket cast.
- **Missing defensive default** on a destructured prop later consumed via `.length`, index, or spread
  (e.g. `function F({ doses })` then `doses.length` → require `doses = []`).

**7. Domain Rule Conformance** — the project catalogs in the assembled context (project `CLAUDE.md`
critical-rules section + rule/AP indexes) ARE the concrete checklist. For EACH changed hunk, map it
against them and cite the rule id/name in the finding. Weight highest the classes generic review
misses because they are project contracts, not language errors:
- **Date/timezone handling rules** (e.g. a date-only string parsed as UTC midnight shifting a day in
  the user's timezone — the class RC6 once missed on a dashboard card precisely because it reviewed
  diff-only without the project's date rules in context).
- **Schema ↔ DB-constraint sync** (validation-layer enum/nullable rules must match the DB CHECK
  constraints verbatim — value, accent, case).
- **Domain value semantics and mandated call order** (units a field is denominated in; operations the
  project requires in a fixed sequence; which layer may write which table).

**8. Migration / Refactor Audit** — when the PR renames+edits (e.g. `.js → .ts`) or refactors:
- For each touched function, compare OLD vs NEW semantics. Flag ANY changed arithmetic, conditional,
  argument, or default — even one that "looks equivalent" — and state explicitly whether runtime behavior
  is preserved. (`a - b` vs `a.getTime() - b.getTime()` IS preserved; a *dropped argument* is preserved
  ONLY if the callee provably ignores it — verify by reading the callee, do not assume.)

**9. Test Quality Audit (v3.5.0)** — when production logic changes alongside tests (or without tests), flag concrete gaps that let real bugs slip past (branches críticos sem teste, mocks tautológicos que substituem a própria regra testada, assertions frouxas em cálculos críticos ou testes afrouxados para acomodar mudança de comportamento), mantendo `SCOPE DISCIPLINE` (nunca nits de estilo).

**Causation discipline (RC6's edge over a hunk-only reviewer):**
Before asserting "change X causes bug Y", OPEN and read the definition of every symbol in the changed
expression and cite the exact line proving the mechanism. If the callee ignores the changed argument, say
so and reclassify the finding as **pre-existing** (present with OR without the diff). A hunk-only reviewer
mis-attributes latent bugs to the PR and proposes fixes that don't actually work (Gemini on PR #721 did
both on DoseListItem) — RC6 must not. Every finding MUST set `"introduced"` and `"causation"`.

**Output schema (strict JSON; `executive_summary` optional):**
```json
{
  "summary": "one paragraph",
  "executive_summary": {
    "user_impact": "1-2 sentences for a product owner",
    "product_risk": "low|medium|high",
    "risk_reason": "why",
    "verdict": "approve|approve_with_qa|block",
    "manual_qa": ["concrete user-flow check"]
  },
  "findings": [{
    "file": "path", "line": 123, "severity": "critical|high|medium|low",
    "introduced": true,
    "rule": "R-NNN | AP-NNN | checklist#6 | none",
    "causation": "mechanism + the exact line/definition that proves it",
    "issue": "what is wrong", "fix": "concrete fix"
  }]
}
```

#### RC6 Passes (tier-scaled, multi-agent)

Cost is $0 (OAuth), so extra passes are cheap — scale by risk:
- **Tier 1** (small diff, no logic/migration): single pass — `agy` generalist vs CRITICAL + Extensions.
- **Tier 2 / migration / logic-preserving PR:** TWO passes, UNION the findings:
    - **Pass A** — `agy` generalist (`gemini-4-neon-medium`) vs CRITICAL checklist + Extension #6 (footguns).
    - **Pass B** — domain-rule specialist vs Extensions #7/#8/#9 (incluindo qualidade de testes com código+teste juntos e `executive_summary` global), with FULL-file context + `RC6_SPEC_FILE` opcional (ou autodetecção de `plans/specs/*/spec.md` único alterado no PR, cap `3000B`). Run on `claude -p`
      (Opus/Sonnet, stronger reasoning) for migration/architectural PRs; quando `claude` estiver indisponível
      ou `RC6_ENGINE_CLAUDE=0`, o fallback em `agy` usa `RC6_AGY_PASSB_MODEL` (`gemini-4-neon-high`, `10m`).
    - Merge + dedupe by (file, line, issue-class); keep the higher severity on collision.
- If `/cavecrew` exists locally, optionally fan Pass B into specialists (timezone, concurrency,
  test-quality) per §1493.

**No auto-fix.** Unlike RC5, RC6 **only flags** — an independent reviewer that also rewrites the code reintroduces the author-bias it exists to avoid. The coding agent applies fixes afterward (its own RC5/`check-review` cycle), then re-runs RC6 on the new diff.

**Enforcement without paying for API:** the LLM runs locally on OAuth ($0); a tiny CI job (`ai-review-gate.yml`, **no LLM**) audits that an RC6 comment exists on the PR before merge is allowed. Recovers the non-bypassable property of a CI reviewer at ~zero CI cost. The human gate (R-060) remains final.

**Fail-open:** if `agy -p` and `claude -p` are both unavailable or quota is exhausted, emit `⚠️ AI review unavailable — human review mandatory` and exit non-blocking. Never trap the push/merge permanently.

**Engine failure is retried, then REPORTED — never re-run by you (spec 003).** A transient
engine error (503 "no capacity", network) is retried by the script itself with backoff, then
tried on `RC6_AGY_MODEL_FALLBACK`, then re-queued once at the end; quota (429) and fatal errors
are not retried. You do not add a layer on top of that.
READ THE LAST STDERR LINE, then the JSON — they must say the same thing:
```
[rc6] VERDICT coverage=partial A=1/4 B=4/4 reviewers_min=1 — cobertura PARCIAL: registre no PR; …
```
- `coverage=partial` → record it in the PR (which pass, how many chunks, which class) and treat the
  uncovered part as **not independently reviewed**. It is NOT a reason to run RC6 again: RC6 runs
  once per PR, and a second run on the same commit burns quota for noise (dosiq#757).
- `truncated=<N>` (`coverage.truncated_chunks > 0`) → pelo menos N chunks atingiram o teto de ~79.6K tokens
  no Turn 1 do `agy` (vira `coverage=partial` automaticamente); reduza `RC6_CTX_TOTAL_MAX` ou divida o arquivo antes de confiar no passe.
- `selector=FAILED` (`coverage.selector.status == "failed"`) → `select-rules.mjs` falhou ou entrou em `fail-safe 056`
  (fail-open visível); registre no PR que as memórias selecionadas por diff não entraram no preâmbulo.
- `reviewers_min=1` on a tier-2 run → at least one chunk had ONE independent reviewer, not two.
  Report it as such; never summarize that run as a "clean double pass" (dosiq#835).
- The JSON carries the detail: `coverage.per_pass.<A|B>.{planned, ok, retried, model_fallback,
  truncated, failed[{chunk, class, attempts}]}`, `coverage.truncated_chunks`, `coverage.selector`,
  and `coverage.independent_reviewers.{min, max}`.
- Running RC6 in the background? The stderr line `[rc6] status: <path>` (printed right before the
  first engine call; set `RC6_STATUS_FILE` to choose the path up front) points to a JSONL
  feed (`started`/`retrying`/`model_fallback`/`deferred`/`failed`/`breaker_open`/`ok`/`done`) you can
  tail instead of waiting blind. It is progress, not the verdict — the verdict is the last line.

**State & events:**
- Update `state.json`: `"ai_review": {"engine": "agy|claude|agy+claude", "status": "clean|issues_found", "critical": N, "high": N, "introduced_critical": N, "introduced_high": N, "pr": <num>}`
- Append to `events.jsonl`: `{"event": "ai_review_complete", "engine": "...", "critical": N, "high": N, "introduced": N, "pr": <num>}`
- If a finding recurs (>2x same project) → propose AP-NNN to operator (same as RC5).

If RC6 reports Critical/High with `introduced:true` → STOP and await operator decision (do not auto-fix,
do not proceed). Findings with `introduced:false` (`pre_existing`) do NOT block THIS PR's merge, mas
exigem triagem distinta por natureza:
- **Segurança `pre_existing` em repo público:** **STOP de divulgação pública** (nunca comentar no PR nem abrir Issue pública) — seguir `references/public-repo-security-ops.md` (Cenário 2 *local-first + fast-merge* ou Cenário 3 *GitHub Security Advisory* + *Temporary Private Fork*, com redação defensiva).
- **Funcional `pre_existing`:** Critical/High exige **alerta explícito ao operador** (hotfix imediato vs follow-up); Medium/Low é **adiado por padrão** (correção no PR atual só se cumprir os 3 critérios cirúrgicos juntos: mesmo arquivo/bloco já tocado, 1–5 linhas sem risco arquitetural/perf, coberto pelos testes do PR).
- **Regra anti-buraco-negro:** todo `[!] Pre-existing` adiado exige destino rastreável na `nota:` de `.agent/reviews/pr-<N>.md` (Issue/backlog para funcional; referência privada/Advisory para segurança).

**Regra de Desempate (Refutação de Achados `CRITICAL`/`HIGH`):**
- Nenhum achado `CRITICAL` ou `HIGH` (`introduced:true`) do RC6 pode ser descartado como "falso positivo" apenas por argumento textual do agente autor.
- Toda refutação exige **prova verificável** conforme a natureza do achado:
  - *Lógica, edge case ou regressão:* teste automatizado ou comando executado mostrando o cenário exato coberto e passando (com output colado).
  - *Contrato, campo, filtro ou símbolo supostamente ausente:* citação direta `arquivo:linha` da definição real no repositório provando que já existe e está ativa no caminho de execução.
- Sem prova verificável: **corrija** o problema ou **escale explicitamente ao operador** com a dúvida em aberto — nunca feche por conta própria.

### R2 — Violation Scan
```
For each changed file:
  Check ANTI_PATTERNS_INDEX.md: does the change exhibit any AP-NNN pattern?
  Check CONTRACTS_INDEX.md: does the change modify any CON-NNN interface?
  Check DECISIONS_INDEX.md: does the change contradict any accepted ADR?
  Check RULES_INDEX.md: does the change fail to apply any relevant R-NNN?
```

### R3 — Severity Classification
```
CRITICAL: Contract violation without ADR, or change contradicts an accepted ADR
HIGH:     Anti-pattern AP-NNN triggered
MEDIUM:   Rule not followed (no incident yet, just omission)
LOW:      Style or verbosity concerns
```

### R4 — Memory Update
```
For each triggered AP-NNN:
  Acquire lock → increment trigger_count in ANTI_PATTERNS_INDEX.md → release lock
For new violations not in existing AP-NNN: propose new AP-NNN (add to index + create detail file)
For patterns done correctly: note in journal as positive signal
Append to events.jsonl: {event: "review_complete", violations: [...], compliant: [...]}
```

### R5 — Review Output & State Update
```
Produce structured review:
  CRITICAL issues (must fix before merge)
  HIGH issues (should fix)
  MEDIUM issues (consider fixing)
  Memory updates made
  Rules well-applied (positive signal)

Update state.json: session.status = "reviewed"
Write journal entry to memory/journal/YYYY-WWW.jsonl with findings summary
```

STOP. Awaiting merge decision.

### Integration with /check-review
```
/check-review  → technical code review (syntax, logic, security, style)
DEVFLOW review → memory sync: which rules were followed/violated?
                             → lifecycle update (trigger_count, incident_count)
                             → new AP-NNN proposals if new patterns found

Workflow: run /check-review first → then run DEVFLOW reviewing to sync findings with memory.
```

---

<!-- devflow-split:code:end -->

<!-- devflow-split:qr:begin -->
## Quick Reference — Do / Do Not

> Recorte **deste modo**. A tabela completa do DEVFLOW está distribuída pelas 7 skills — o núcleo (`/devflow`) guarda as linhas transversais.

| DO | DO NOT |
|----|--------|
| C1.5 T2 com zero gaps: pedir `second-opinion.sh --artifact analysis` e responder cada finding | Tratar a segunda opinião como veredito, ou chamá-la em Tier 0/1 |
| Draft ADR before breaking any contract | Break a contract without ADR |
| `git fetch origin` + sync local before creating new branch OR spawning sub-agent on shared files | Spawn from outdated branch — sub-agent will duplicate files |
| Verify canonical path with find/grep before editing | Assume file location from its name or the spec |
| Verify DEFINITION file, not just the caller | Mark a deliverable done after checking the call site |
| Read ENTIRE spec (all sections) at C1 before writing code | Skim spec and miss peripheral deliverables |
| Create TodoWrite task list immediately after C2 "go" | Start coding without a tracked task list |
| Run lint before EACH commit (not only at final C4 gate) | Accumulate commits and lint once at the end |
| Cite line number and code excerpt in each C4 DoD check | Say "I checked and it looks OK" |
| Keep the 5 artifacts mutually consistent (flag contradictions) | Let plan.md and analysis.md disagree on the same flow |
| Fix a refuted premise in the BODY of the artifact, same commit (C5/4b) | Park the correction in an appendix and leave the body proposing the wrong path |
| Annotate a refuted ceremony finding next to itself, with the date | Leave a `critical` finding asserting a mechanism the code disproved |
| Run C1.5 against THIS slice's target files, into `analysis-<slice>.md` | Inherit a `PASS` computed for another slice (or for the whole spec at Planning) |
| Ask whether the promised output is obtainable at the promised granularity | Verify every symbol exists and call the deliverable implementable |
| Audit the POs this slice OWNS in RC5 Pass 0 | Demand every PO of a sliced epic close before any slice may land |
| Log DEVFLOW friction as one line at C5/1c, with the workaround | Invent a convention the skill lacks and leave it inside your spec dir |
| Gravar `session.handoff` no C5/7b com o motivo exato de cada falha e o não-evidenciado em `not_tried` | Escrever "não funcionou" sem o porquê, ou pôr em `worked` o que não tem evidência desta sessão |
| Fill a Behavioral Failure-Modes table (NULL/0/boundary/missing-join) for every new function + a negative-path test each | Verify only that a symbol exists/matches the repo and call it robust |
| Resolver test/lint/typecheck/build no C1 e citar a fonte de cada um | Escrever `proof:` com comando chutado (`npm test` em projeto Bun/Cargo) |
| Nomear o critério de parada do C1.5 e marcar `deferred:` o que ficou por ler | Parar de ler sem dizer por quê, ou espiralar até o contexto estourar |
| Abortar citando delta líquido, erro idêntico 3× ou reclassificação de escopo | Tentar "mais uma vez" indefinidamente, ou commitar com gate vermelho |
| Declarar `evidence_class:` ao fechar e confrontá-la com o `proof:` no Pass 0 | Fechar com `static-read` um proof que prometia execução |
| Run RC5 (code review) on every Tier 1+ PR before push | Push without RC5 on Tier 2 work (safety net against regression) |
| Use check-review skill post-push if an external reviewer is configured | Skip RC5 just because an external reviewer exists (defense in depth) |
| Fechar a revisão com `No issues found` quando não há achado | Fabricar um MEDIUM para justificar a execução do RC5 |
| Dar snippet + input→desfecho + por que as guardas não pegam em todo HIGH/CRITICAL | Reportar CRITICAL que é hipótese sem a parte (c) |
| Registrar em `uncertainty:` o que ficou sem resposta no C1.5/C4 | Converter ignorância em conteúdo plausível na Evidence Table |
| Citar `arquivo:linha` lido para toda frase "X lê/escreve Y" do analysis; inventariar todos os escritores do primitivo tocado (C1.5 1f/1g) | Carregar premissa sobre código sem leitura, ou inventariar só o consumidor que a spec nomeia |
| Listar todas as entradas de uma ação multi-superfície numa matriz e citar fonte verificada (ou spike) para cada comportamento de plataforma assumido (C1.5 1h/1i, PILOTO); smoke em device roda a matriz inteira e corrige em lote (C4) | Descobrir a próxima entrada esquecida ou a próxima premissa de SO no smoke, um build por achado |
<!-- devflow-split:qr:end -->
