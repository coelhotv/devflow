#!/usr/bin/env bash
# review-cards.test.sh — Suíte offline para scripts/review-cards.mjs
# Cobre: validador unitário (4 classes), D2 lifecycle churn, CON/ADR híbrido & inativos,
# --check, --stamp-hashes, --prune, --apply-json (file & stdin), --sync (mock HTTP 127.0.0.1:0),
# e segurança (0600 + recusa de symlink).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/review-cards.mjs"

T="$(mktemp -d)"
MOCK_PID=""
cleanup() {
  if [ -n "${MOCK_PID:-}" ]; then
    kill "$MOCK_PID" 2>/dev/null || true
    wait "$MOCK_PID" 2>/dev/null || true
  fi
  rm -rf "$T"
}
trap cleanup EXIT

PASS=0
FAIL=0
ok()  { echo "  ok   $1"; PASS=$((PASS + 1)); }
bad() { echo "  FALHA  $1"; FAIL=$((FAIL + 1)); }

run_rc() {
  local out_file="$1" err_file="$2"
  shift 2
  RC=0
  node "$SCRIPT" "$@" > "$out_file" 2> "$err_file" || RC=$?
}

run_rc_stdin() {
  local stdin_file="$1" out_file="$2" err_file="$3"
  shift 3
  RC=0
  node "$SCRIPT" "$@" < "$stdin_file" > "$out_file" 2> "$err_file" || RC=$?
}

# ==============================================================================
echo "== 1) Validador unitário das 4 classes (R, AP, CON, ADR)"
# ==============================================================================
UNIT_RES="$T/unit-results.txt"
if node --input-type=module - "$SCRIPT" > "$UNIT_RES" 2> "$T/unit-err.txt" <<'JS'
import assert from 'node:assert/strict';
import { pathToFileURL } from 'node:url';

const mod = await import(pathToFileURL(process.argv[2]).href);
const {
  CARD_LIMITS,
  validateCard,
  renderCard,
  normalizeException,
} = mod;

const results = [];
function check(name, fn) {
  try {
    fn();
    results.push(`OK:${name}`);
  } catch (err) {
    results.push(`FAIL:${name}:${String(err.message).replace(/\s+/g, ' ')}`);
  }
}

function padToExactBytes(kind, baseObj, field, targetBytes, char = 'a') {
  const obj = { ...baseObj, [field]: String(baseObj[field] || '').trim() };
  const baseBytes = Buffer.byteLength(renderCard(kind, obj), 'utf8');
  const charBytes = Buffer.byteLength(char, 'utf8');
  const diff = targetBytes - baseBytes;
  assert.ok(diff >= 0, `base já excede targetBytes (${baseBytes} > ${targetBytes})`);
  const rem = diff % charBytes;
  const count = Math.floor(diff / charBytes);
  obj[field] = `${obj[field]}${'x'.repeat(rem)}${char.repeat(count)}`;
  assert.equal(Buffer.byteLength(renderCard(kind, obj), 'utf8'), targetBytes);
  return obj;
}

const rItem = {
  id: 'R-001',
  kind: 'R',
  rawMd: '---\nid: R-001\nstatus: active\n---\nSempre passe `AbortSignal.timeout` em `fetch()`.',
  body: 'Sempre passe `AbortSignal.timeout` em `fetch()`.',
  sourceText: '# R-001\n\nSempre passe `AbortSignal.timeout` em `fetch()`.',
};
const rBase = {
  id: 'R-001',
  severity: 'high',
  applies_when: 'Chamadas fetch() externas',
  invariant: 'Declarar AbortSignal.timeout em ',
  exception: '',
  violation_pattern: 'fetch(url) sem timeout',
  fix_pattern: 'Passar signal AbortSignal.timeout(ms)',
};

const apItem = {
  id: 'AP-001',
  kind: 'AP',
  rawMd: '---\nid: AP-001\nstatus: active\n---\nNão interpolar `userId` em `db.query()`.',
  body: 'Não interpolar `userId` em `db.query()`.',
  sourceText: '# AP-001\n\nNão interpolar `userId` em `db.query()`.',
};
const apBase = {
  id: 'AP-001',
  severity: 'critical',
  applies_when: 'Queries SQL com db.query()',
  invariant: 'Usar parâmetros em ',
  exception: '',
  violation_pattern: 'Interpolar userId em SQL',
  fix_pattern: 'Usar placeholder $1 em db.query()',
};

const conItem = {
  id: 'CON-001',
  kind: 'CON',
  sourceText: '=== RESUMO ===\n- **[CON-001]** `createLedgerEntry()` grava em `ledger_entries`.',
};
const conBase = {
  id: 'CON-001',
  surface: 'createLedgerEntry / ledger_entries',
  guarantees: 'Grava entrada atômica com idempotencyKey único em ',
  breaking: 'Rejeita amountCents <= 0',
};

const adrItem = {
  id: 'ADR-001',
  kind: 'ADR',
  sourceText: '=== RESUMO ===\n- **[ADR-001]** `billing_ledger` usa `amount_cents` bigint.',
};
const adrBase = {
  id: 'ADR-001',
  scope: 'billing_ledger / amount_cents',
  decided: 'Armazenar valores em inteiros amount_cents em ',
  forbidden: 'Proibido usar floats',
};

check('valid_cards_4_classes', () => {
  assert.equal(validateCard({ ...rBase, invariant: 'Declarar AbortSignal.timeout em fetch()' }, rItem).ok, true);
  assert.equal(validateCard({ ...apBase, invariant: 'Usar parâmetros em db.query()' }, apItem).ok, true);
  assert.equal(validateCard({ ...conBase, guarantees: 'Grava entrada atômica em ledger_entries' }, conItem).ok, true);
  assert.equal(validateCard({ ...adrBase, decided: 'Armazenar valores em amount_cents bigint' }, adrItem).ok, true);
});

check('utf8_exact_limits_R_AP_ADR_CON', () => {
  assert.equal(CARD_LIMITS.R, 450);
  assert.equal(CARD_LIMITS.AP, 450);
  assert.equal(CARD_LIMITS.ADR, 650);
  assert.equal(CARD_LIMITS.CON, 1200);

  const rOk = validateCard(padToExactBytes('R', rBase, 'invariant', 450), rItem);
  assert.equal(rOk.ok, true);
  assert.equal(rOk.bytes, 450);

  const rOver = validateCard(padToExactBytes('R', rBase, 'invariant', 451), rItem);
  assert.equal(rOver.ok, false);
  assert.equal(rOver.bytes, 451);
  assert.ok(rOver.errors.some((e) => e.startsWith('exceeds_max_bytes: 451B > 450B')));

  // Multi-byte UTF-8 ('é' = 1 char, 2 bytes) garantindo contagem em bytes UTF-8 e não .length
  const rUtf8Base = { ...rBase, invariant: `${rBase.invariant}x` };
  const rUtf8Obj = padToExactBytes('R', rUtf8Base, 'invariant', 451, 'é');
  assert.ok(renderCard('R', rUtf8Obj).length < 450);
  const rUtf8Over = validateCard(rUtf8Obj, rItem);
  assert.equal(rUtf8Over.ok, false);
  assert.equal(rUtf8Over.bytes, 451);
  assert.ok(rUtf8Over.errors.some((e) => e.startsWith('exceeds_max_bytes: 451B > 450B')));

  const apOver = validateCard(padToExactBytes('AP', apBase, 'invariant', 451), apItem);
  assert.equal(apOver.ok, false);
  assert.equal(apOver.bytes, 451);
  assert.ok(apOver.errors.some((e) => e.startsWith('exceeds_max_bytes: 451B > 450B')));

  const adrOk = validateCard(padToExactBytes('ADR', adrBase, 'decided', 650), adrItem);
  assert.equal(adrOk.ok, true);
  const adrOver = validateCard(padToExactBytes('ADR', adrBase, 'decided', 651), adrItem);
  assert.equal(adrOver.ok, false);
  assert.equal(adrOver.bytes, 651);
  assert.ok(adrOver.errors.some((e) => e.startsWith('exceeds_max_bytes: 651B > 650B')));

  const conOk = validateCard(padToExactBytes('CON', conBase, 'guarantees', 1200), conItem);
  assert.equal(conOk.ok, true);
  const conOver = validateCard(padToExactBytes('CON', conBase, 'guarantees', 1201), conItem);
  assert.equal(conOver.ok, false);
  assert.equal(conOver.bytes, 1201);
  assert.ok(conOver.errors.some((e) => e.startsWith('exceeds_max_bytes: 1201B > 1200B')));
});

check('truncation_dots_and_ellipsis', () => {
  const t1 = validateCard({ ...rBase, invariant: 'Declarar AbortSignal.timeout...' }, rItem);
  assert.equal(t1.ok, false);
  assert.ok(t1.errors.includes('truncated_field_invariant'));

  const t2 = validateCard({ ...conBase, guarantees: 'Grava entrada em ledger_entries…' }, conItem);
  assert.equal(t2.ok, false);
  assert.ok(t2.errors.includes('truncated_field_guarantees'));
});

check('id_mismatch_fails', () => {
  const r = validateCard({ ...rBase, id: 'R-999', invariant: 'Declarar AbortSignal.timeout sempre' }, rItem);
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.startsWith('id_mismatch:')));

  const adr = validateCard({ ...adrBase, id: 'ADR-999', decided: 'Armazenar valores em amount_cents' }, adrItem);
  assert.equal(adr.ok, false);
  assert.ok(adr.errors.some((e) => e.startsWith('id_mismatch:')));
});

check('invalid_severity_fails', () => {
  const r = validateCard({ ...rBase, severity: 'low', invariant: 'Declarar AbortSignal.timeout sempre' }, rItem);
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.startsWith('invalid_severity:')));

  const ap = validateCard({ ...apBase, severity: 'blocker', invariant: 'Usar parâmetros em db.query()' }, apItem);
  assert.equal(ap.ok, false);
  assert.ok(ap.errors.some((e) => e.startsWith('invalid_severity:')));
});

check('missing_source_symbols_fails', () => {
  const r = validateCard({
    id: 'R-001',
    severity: 'high',
    applies_when: 'Chamadas HTTP externas',
    invariant: 'Declarar tempo limite explícito nas requisições',
    exception: '',
    violation_pattern: 'Chamada sem limite de tempo',
    fix_pattern: 'Adicionar sinal de cancelamento',
  }, rItem);
  assert.equal(r.ok, false);
  assert.ok(r.errors.some((e) => e.startsWith('missing_source_symbols:')));
});

check('normalizeException_cleans_empties_and_duplicate_exc', () => {
  for (const empty of ['none', 'n/a', 'N/A', 'nenhuma', 'sem exceção', 'sem excecao', '']) {
    assert.equal(normalizeException(empty), '');
  }
  assert.equal(normalizeException('(exc: apenas healthcheck)'), 'apenas healthcheck');
  assert.equal(normalizeException('exc: apenas healthcheck'), 'apenas healthcheck');

  const card = validateCard({
    ...rBase,
    invariant: 'Declarar AbortSignal.timeout (exc: velho)',
    exception: '(exc: apenas healthcheck)',
  }, rItem);
  assert.equal(card.ok, true);
  assert.equal(card.normalized.exception, 'apenas healthcheck');
  assert.ok(card.rendered.includes('(exc: apenas healthcheck)'));
  assert.equal(card.rendered.includes('(exc: (exc:'), false);
});

for (const line of results) console.log(line);
JS
then
  while IFS= read -r line; do
    case "$line" in
      OK:*)   ok "unit/${line#OK:}" ;;
      FAIL:*) bad "unit/${line#FAIL:}" ;;
    esac
  done < "$UNIT_RES"
else
  bad "unit/runner falhou: $(cat "$T/unit-err.txt")"
fi

# ==============================================================================
echo "== 2) Isolamento de churn de lifecycle (D2)"
# ==============================================================================
MEM_D2="$T/mem-d2"
mkdir -p "$MEM_D2/rules"
cat > "$MEM_D2/rules/R-001.md" <<'MD'
---
id: R-001
title: Timeout obrigatório em HTTP
status: active
incident_count: 1
last_referenced: 2026-01-01
---
Toda chamada `fetch()` deve usar `AbortSignal.timeout`.
MD

cat > "$T/d2-batch.json" <<'JSON'
[
  {
    "id": "R-001",
    "severity": "high",
    "applies_when": "Chamadas fetch()",
    "invariant": "Passar AbortSignal.timeout em toda chamada fetch()",
    "exception": "",
    "violation_pattern": "fetch(url) sem AbortSignal.timeout()",
    "fix_pattern": "Usar signal: AbortSignal.timeout(ms)"
  }
]
JSON

run_rc "$T/d2-apply.out" "$T/d2-apply.err" --root "$MEM_D2" --apply-json "$T/d2-batch.json"
[ "$RC" -eq 0 ] && ok "D2 setup --apply-json exit 0" || bad "D2 setup --apply-json exit $RC"

# Alterar incident_count e last_referenced NÃO gera stale
cat > "$MEM_D2/rules/R-001.md" <<'MD'
---
id: R-001
title: Timeout obrigatório em HTTP
status: active
incident_count: 99
last_referenced: 2026-12-27
---
Toda chamada `fetch()` deve usar `AbortSignal.timeout`.
MD

run_rc "$T/d2-chk1.out" "$T/d2-chk1.err" --root "$MEM_D2" --check --json
if [ "$RC" -eq 0 ] && node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(!d.ok || d.stale.length!==0) process.exit(1);' "$T/d2-chk1.out"; then
  ok "D2 churn de incident_count/last_referenced não gera stale (exit 0)"
else
  bad "D2 churn de frontmatter gerou erro/stale (exit $RC)"
fi

# Alterar corpo .md gera stale
cat > "$MEM_D2/rules/R-001.md" <<'MD'
---
id: R-001
title: Timeout obrigatório em HTTP
status: active
incident_count: 99
last_referenced: 2026-12-27
---
Toda chamada `fetch()` deve usar `AbortSignal.timeout` com limite <= 5000ms.
MD

run_rc "$T/d2-chk2.out" "$T/d2-chk2.err" --root "$MEM_D2" --check --json
if [ "$RC" -eq 1 ] && node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(d.ok || !d.stale.includes("R-001")) process.exit(1);' "$T/d2-chk2.out"; then
  ok "D2 alteração no corpo .md gera stale (exit 1)"
else
  bad "D2 alteração no corpo .md não detectada (exit $RC)"
fi

# ==============================================================================
echo "== 3) CON/ADR híbrido & inativos (incl. ADR-053 parcialmente superado)"
# ==============================================================================
MEM_HYB="$T/mem-hyb"
mkdir -p "$MEM_HYB/contracts/nested" "$MEM_HYB/decisions/sub"

cat > "$MEM_HYB/CONTRACTS_INDEX.md" <<'MD'
- **[CON-001]** *(accepted)* Contrato linkado -> [detalhes](contracts/nested/custom-con-001.md) usando `linkedConFn()`
- **[CON-049]** *(accepted)* Contrato fallback sem link explícito usando `fallbackCon049()`
- **[CON-050]** *(accepted)* Contrato index-only sem arquivo no disco usando `indexOnlyCon050()`
- **[CON-091]** *(retired)* Contrato aposentado `retiredCon()`
- **[CON-092]** *(retirado)* Contrato retirado `retiradoCon()`
- **[CON-093]** *(superseded)* Contrato substituído `supersededCon()`
- **[CON-094]** ⚰️ Contrato cemitério `graveCon()`
MD

cat > "$MEM_HYB/contracts/nested/custom-con-001.md" <<'MD'
---
status: accepted
---
Detalhe do contrato `linkedConFn()` com símbolo `linkedDetailSym`.
MD

cat > "$MEM_HYB/contracts/CON-049.md" <<'MD'
---
status: accepted
---
Detalhe por fallback ID `fallbackCon049()` e `con049DetailSym`.
MD

cat > "$MEM_HYB/DECISIONS_INDEX.md" <<'MD'
- **[ADR-053]** *(parcialmente superado)* Decisão parcial mantida ativa usando `partialAdr053()`
- **[ADR-133]** *(accepted)* Decisão fallback sem link usando `fallbackAdr133()`
- **[ADR-134]** *(accepted)* Decisão index-only sem arquivo usando `indexOnlyAdr134()`
- **[ADR-199]** *(retired)* Decisão aposentada `retiredAdr()`
MD

cat > "$MEM_HYB/decisions/sub/ADR-133.md" <<'MD'
---
status: accepted
---
Detalhe por fallback ID `fallbackAdr133()` e `adr133DetailSym`.
MD

if node --input-type=module - "$SCRIPT" "$MEM_HYB" <<'JS'
import assert from 'node:assert/strict';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const { scanMemory } = await import(pathToFileURL(process.argv[2]).href);
const memRoot = process.argv[3];
const scan = scanMemory(memRoot);

const expectedActive = ['CON-001', 'CON-049', 'CON-050', 'ADR-053', 'ADR-133', 'ADR-134'].sort();
assert.deepEqual([...scan.active.keys()].sort(), expectedActive);

for (const dead of ['CON-091', 'CON-092', 'CON-093', 'CON-094', 'ADR-199']) {
  assert.equal(scan.active.has(dead), false, `${dead} não deve estar ativo`);
  assert.equal(scan.inactive.has(dead), true, `${dead} deve estar em inactive`);
}

// ADR-053 parcialmente superado mantido ativo
assert.equal(scan.active.has('ADR-053'), true);
assert.equal(scan.inactive.has('ADR-053'), false);

// Resolução por link relativo
assert.equal(scan.active.get('CON-001').filePath, path.resolve(memRoot, 'contracts/nested/custom-con-001.md'));
assert.ok(scan.active.get('CON-001').sourceText.includes('linkedDetailSym'));

// Fallback por ID sem link na linha (CON-049 / ADR-133)
assert.equal(scan.active.get('CON-049').filePath, path.resolve(memRoot, 'contracts/CON-049.md'));
assert.ok(scan.active.get('CON-049').sourceText.includes('con049DetailSym'));
assert.equal(scan.active.get('ADR-133').filePath, path.resolve(memRoot, 'decisions/sub/ADR-133.md'));
assert.ok(scan.active.get('ADR-133').sourceText.includes('adr133DetailSym'));

// Index-only sem .md
assert.equal(scan.active.get('CON-050').filePath, null);
assert.equal(scan.active.get('ADR-134').filePath, null);
JS
then
  ok "híbrido CON/ADR: link relativo, fallback CON-049/ADR-133, index-only, inativos e ADR-053 ativo"
else
  bad "híbrido CON/ADR falhou na inspeção de scanMemory"
fi

cat > "$T/hyb-batch.json" <<'JSON'
[
  {
    "id": "CON-001",
    "surface": "linkedConFn / linkedDetailSym",
    "guarantees": "Executa linkedConFn com linkedDetailSym validado",
    "breaking": "Proibido omitir linkedDetailSym"
  },
  {
    "id": "CON-049",
    "surface": "fallbackCon049 / con049DetailSym",
    "guarantees": "Garante contrato fallbackCon049 com con049DetailSym",
    "breaking": "Proibido chamar sem con049DetailSym"
  },
  {
    "id": "CON-050",
    "surface": "indexOnlyCon050",
    "guarantees": "Garante indexOnlyCon050 apenas via índice",
    "breaking": "Proibido violar indexOnlyCon050"
  },
  {
    "id": "ADR-053",
    "scope": "partialAdr053",
    "decided": "Mantém partialAdr053 ativo apesar de parcialmente superado",
    "forbidden": "Proibido remover partialAdr053 sem substituto"
  },
  {
    "id": "ADR-133",
    "scope": "fallbackAdr133 / adr133DetailSym",
    "decided": "Usa fallbackAdr133 com adr133DetailSym registrado",
    "forbidden": "Proibido ignorar adr133DetailSym"
  },
  {
    "id": "ADR-134",
    "scope": "indexOnlyAdr134",
    "decided": "Usa indexOnlyAdr134 sem arquivo detalhado",
    "forbidden": "Proibido contornar indexOnlyAdr134"
  }
]
JSON

run_rc "$T/hyb-apply.out" "$T/hyb-apply.err" --root "$MEM_HYB" --apply-json "$T/hyb-batch.json"
[ "$RC" -eq 0 ] && ok "híbrido --apply-json inicial exit 0" || bad "híbrido --apply-json inicial exit $RC"

run_rc "$T/hyb-chk0.out" "$T/hyb-chk0.err" --root "$MEM_HYB" --check --json
[ "$RC" -eq 0 ] && ok "híbrido --check limpo exit 0" || bad "híbrido --check limpo exit $RC"

# Alteração na linha do índice gera stale
cp "$MEM_HYB/CONTRACTS_INDEX.md" "$T/CONTRACTS_INDEX.bak"
node -e '
const fs = require("fs");
const p = process.argv[1];
fs.writeFileSync(p, fs.readFileSync(p, "utf8").replace("Contrato linkado", "Contrato linkado v2"));
' "$MEM_HYB/CONTRACTS_INDEX.md"

run_rc "$T/hyb-chk1.out" "$T/hyb-chk1.err" --root "$MEM_HYB" --check --json
if [ "$RC" -eq 1 ] && node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(!d.stale.includes("CON-001")) process.exit(1);' "$T/hyb-chk1.out"; then
  ok "híbrido alteração na linha do índice gera stale (CON-001)"
else
  bad "híbrido alteração na linha do índice não gerou stale (exit $RC)"
fi

# Restaura índice e altera apenas o .md
cp "$T/CONTRACTS_INDEX.bak" "$MEM_HYB/CONTRACTS_INDEX.md"
cat >> "$MEM_HYB/contracts/nested/custom-con-001.md" <<'MD'
Emenda nova no `.md`.
MD
cat >> "$MEM_HYB/decisions/sub/ADR-133.md" <<'MD'
Emenda nova no `.md` do ADR-133.
MD

run_rc "$T/hyb-chk2.out" "$T/hyb-chk2.err" --root "$MEM_HYB" --check --json
if [ "$RC" -eq 1 ] && node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(!d.stale.includes("CON-001") || !d.stale.includes("ADR-133")) process.exit(1);' "$T/hyb-chk2.out"; then
  ok "híbrido alteração apenas no .md gera stale (CON-001 e ADR-133)"
else
  bad "híbrido alteração apenas no .md não gerou stale esperado (exit $RC)"
fi

# ==============================================================================
echo "== 4) --check: missing, stale, orphan, unhashed e limpo"
# ==============================================================================
MEM_CHK="$T/mem-chk"
mkdir -p "$MEM_CHK/rules" "$MEM_CHK/anti-patterns"
cat > "$MEM_CHK/rules/R-001.md" <<'MD'
---
status: active
---
Sempre validar `schemaInput` antes de gravar.
MD
cat > "$MEM_CHK/anti-patterns/AP-001.md" <<'MD'
---
status: active
---
Nunca ignorar `errCode` em chamadas RPC.
MD

cat > "$T/chk-r1.json" <<'JSON'
[
  {
    "id": "R-001",
    "severity": "high",
    "applies_when": "Antes de gravar dados",
    "invariant": "Validar schemaInput antes de persistir",
    "exception": "",
    "violation_pattern": "Persistir payload sem validar schemaInput",
    "fix_pattern": "Chamar validador de schemaInput"
  }
]
JSON

# missing (AP-001 sem card)
run_rc "$T/chk-a1.out" "$T/chk-a1.err" --root "$MEM_CHK" --apply-json "$T/chk-r1.json"
run_rc "$T/chk-m.out" "$T/chk-m.err" --root "$MEM_CHK" --check --json
if [ "$RC" -eq 1 ] && node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(!d.missing.includes("AP-001")) process.exit(1);' "$T/chk-m.out"; then
  ok "--check exit 1 para missing"
else
  bad "--check missing falhou (exit $RC)"
fi

# adiciona AP-001 => limpo exit 0
cat > "$T/chk-ap1.json" <<'JSON'
[
  {
    "id": "AP-001",
    "severity": "critical",
    "applies_when": "Chamadas RPC",
    "invariant": "Tratar errCode em todas as chamadas RPC",
    "exception": "",
    "violation_pattern": "Ignorar errCode de retorno",
    "fix_pattern": "Verificar errCode explicitamente"
  }
]
JSON
run_rc "$T/chk-a2.out" "$T/chk-a2.err" --root "$MEM_CHK" --apply-json "$T/chk-ap1.json"
run_rc "$T/chk-ok.out" "$T/chk-ok.err" --root "$MEM_CHK" --check
[ "$RC" -eq 0 ] && ok "--check limpo exit 0" || bad "--check limpo exit $RC"

# stale
printf '\nNova exigência `extraFlag`.\n' >> "$MEM_CHK/rules/R-001.md"
run_rc "$T/chk-s.out" "$T/chk-s.err" --root "$MEM_CHK" --check --json
if [ "$RC" -eq 1 ] && node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(!d.stale.includes("R-001")) process.exit(1);' "$T/chk-s.out"; then
  ok "--check exit 1 para stale"
else
  bad "--check stale falhou (exit $RC)"
fi

# corrige stale e injeta orphan
cat > "$T/chk-r1b.json" <<'JSON'
[
  {
    "id": "R-001",
    "severity": "high",
    "applies_when": "Antes de gravar dados",
    "invariant": "Validar schemaInput e extraFlag antes de persistir",
    "exception": "",
    "violation_pattern": "Persistir sem validar schemaInput",
    "fix_pattern": "Validar schemaInput e extraFlag"
  }
]
JSON
run_rc "$T/chk-a3.out" "$T/chk-a3.err" --root "$MEM_CHK" --apply-json "$T/chk-r1b.json"
node -e '
const fs = require("fs");
const p = process.argv[1];
const j = JSON.parse(fs.readFileSync(p, "utf8"));
j.cards["R-888"] = "R-888 | medium | when: x | inv: y | bad: z -> fix: w";
fs.writeFileSync(p, JSON.stringify(j, null, 2));
' "$MEM_CHK/review_cards.json"

run_rc "$T/chk-o.out" "$T/chk-o.err" --root "$MEM_CHK" --check --json
if [ "$RC" -eq 1 ] && node -e 'const d=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8")); if(!d.orphan.includes("R-888")) process.exit(1);' "$T/chk-o.out"; then
  ok "--check exit 1 para orphan"
else
  bad "--check orphan falhou (exit $RC)"
fi

# remove orphan e apaga source_hashes["AP-001"] => unhashed avisa sem quebrar exit 0
node -e '
const fs = require("fs");
const p = process.argv[1];
const j = JSON.parse(fs.readFileSync(p, "utf8"));
delete j.cards["R-888"];
delete j.source_hashes["AP-001"];
fs.writeFileSync(p, JSON.stringify(j, null, 2));
' "$MEM_CHK/review_cards.json"

run_rc "$T/chk-u.out" "$T/chk-u.err" --root "$MEM_CHK" --check
if [ "$RC" -eq 0 ] && grep -q 'unhashed=1' "$T/chk-u.out" && grep -q -- '--stamp-hashes' "$T/chk-u.out"; then
  ok "--check unhashed emite aviso e mantém exit 0"
else
  bad "--check unhashed falhou (exit $RC)"
fi

# ==============================================================================
echo "== 5) --stamp-hashes sem alterar cards e sem chamar Ollama"
# ==============================================================================
MEM_STAMP="$T/mem-stamp"
mkdir -p "$MEM_STAMP/rules"
cat > "$MEM_STAMP/rules/R-001.md" <<'MD'
---
status: active
---
Garantir `idempotencyKey` em mutações.
MD

STAMP_TEXT="R-001 | high | when: mutações | inv: texto custom preservado idempotencyKey | bad: omitir -> fix: enviar"
node -e '
const fs = require("fs");
const p = process.argv[1];
const txt = process.argv[2];
fs.writeFileSync(p, JSON.stringify({
  version: 1,
  model: "legacy",
  prompt_version: "v1",
  cards: { "R-001": txt },
  source_hashes: {}
}, null, 2));
' "$MEM_STAMP/review_cards.json" "$STAMP_TEXT"

# Porta 1 / fechada garante que qualquer tentativa de rede falharia se houvesse chamada Ollama
run_rc "$T/stamp.out" "$T/stamp.err" --root "$MEM_STAMP" --stamp-hashes --ollama-url "http://127.0.0.1:1"
if [ "$RC" -eq 0 ] && node -e '
const fs = require("fs");
const j = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
if (j.cards["R-001"] !== process.argv[2]) process.exit(1);
if (!j.source_hashes["R-001"] || j.source_hashes["R-001"].length !== 64) process.exit(2);
' "$MEM_STAMP/review_cards.json" "$STAMP_TEXT"; then
  ok "--stamp-hashes carimba source_hashes preservando texto de cards sem Ollama"
else
  bad "--stamp-hashes falhou (exit $RC)"
fi

run_rc "$T/stamp-chk.out" "$T/stamp-chk.err" --root "$MEM_STAMP" --check
[ "$RC" -eq 0 ] && ok "--stamp-hashes zera drift no --check" || bad "--check após --stamp-hashes exit $RC"

# ==============================================================================
echo "== 6) --prune respeita --classes e remove órfãos/inativos"
# ==============================================================================
MEM_PRUNE="$T/mem-prune"
mkdir -p "$MEM_PRUNE/rules"
cat > "$MEM_PRUNE/rules/R-001.md" <<'MD'
---
status: active
---
Usar `activeRuleFn()`.
MD
cat > "$MEM_PRUNE/rules/R-002.md" <<'MD'
---
status: retired
---
Regra aposentada `retiredRuleFn()`.
MD
cat > "$MEM_PRUNE/CONTRACTS_INDEX.md" <<'MD'
- **[CON-001]** *(accepted)* Contrato ativo `activeConFn()`
- **[CON-099]** *(retired)* Contrato aposentado `retiredConFn()`
MD

node -e '
const fs = require("fs");
fs.writeFileSync(process.argv[1], JSON.stringify({
  version: 1,
  model: "test",
  cards: {
    "R-001": "R-001 | high | when: x | inv: activeRuleFn | bad: a -> fix: b",
    "R-002": "R-002 | high | when: x | inv: retiredRuleFn | bad: a -> fix: b",
    "R-999": "R-999 | medium | when: x | inv: orphan | bad: a -> fix: b",
    "CON-001": "CON-001 | contract | surface: activeConFn | guarantees: activeConFn ok | breaking: none",
    "CON-099": "CON-099 | contract | surface: retiredConFn | guarantees: old | breaking: none",
    "CON-888": "CON-888 | contract | surface: orphan | guarantees: orphan con | breaking: none"
  },
  source_hashes: {
    "R-001": "h1", "R-002": "h2", "R-999": "h3",
    "CON-001": "c1", "CON-099": "c2", "CON-888": "c3"
  }
}, null, 2));
' "$MEM_PRUNE/review_cards.json"

run_rc "$T/prune-con.out" "$T/prune-con.err" --root "$MEM_PRUNE" --prune --classes con --json
if [ "$RC" -eq 0 ] && node -e '
const j = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
const c = j.cards, h = j.source_hashes;
if ("CON-099" in c || "CON-888" in c || "CON-099" in h || "CON-888" in h) process.exit(1);
for (const k of ["CON-001", "R-001", "R-002", "R-999"]) {
  if (!(k in c) || !(k in h)) process.exit(2);
}
' "$MEM_PRUNE/review_cards.json"; then
  ok "--prune --classes con remove apenas órfãos/inativos de CON"
else
  bad "--prune --classes con falhou (exit $RC)"
fi

run_rc "$T/prune-all.out" "$T/prune-all.err" --root "$MEM_PRUNE" --prune --json
if [ "$RC" -eq 0 ] && node -e '
const j = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"));
if (Object.keys(j.cards).sort().join(",") !== "CON-001,R-001") process.exit(1);
if (Object.keys(j.source_hashes).sort().join(",") !== "CON-001,R-001") process.exit(2);
' "$MEM_PRUNE/review_cards.json"; then
  ok "--prune global remove R-002 (inativo) e R-999 (órfão) preservando ativos"
else
  bad "--prune global falhou (exit $RC)"
fi

# ==============================================================================
echo "== 7) --apply-json (arquivo e stdin -) e atomicidade fail-closed"
# ==============================================================================
MEM_APP="$T/mem-apply"
mkdir -p "$MEM_APP/rules" "$MEM_APP/anti-patterns"
cat > "$MEM_APP/rules/R-001.md" <<'MD'
---
status: active
---
Usar `useRuleAlpha()`.
MD
cat > "$MEM_APP/anti-patterns/AP-001.md" <<'MD'
---
status: active
---
Evitar `badPatternBeta()`.
MD
cat > "$MEM_APP/CONTRACTS_INDEX.md" <<'MD'
- **[CON-001]** *(accepted)* Contrato `contractGamma()`
MD
cat > "$MEM_APP/DECISIONS_INDEX.md" <<'MD'
- **[ADR-001]** *(accepted)* Decisão `decisionDelta()`
MD

cat > "$T/app-file.json" <<'JSON'
[
  {
    "id": "R-001",
    "severity": "high",
    "applies_when": "Uso de useRuleAlpha()",
    "invariant": "Chamar useRuleAlpha() com contexto válido",
    "exception": "",
    "violation_pattern": "Omitir contexto em useRuleAlpha()",
    "fix_pattern": "Passar ctx para useRuleAlpha(ctx)"
  },
  {
    "id": "AP-001",
    "severity": "critical",
    "applies_when": "Chamadas badPatternBeta()",
    "invariant": "Nunca invocar badPatternBeta() em handlers",
    "exception": "",
    "violation_pattern": "Uso direto de badPatternBeta()",
    "fix_pattern": "Substituir por safeBeta()"
  }
]
JSON

cat > "$T/app-stdin.json" <<'JSON'
{
  "cards": [
    {
      "id": "CON-001",
      "surface": "contractGamma()",
      "guarantees": "Garante retorno determinístico em contractGamma()",
      "breaking": "Proibido alterar assinatura de contractGamma()"
    },
    {
      "id": "ADR-001",
      "scope": "decisionDelta()",
      "decided": "Adota decisionDelta() para persistência assíncrona",
      "forbidden": "Proibido escrita síncrona fora de decisionDelta()"
    }
  ]
}
JSON

run_rc "$T/app1.out" "$T/app1.err" --root "$MEM_APP" --apply-json "$T/app-file.json"
[ "$RC" -eq 0 ] && ok "--apply-json via arquivo (R+AP) exit 0" || bad "--apply-json via arquivo exit $RC"

run_rc_stdin "$T/app-stdin.json" "$T/app2.out" "$T/app2.err" --root "$MEM_APP" --apply-json -
[ "$RC" -eq 0 ] && ok "--apply-json via stdin '-' (CON+ADR) exit 0" || bad "--apply-json via stdin '-' exit $RC"

if node -e '
const fs = require("fs");
const j = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
if (j.version !== 1 || typeof j.updated_at !== "string" || !j.prompt_version) process.exit(1);
if (Object.keys(j.cards).sort().join(",") !== "ADR-001,AP-001,CON-001,R-001") process.exit(2);
if (Object.keys(j.source_hashes).sort().join(",") !== "ADR-001,AP-001,CON-001,R-001") process.exit(3);
' "$MEM_APP/review_cards.json"; then
  ok "--apply-json grava formato canônico e source_hashes das 4 classes"
else
  bad "--apply-json formato canônico inválido"
fi

BEFORE_SHA="$(node -e 'const c=require("crypto"),f=require("fs"); console.log(c.createHash("sha256").update(f.readFileSync(process.argv[1])).digest("hex"));' "$MEM_APP/review_cards.json")"

cat > "$T/app-bad.json" <<'JSON'
[
  {
    "id": "R-001",
    "severity": "medium",
    "applies_when": "Uso de useRuleAlpha()",
    "invariant": "Texto atualizado que NÃO pode ser gravado com useRuleAlpha()",
    "exception": "",
    "violation_pattern": "Omitir contexto",
    "fix_pattern": "Passar ctx"
  },
  {
    "id": "AP-001",
    "severity": "invalid_sev",
    "applies_when": "Chamadas badPatternBeta()",
    "invariant": "Nunca invocar badPatternBeta()...",
    "exception": "",
    "violation_pattern": "Uso direto",
    "fix_pattern": "Substituir"
  }
]
JSON

run_rc "$T/app-bad.out" "$T/app-bad.err" --root "$MEM_APP" --apply-json "$T/app-bad.json"
AFTER_SHA="$(node -e 'const c=require("crypto"),f=require("fs"); console.log(c.createHash("sha256").update(f.readFileSync(process.argv[1])).digest("hex"));' "$MEM_APP/review_cards.json")"
if [ "$RC" -eq 1 ] && [ "$BEFORE_SHA" = "$AFTER_SHA" ]; then
  ok "--apply-json com 1 item inválido rejeita (exit 1) e NÃO muta review_cards.json"
else
  bad "--apply-json fail-closed falhou (RC=$RC, before=$BEFORE_SHA, after=$AFTER_SHA)"
fi

# ==============================================================================
echo "== 8) --sync com mock HTTP local Node (127.0.0.1:0) e exit 3 offline"
# ==============================================================================
MEM_SYNC="$T/mem-sync"
mkdir -p "$MEM_SYNC/rules"
cat > "$MEM_SYNC/rules/R-001.md" <<'MD'
---
status: active
---
Toda rota deve chamar `requireAuthSession()`.
MD
cat > "$MEM_SYNC/CONTRACTS_INDEX.md" <<'MD'
- **[CON-001]** *(accepted)* Contrato `syncContractOp()`
MD
cat > "$MEM_SYNC/DECISIONS_INDEX.md" <<'MD'
- **[ADR-001]** *(accepted)* Decisão `syncDecisionOp()`
MD

# 8a) Porta fechada -> exit 3 com mensagem acionável listando pendentes
CLOSED_URL="$(node -e '
const http = require("http");
const s = http.createServer();
s.listen(0, "127.0.0.1", () => {
  const { port } = s.address();
  s.close(() => console.log(`http://127.0.0.1:${port}`));
});
')"

run_rc "$T/sync-off.out" "$T/sync-off.err" --root "$MEM_SYNC" --sync --ollama-url "$CLOSED_URL"
if [ "$RC" -eq 3 ] \
  && grep -q 'Ollama offline' "$T/sync-off.err" \
  && grep -q 'R-001' "$T/sync-off.err" \
  && grep -q 'CON-001' "$T/sync-off.err" \
  && grep -q 'ADR-001' "$T/sync-off.err" \
  && grep -q -- '--apply-json' "$T/sync-off.err"; then
  ok "--sync com porta fechada retorna exit 3 com mensagem acionável listando pendentes"
else
  bad "--sync offline falhou (RC=$RC, err=$(cat "$T/sync-off.err"))"
fi

# 8b) Mock HTTP local Node em 127.0.0.1:0
MOCK_LOG="$T/mock-chat.jsonl"
MOCK_URL_FILE="$T/mock-url.txt"
cat > "$T/mock-ollama.mjs" <<'JS'
import http from 'node:http';
import fs from 'node:fs';

const logPath = process.argv[2];
const urlPath = process.argv[3];
const counts = new Map();

const server = http.createServer((req, res) => {
  if (req.method === 'GET' && req.url === '/api/tags') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ models: [{ name: 'gemma4:12b-mlx' }] }));
    return;
  }
  if (req.method === 'POST' && req.url === '/api/chat') {
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; });
    req.on('end', () => {
      const payload = JSON.parse(raw);
      fs.appendFileSync(logPath, `${JSON.stringify(payload)}\n`);

      const userMsgs = (payload.messages || []).filter((m) => m.role === 'user');
      const firstUser = userMsgs[0]?.content || '';
      const idMatch = /^ID alvo:\s*(\S+)/m.exec(firstUser);
      const id = idMatch ? idMatch[1] : 'UNKNOWN';
      const attempt = (counts.get(id) || 0) + 1;
      counts.set(id, attempt);

      let card;
      if (id === 'R-001' && attempt === 1) {
        // Excesso proposital (> 450 B) para testar retry automático no Pass-2
        card = {
          id: 'R-001',
          severity: 'critical',
          applies_when: 'Todas as rotas HTTP autenticadas',
          invariant: `Exigir requireAuthSession() sempre ${'x'.repeat(380)}`,
          exception: '',
          violation_pattern: 'Handler sem requireAuthSession()',
          fix_pattern: 'Adicionar requireAuthSession()',
        };
      } else if (id === 'R-001') {
        card = {
          id: 'R-001',
          severity: 'critical',
          applies_when: 'Rotas HTTP protegidas',
          invariant: 'Exigir requireAuthSession() antes do handler',
          exception: '',
          violation_pattern: 'Rota sem requireAuthSession()',
          fix_pattern: 'Chamar requireAuthSession()',
        };
      } else if (id === 'CON-001') {
        card = {
          id: 'CON-001',
          surface: 'syncContractOp()',
          guarantees: 'Garante execução idempotente de syncContractOp()',
          breaking: 'Proibido omitir token em syncContractOp()',
        };
      } else if (id === 'ADR-001') {
        card = {
          id: 'ADR-001',
          scope: 'syncDecisionOp()',
          decided: 'Padroniza syncDecisionOp() como única via de escrita',
          forbidden: 'Proibido gravar fora de syncDecisionOp()',
        };
      } else {
        card = { id };
      }

      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ message: { content: JSON.stringify(card) } }));
    });
    return;
  }
  res.writeHead(404);
  res.end();
});

server.listen(0, '127.0.0.1', () => {
  const { port } = server.address();
  fs.writeFileSync(`${urlPath}.tmp`, `http://127.0.0.1:${port}`);
  fs.renameSync(`${urlPath}.tmp`, urlPath);
});
JS

node "$T/mock-ollama.mjs" "$MOCK_LOG" "$MOCK_URL_FILE" &
MOCK_PID=$!

for _ in $(seq 1 50); do
  [ -s "$MOCK_URL_FILE" ] && break
  sleep 0.1
done

if [ ! -s "$MOCK_URL_FILE" ]; then
  bad "mock HTTP local não iniciou em 127.0.0.1:0"
else
  MOCK_URL="$(cat "$MOCK_URL_FILE")"

  # --classes con restringe --sync apenas a CON
  : > "$MOCK_LOG"
  run_rc "$T/sync-con.out" "$T/sync-con.err" --root "$MEM_SYNC" --sync --classes con --ollama-url "$MOCK_URL" --json
  if [ "$RC" -eq 0 ] && node -e '
const fs = require("fs");
const lines = fs.readFileSync(process.argv[1], "utf8").trim().split("\n").map((l) => JSON.parse(l));
if (lines.length !== 1) process.exit(1);
const p = lines[0];
if (p.think !== false || p.stream !== false) process.exit(2);
if (p.options?.num_ctx !== 16384) process.exit(3);
if (p.format?.type !== "object") process.exit(4);
const j = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (!j.cards["CON-001"] || "R-001" in j.cards || "ADR-001" in j.cards) process.exit(5);
' "$MOCK_LOG" "$MEM_SYNC/review_cards.json"; then
    ok "--sync --classes con valida payload (think:false, stream:false, num_ctx:16384, schema object) e restringe a CON"
  else
    bad "--sync --classes con falhou (RC=$RC)"
  fi

  # --check --classes con passa mesmo com R-001 e ADR-001 pendentes
  run_rc "$T/chk-con.out" "$T/chk-con.err" --root "$MEM_SYNC" --check --classes con
  [ "$RC" -eq 0 ] && ok "--check --classes con ignora R/ADR pendentes (exit 0)" || bad "--check --classes con exit $RC"

  # --sync completo: ADR-001 Pass-1 OK + R-001 Pass-1 excesso de bytes -> retry automático Pass-2 OK
  : > "$MOCK_LOG"
  run_rc "$T/sync-all.out" "$T/sync-all.err" --root "$MEM_SYNC" --sync --ollama-url "$MOCK_URL" --json
  if [ "$RC" -eq 0 ] && node -e '
const fs = require("fs");
const lines = fs.readFileSync(process.argv[1], "utf8").trim().split("\n").map((l) => JSON.parse(l));
// Esperado: ADR-001 (1 req) + R-001 (2 reqs por retry de excesso de bytes) = 3 reqs
if (lines.length !== 3) process.exit(1);
for (const p of lines) {
  if (p.think !== false || p.stream !== false || p.options?.num_ctx !== 16384 || p.format?.type !== "object") process.exit(2);
}
const rReqs = lines.filter((p) => /^ID alvo:\s*R-001\b/m.test(p.messages?.[1]?.content || ""));
if (rReqs.length !== 2) process.exit(3);
const retryMsgs = rReqs[1].messages;
if (retryMsgs.length !== 4 || retryMsgs[2].role !== "assistant" || retryMsgs[3].role !== "user") process.exit(4);
if (!retryMsgs[3].content.includes("exceeds_max_bytes") || !retryMsgs[3].content.includes("450")) process.exit(5);

const j = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
for (const id of ["R-001", "CON-001", "ADR-001"]) {
  if (!j.cards[id] || !j.source_hashes[id]) process.exit(6);
}
' "$MOCK_LOG" "$MEM_SYNC/review_cards.json"; then
    ok "--sync Pass-1 OK (CON/ADR) + retry automático após excesso de bytes em R-001 (Pass-2 OK)"
  else
    bad "--sync completo/retry falhou (RC=$RC)"
  fi

  run_rc "$T/sync-chk.out" "$T/sync-chk.err" --root "$MEM_SYNC" --check
  [ "$RC" -eq 0 ] && ok "--check pós --sync limpo (exit 0)" || bad "--check pós --sync exit $RC"

  kill "$MOCK_PID" 2>/dev/null || true
  wait "$MOCK_PID" 2>/dev/null || true
  MOCK_PID=""
fi

# 8c) Resiliência a erros transitórios de transporte Ollama (retry 1x limpo + isolamento por item)
MEM_TRANS="$T/mem-trans"
mkdir -p "$MEM_TRANS/rules"
cat > "$MEM_TRANS/rules/R-002.md" <<'MD'
---
status: active
---
Sempre validar `tokenRetryOnce()` no middleware.
MD
cat > "$MEM_TRANS/rules/R-003.md" <<'MD'
---
status: active
---
Sempre validar `tokenAlwaysFail()` no middleware.
MD
cat > "$MEM_TRANS/rules/R-004.md" <<'MD'
---
status: active
---
Sempre validar `tokenHealthyItem()` no middleware.
MD

TRANS_LOG="$T/trans-chat.jsonl"
TRANS_URL_FILE="$T/trans-url.txt"
cat > "$T/mock-ollama-trans.mjs" <<'JS'
import http from 'node:http';
import fs from 'node:fs';

const logPath = process.argv[2];
const urlPath = process.argv[3];
const counts = new Map();

const server = http.createServer((req, res) => {
  if (req.method === 'GET' && req.url === '/api/tags') {
    res.writeHead(200, { 'Content-Type': 'application/json' });
    res.end(JSON.stringify({ models: [{ name: 'gemma4:12b-mlx' }] }));
    return;
  }
  if (req.method === 'POST' && req.url === '/api/chat') {
    let raw = '';
    req.on('data', (chunk) => { raw += chunk; });
    req.on('end', () => {
      const payload = JSON.parse(raw);
      fs.appendFileSync(logPath, `${JSON.stringify(payload)}\n`);

      const firstUser = (payload.messages || []).find((m) => m.role === 'user')?.content || '';
      const idMatch = /^ID alvo:\s*(\S+)/m.exec(firstUser);
      const id = idMatch ? idMatch[1] : 'UNKNOWN';
      const attempt = (counts.get(id) || 0) + 1;
      counts.set(id, attempt);

      if (id === 'R-002' && attempt === 1) {
        res.writeHead(500, { 'Content-Type': 'text/plain' });
        res.end('transient boom');
        return;
      }
      if (id === 'R-003') {
        res.writeHead(500, { 'Content-Type': 'text/plain' });
        res.end('persistent boom');
        return;
      }

      const sym = id === 'R-002' ? 'tokenRetryOnce()' : 'tokenHealthyItem()';
      const card = {
        id,
        severity: 'high',
        applies_when: 'Middleware de autenticação',
        invariant: `Executar ${sym} antes da rota`,
        exception: '',
        violation_pattern: `Omitir ${sym} no handler`,
        fix_pattern: `Invocar ${sym} antes da resposta`,
      };
      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(JSON.stringify({ message: { content: JSON.stringify(card) } }));
    });
    return;
  }
  res.writeHead(404);
  res.end();
});

server.listen(0, '127.0.0.1', () => {
  const { port } = server.address();
  fs.writeFileSync(`${urlPath}.tmp`, `http://127.0.0.1:${port}`);
  fs.renameSync(`${urlPath}.tmp`, urlPath);
});
JS

node "$T/mock-ollama-trans.mjs" "$TRANS_LOG" "$TRANS_URL_FILE" &
MOCK_PID=$!

for _ in $(seq 1 50); do
  [ -s "$TRANS_URL_FILE" ] && break
  sleep 0.1
done

if [ ! -s "$TRANS_URL_FILE" ]; then
  bad "mock HTTP de resiliência não iniciou em 127.0.0.1:0"
else
  TRANS_URL="$(cat "$TRANS_URL_FILE")"
  : > "$TRANS_LOG"
  RC=0
  RC6_RETRY_DELAY_MS=10 node "$SCRIPT" --root "$MEM_TRANS" --sync --ollama-url "$TRANS_URL" --json > "$T/sync-trans.out" 2> "$T/sync-trans.err" || RC=$?
  if [ "$RC" -eq 1 ] && node -e '
const fs = require("fs");
const out = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
if (out.ok !== false || out.generated !== 2 || !Array.isArray(out.failed) || out.failed.length !== 1) process.exit(1);
if (out.failed[0].id !== "R-003" || !String(out.failed[0].errors?.[0] || "").startsWith("ollama_call_error:")) process.exit(2);
const sc = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
if (!sc.cards["R-002"] || !sc.cards["R-004"] || "R-003" in sc.cards) process.exit(3);
const lines = fs.readFileSync(process.argv[3], "utf8").trim().split("\n").map((l) => JSON.parse(l));
const r002Reqs = lines.filter((p) => /^ID alvo:\s*R-002\b/m.test(p.messages?.[1]?.content || ""));
if (r002Reqs.length !== 2 || r002Reqs[1].messages.length !== 2) process.exit(4);
' "$T/sync-trans.out" "$MEM_TRANS/review_cards.json" "$TRANS_LOG"; then
    ok "--sync retry 1x em HTTP 500 transitório (sem poluir messages) e isola falha persistente (exit 1)"
  else
    bad "--sync resiliência transitória falhou (RC=$RC, out=$(cat "$T/sync-trans.out"), err=$(cat "$T/sync-trans.err"))"
  fi

  kill "$MOCK_PID" 2>/dev/null || true
  wait "$MOCK_PID" 2>/dev/null || true
  MOCK_PID=""
fi

# ==============================================================================
echo "== 9) Segurança e escrita atômica (0600 + recusa de symlink)"
# ==============================================================================
if node -e '
const fs = require("fs");
const mode = fs.statSync(process.argv[1]).mode & 0o777;
if (mode !== 0o600) {
  console.error("mode=" + mode.toString(8));
  process.exit(1);
}
' "$MEM_APP/review_cards.json"; then
  ok "permissão do review_cards.json gravado é 0600"
else
  bad "permissão do review_cards.json diferente de 0600"
fi

MEM_SYM="$T/mem-sym"
mkdir -p "$MEM_SYM/rules"
cat > "$MEM_SYM/rules/R-001.md" <<'MD'
---
status: active
---
Usar `safeSymTarget()`.
MD
printf 'ORIGINAL_SAFE_CONTENT\n' > "$T/victim.txt"
ln -s "$T/victim.txt" "$MEM_SYM/review_cards.json"

cat > "$T/sym-batch.json" <<'JSON'
[
  {
    "id": "R-001",
    "severity": "high",
    "applies_when": "Teste symlink",
    "invariant": "Usar safeSymTarget() com segurança",
    "exception": "",
    "violation_pattern": "Seguir symlink",
    "fix_pattern": "Recusar symlink"
  }
]
JSON

run_rc "$T/sym-chk.out" "$T/sym-chk.err" --root "$MEM_SYM" --check
[ "$RC" -eq 2 ] && ok "--check recusa review_cards.json symlink com exit 2" || bad "--check symlink exit $RC (esperado 2)"

run_rc "$T/sym-app.out" "$T/sym-app.err" --root "$MEM_SYM" --apply-json "$T/sym-batch.json"
if [ "$RC" -eq 2 ] && [ "$(cat "$T/victim.txt")" = "ORIGINAL_SAFE_CONTENT" ]; then
  ok "--apply-json recusa symlink (exit 2) sem sobrescrever alvo"
else
  bad "--apply-json symlink falhou (RC=$RC)"
fi

# Symlink quebrado também deve ser recusado com exit 2 sem criar alvo
MEM_BROKEN_SYM="$T/mem-broken-sym"
mkdir -p "$MEM_BROKEN_SYM/rules"
cp "$MEM_SYM/rules/R-001.md" "$MEM_BROKEN_SYM/rules/R-001.md"
ln -s "$T/nonexistent-victim.txt" "$MEM_BROKEN_SYM/review_cards.json"

run_rc "$T/bsym-app.out" "$T/bsym-app.err" --root "$MEM_BROKEN_SYM" --apply-json "$T/sym-batch.json"
if [ "$RC" -eq 2 ] && [ ! -e "$T/nonexistent-victim.txt" ]; then
  ok "--apply-json recusa symlink quebrado (exit 2) sem criar alvo"
else
  bad "--apply-json symlink quebrado falhou (RC=$RC)"
fi

echo
echo "$PASS passaram, $FAIL falharam"
if [ "$FAIL" -gt 0 ]; then
  exit 1
fi
exit 0
