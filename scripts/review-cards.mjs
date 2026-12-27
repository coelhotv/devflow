#!/usr/bin/env node
/**
 * review-cards.mjs — Gerador, validador e sincronizador incremental de Review Cards (R, AP, CON, ADR).
 * Node 22 ESM puro, zero dependências externas (fetch nativo para Ollama local).
 *
 * Configuração validada empiricamente na Fase 1 (piloto I2_F1_v2 com gemma4:12b-mlx):
 *   - R / AP: <= 450 B UTF-8 (prompt v2-ptbr-2shot, sem frontmatter applies_to)
 *   - ADR:    <= 650 B UTF-8 (alvo <= 550 B; híbrido índice + .md, regra cronológica bilateral)
 *   - CON:    <= 1200 B UTF-8 (alvo <= 850 B; híbrido índice + .md, regra cronológica bilateral)
 *
 * Sidecar retrocompatível: <memoryRoot>/review_cards.json
 *   { version: 1, model, prompt_version, updated_at, cards: { ID: text }, source_hashes: { ID: sha256 } }
 *
 * Exit codes:
 *   0 — ok (check limpo, sync/prune/stamp/apply bem-sucedidos)
 *   1 — drift detectado (--check) ou falha de validação/retry (--sync / --apply-json)
 *   2 — erro de uso / CLI / symlink inseguro
 *   3 — Ollama offline ou inacessível (--sync)
 */

import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

export const CARD_LIMITS = Object.freeze({
  R: 450,
  AP: 450,
  ADR: 650,
  CON: 1200,
});

export const PROMPT_TARGETS = Object.freeze({
  R: 420,
  AP: 420,
  ADR: 550,
  CON: 850,
});

export const PROMPT_VERSION = 'v2-ptbr-2shot-4class';
export const SEVERITIES = Object.freeze(['critical', 'high', 'medium']);
const ALL_CLASSES = Object.freeze(['R', 'AP', 'CON', 'ADR']);

const INACTIVE_STATUSES = new Set(['archived', 'superseded', 'retired']);
const INDEX_INACTIVE_RE = /(?:\bretired\b|\bretirado\b|\bsuperseded\b|⚰️)/i;
const PARTIAL_SUPERSEDED_RE = /parcialmente\s+superad[oa]/i;
const INDEX_ENTRY_RE = /^- \*\*\[((?:CON|ADR)-\d+)\]\*\*\s*(.+)$/;
const RULE_ID_RE = /^(?:R|AP)-[A-Za-z0-9-]+$/;
const TRUNCATION_RE = /(?:\.{3}|…)\s*$/;
const EMPTY_EXCEPTION_RE =
  /^(?:none|nenhum|nenhuma|n\/a|na|null|nil|-|sem\s+exce[cç][aã]o|sem\s+exce[cç][oõ]es)$/i;
const EXCEPTION_CUE_RE = /\b(exceto|salvo|except|unless|only when|fora d[eo]|s[oó] a exclus[aã]o)\b/gi;
const CARD_EXCEPTION_CUE_RE = /\b(exceto|salvo|except|unless|apenas|somente|s[oó]|so|only|fora|n[aã]o\s+em)\b/i;
const CRITICAL_CUE_RE = /(?:🔴|\[CRITICAL\]|severidade[^\n]*(?:cr[íi]tica|alta)|\bcritical\b)/i;

const GENERIC_TOKENS = new Set([
  'true', 'false', 'null', 'undefined', 'string', 'number', 'boolean', 'object',
  'void', 'const', 'let', 'var', 'return', 'async', 'await', 'import', 'export',
  'function', 'class', 'props', 'state', 'error', 'active', 'warm', 'cold', 'hot',
]);

const MD_TRIM_THRESHOLD = 10000;
const MD_HEAD_CHARS = 4000;
const MD_TAIL_CHARS = 6000;

export function sha256(text) {
  return crypto.createHash('sha256').update(String(text || ''), 'utf8').digest('hex');
}

function normField(val) {
  return String(val || '').replace(/[\r\n\t]+/g, ' ').replace(/\s+/g, ' ').trim();
}

export function extractBody(rawMd) {
  const norm = String(rawMd || '').replace(/\r\n/g, '\n');
  if (!norm.startsWith('---\n')) return norm.trim();
  const end = norm.indexOf('\n---', 4);
  return end === -1 ? norm.trim() : norm.slice(end + 4).trim();
}

export function parseSimpleFrontmatter(rawMd) {
  const norm = String(rawMd || '').replace(/\r\n/g, '\n');
  if (!norm.startsWith('---\n')) return {};
  const end = norm.indexOf('\n---', 4);
  if (end === -1) return {};
  const block = norm.slice(4, end);
  const out = {};
  for (const line of block.split('\n')) {
    const m = /^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.*)$/.exec(line);
    if (!m) continue;
    const key = m[1];
    let val = m[2].trim();
    if ((val.startsWith('"') && val.endsWith('"')) || (val.startsWith("'") && val.endsWith("'"))) {
      val = val.slice(1, -1);
    }
    out[key] = val;
  }
  return out;
}

export function extractSourceSymbols(sourceText) {
  const symbols = new Set();
  for (const match of String(sourceText || '').matchAll(/`([^`\n]+)`/g)) {
    const raw = match[1].trim();
    if (!raw) continue;
    if (!/\s/.test(raw) && raw.length >= 3 && !GENERIC_TOKENS.has(raw.toLowerCase())) {
      symbols.add(raw);
    }
    for (const tokMatch of raw.matchAll(/[A-Za-z_@][A-Za-z0-9_./:-]{2,}/g)) {
      const tok = tokMatch[0].replace(/[.:/-]+$/, '');
      if (tok.length >= 3 && !GENERIC_TOKENS.has(tok.toLowerCase())) {
        symbols.add(tok);
      }
    }
  }
  return [...symbols];
}

export function normalizeException(raw) {
  let val = normField(raw);
  if (!val) return '';
  if (/^\(\s*exc:\s*/i.test(val) && val.endsWith(')')) {
    val = val.slice(0, -1).replace(/^\(\s*exc:\s*/i, '').trim();
  } else {
    val = val.replace(/^exc:\s*/i, '').trim();
  }
  if (!val || EMPTY_EXCEPTION_RE.test(val)) return '';
  return val;
}

export function inferKindFromId(id) {
  const s = String(id || '');
  if (s.startsWith('CON-')) return 'CON';
  if (s.startsWith('ADR-')) return 'ADR';
  if (s.startsWith('AP-')) return 'AP';
  if (s.startsWith('R-')) return 'R';
  return null;
}

function cleanIndexLine(rawLine) {
  return String(rawLine || '')
    .replace(/\s*(?:->|→)\s*\[[^\]]*\]\([^)]+\)\s*/g, ' ')
    .replace(/\s+/g, ' ')
    .trim();
}

function isIndexEntryInactive(rest) {
  const head = String(rest || '').slice(0, 120);
  if (PARTIAL_SUPERSEDED_RE.test(head)) return false;
  return INDEX_INACTIVE_RE.test(head);
}

function walkMdFiles(dir, out = []) {
  if (!fs.existsSync(dir)) return out;
  const entries = fs.readdirSync(dir, { withFileTypes: true });
  for (const ent of entries) {
    const full = path.join(dir, ent.name);
    if (ent.isDirectory()) walkMdFiles(full, out);
    else if (ent.isFile() && ent.name.endsWith('.md')) out.push(full);
  }
  return out;
}

function findMdById(dir, id) {
  const files = walkMdFiles(dir);
  const target = `${id}.md`;
  return files.find((f) => path.basename(f) === target) || null;
}

function trimMdSection(mdText) {
  const norm = String(mdText || '').replace(/\r\n/g, '\n');
  if (norm.length <= MD_TRIM_THRESHOLD) return norm;
  return `${norm.slice(0, MD_HEAD_CHARS)}\n[... miolo omitido ...]\n${norm.slice(-MD_TAIL_CHARS)}`;
}

/**
 * Varre o diretório `.agent/memory` e retorna itens ativos e inativos das classes solicitadas.
 */
export function scanMemory(memoryRoot, classesSet = new Set(ALL_CLASSES)) {
  const active = new Map();
  const inactive = new Set();

  // R e AP
  for (const [kind, subdir] of [['R', 'rules'], ['AP', 'anti-patterns']]) {
    if (!classesSet.has(kind)) continue;
    const files = walkMdFiles(path.join(memoryRoot, subdir)).sort();
    for (const filePath of files) {
      const id = path.basename(filePath, '.md');
      if (!RULE_ID_RE.test(id)) continue;
      if (kind === 'R' && !id.startsWith('R-')) continue;
      if (kind === 'AP' && !id.startsWith('AP-')) continue;

      const rawMd = fs.readFileSync(filePath, 'utf8').replace(/\r\n/g, '\n');
      const fm = parseSimpleFrontmatter(rawMd);
      const status = String(fm.status || 'active').toLowerCase();
      if (INACTIVE_STATUSES.has(status)) {
        inactive.add(id);
        continue;
      }

      const title = String(fm.title || '').trim();
      const body = extractBody(rawMd);
      const sourceText = `# ${id}${title ? ` — ${title}` : ''}\n\n${body}`;
      // Hash ignora metadados de lifecycle (incident_count/last_referenced) para evitar falso stale no D2.
      const sourceHash = sha256(`${title}\n${body}`);

      active.set(id, {
        id,
        kind,
        filePath,
        title,
        rawMd,
        body,
        sourceText,
        sourceHash,
      });
    }
  }

  // CON e ADR (híbrido: linha do índice + .md de detalhe se existir)
  for (const [kind, indexFile, subdir] of [
    ['CON', 'CONTRACTS_INDEX.md', 'contracts'],
    ['ADR', 'DECISIONS_INDEX.md', 'decisions'],
  ]) {
    if (!classesSet.has(kind)) continue;
    const idxPath = path.join(memoryRoot, indexFile);
    if (!fs.existsSync(idxPath)) continue;

    const lines = fs.readFileSync(idxPath, 'utf8').split(/\r?\n/);
    const seen = new Set();
    for (const line of lines) {
      const m = line.match(INDEX_ENTRY_RE);
      if (!m) continue;
      const id = m[1];
      const rest = m[2];
      if (!id.startsWith(`${kind}-`) || seen.has(id)) continue;
      seen.add(id);

      const cleanedLine = cleanIndexLine(line);
      const linkMatch = line.match(/\]\(([^)\s]+\.md)\)/);
      let mdPath = null;
      if (linkMatch) {
        const candidate = path.resolve(memoryRoot, linkMatch[1]);
        if (fs.existsSync(candidate)) mdPath = candidate;
      }
      if (!mdPath) {
        mdPath = findMdById(path.join(memoryRoot, subdir), id);
      }

      const mdText = mdPath ? fs.readFileSync(mdPath, 'utf8').replace(/\r\n/g, '\n') : '';
      const mdFm = mdText ? parseSimpleFrontmatter(mdText) : {};
      const mdStatus = String(mdFm.status || '').toLowerCase();

      if (isIndexEntryInactive(rest) || INACTIVE_STATUSES.has(mdStatus)) {
        inactive.add(id);
        continue;
      }

      const mdBody = mdText ? extractBody(mdText) : '';
      const sourceText = mdText
        ? [
            '=== RESUMO E EMENDAS NO ÍNDICE ===',
            cleanedLine,
            '',
            '=== DOCUMENTO DE DETALHE (.md) ===',
            trimMdSection(mdText),
          ].join('\n')
        : [
            '=== RESUMO E EMENDAS NO ÍNDICE ===',
            cleanedLine,
          ].join('\n');

      const sourceHash = sha256(`${cleanedLine}\n---\n${mdBody}`);

      active.set(id, {
        id,
        kind,
        filePath: mdPath,
        indexLine: cleanedLine,
        rawMd: mdText,
        body: mdBody,
        sourceText,
        sourceHash,
      });
    }
  }

  return { active, inactive };
}

export function renderCard(kind, obj) {
  if (kind === 'CON') {
    return `${normField(obj?.id)} | contract | surface: ${normField(obj?.surface)} | guarantees: ${normField(obj?.guarantees)} | breaking: ${normField(obj?.breaking)}`;
  }
  if (kind === 'ADR') {
    return `${normField(obj?.id)} | decision | scope: ${normField(obj?.scope)} | decided: ${normField(obj?.decided)} | forbidden: ${normField(obj?.forbidden)}`;
  }
  const id = normField(obj?.id);
  const sev = normField(obj?.severity).toLowerCase();
  const when = normField(obj?.applies_when);
  const inv = normField(obj?.invariant).replace(/\s*\(exc:\s*[^)]*\)/gi, '').trim();
  const exc = normalizeException(obj?.exception);
  const bad = normField(obj?.violation_pattern);
  const fix = normField(obj?.fix_pattern);
  const invPart = exc ? `${inv} (exc: ${exc})` : inv;
  return `${id} | ${sev} | when: ${when} | inv: ${invPart} | bad: ${bad} -> fix: ${fix}`;
}

export function validateCard(rawObj, item) {
  const errors = [];
  const warnings = [];
  const kind = item.kind;
  const maxBytes = CARD_LIMITS[kind];
  const sourceText = item.sourceText || item.rawMd || '';

  if (!rawObj || typeof rawObj !== 'object' || Array.isArray(rawObj)) {
    return {
      ok: false,
      errors: ['resposta_nao_objeto_json'],
      warnings,
      normalized: null,
      rendered: '',
      bytes: 0,
      symbolHits: 0,
    };
  }

  let normalized;
  if (kind === 'CON') {
    normalized = {
      id: normField(rawObj.id),
      surface: normField(rawObj.surface),
      guarantees: normField(rawObj.guarantees),
      breaking: normField(rawObj.breaking),
    };
    if (normalized.id !== item.id) errors.push(`id_mismatch: esperado "${item.id}", recebido "${normalized.id}"`);
    if (normalized.surface.length < 6) errors.push(`missing_or_short_surface (${normalized.surface.length} < 6)`);
    if (normalized.guarantees.length < 16) errors.push(`missing_or_short_guarantees (${normalized.guarantees.length} < 16)`);
    if (normalized.breaking.length < 10) errors.push(`missing_or_short_breaking (${normalized.breaking.length} < 10)`);
  } else if (kind === 'ADR') {
    normalized = {
      id: normField(rawObj.id),
      scope: normField(rawObj.scope),
      decided: normField(rawObj.decided),
      forbidden: normField(rawObj.forbidden),
    };
    if (normalized.id !== item.id) errors.push(`id_mismatch: esperado "${item.id}", recebido "${normalized.id}"`);
    if (normalized.scope.length < 6) errors.push(`missing_or_short_scope (${normalized.scope.length} < 6)`);
    if (normalized.decided.length < 16) errors.push(`missing_or_short_decided (${normalized.decided.length} < 16)`);
    if (normalized.forbidden.length < 10) errors.push(`missing_or_short_forbidden (${normalized.forbidden.length} < 10)`);
  } else {
    normalized = {
      id: normField(rawObj.id),
      severity: normField(rawObj.severity).toLowerCase(),
      applies_when: normField(rawObj.applies_when),
      invariant: normField(rawObj.invariant).replace(/\s*\(exc:\s*[^)]*\)/gi, '').trim(),
      exception: normalizeException(rawObj.exception),
      violation_pattern: normField(rawObj.violation_pattern),
      fix_pattern: normField(rawObj.fix_pattern),
    };
    if (normalized.id !== item.id) errors.push(`id_mismatch: esperado "${item.id}", recebido "${normalized.id}"`);
    if (!SEVERITIES.includes(normalized.severity)) {
      errors.push(`invalid_severity: "${normalized.severity}" fora de (${SEVERITIES.join('|')})`);
    }
    if (normalized.applies_when.length < 6) errors.push(`missing_or_short_applies_when (${normalized.applies_when.length} < 6)`);
    if (normalized.invariant.length < 12) errors.push(`missing_or_short_invariant (${normalized.invariant.length} < 12)`);
    if (normalized.violation_pattern.length < 6) errors.push(`missing_or_short_violation_pattern (${normalized.violation_pattern.length} < 6)`);
    if (normalized.fix_pattern.length < 6) errors.push(`missing_or_short_fix_pattern (${normalized.fix_pattern.length} < 6)`);
  }

  for (const [k, v] of Object.entries(normalized)) {
    if (typeof v === 'string' && v.length > 0 && TRUNCATION_RE.test(v)) {
      errors.push(`truncated_field_${k}`);
    }
  }

  const rendered = renderCard(kind, normalized);
  const bytes = Buffer.byteLength(rendered, 'utf8');
  if (bytes > maxBytes) {
    errors.push(`exceeds_max_bytes: ${bytes}B > ${maxBytes}B`);
  }

  const sourceSymbols = extractSourceSymbols(sourceText);
  const bodyLower = Object.entries(normalized)
    .filter(([k]) => k !== 'id')
    .map(([, v]) => String(v || ''))
    .join(' ')
    .toLowerCase();
  const symbolHits = sourceSymbols.filter((sym) => bodyLower.includes(sym.toLowerCase())).length;
  if (sourceSymbols.length > 0 && symbolHits === 0) {
    errors.push(
      `missing_source_symbols: nenhum dos ${sourceSymbols.length} símbolos da fonte preservado (inclua ao menos 1, ex.: ${sourceSymbols.slice(0, 5).join(', ')})`
    );
  }

  if (kind === 'R' || kind === 'AP') {
    const bodyForCue = item.body || extractBody(item.rawMd || '');
    const excMatches = bodyForCue.match(EXCEPTION_CUE_RE) || [];
    if (excMatches.length > 0) {
      const excText = `${normalized.invariant} ${normalized.fix_pattern}`;
      if (normalized.exception.length < 3 && !CARD_EXCEPTION_CUE_RE.test(excText)) {
        warnings.push(`exception_dropped: fonte cita (${[...new Set(excMatches.map((x) => x.toLowerCase()))].join(', ')})`);
      }
    }
    if (CRITICAL_CUE_RE.test(item.rawMd || '') && normalized.severity === 'medium') {
      warnings.push('severity_downgraded: fonte sinaliza critical/high mas card veio medium');
    }
  }

  return {
    ok: errors.length === 0,
    errors,
    warnings,
    normalized,
    rendered,
    bytes,
    symbolHits,
  };
}

export function getJsonSchema(kind) {
  if (kind === 'CON') {
    return {
      type: 'object',
      additionalProperties: false,
      properties: {
        id: { type: 'string' },
        surface: { type: 'string' },
        guarantees: { type: 'string' },
        breaking: { type: 'string' },
      },
      required: ['id', 'surface', 'guarantees', 'breaking'],
    };
  }
  if (kind === 'ADR') {
    return {
      type: 'object',
      additionalProperties: false,
      properties: {
        id: { type: 'string' },
        scope: { type: 'string' },
        decided: { type: 'string' },
        forbidden: { type: 'string' },
      },
      required: ['id', 'scope', 'decided', 'forbidden'],
    };
  }
  return {
    type: 'object',
    additionalProperties: false,
    properties: {
      id: { type: 'string' },
      severity: { type: 'string', enum: [...SEVERITIES] },
      applies_when: { type: 'string' },
      invariant: { type: 'string' },
      exception: { type: 'string' },
      violation_pattern: { type: 'string' },
      fix_pattern: { type: 'string' },
    },
    required: ['id', 'severity', 'applies_when', 'invariant', 'exception', 'violation_pattern', 'fix_pattern'],
  };
}

export function buildSystemPrompt(kind) {
  const maxBytes = CARD_LIMITS[kind];
  const targetBytes = PROMPT_TARGETS[kind];

  if (kind === 'CON') {
    return [
      'Você é um compressor técnico de Contratos de API/Dados (CON) em PT-BR.',
      'Extraia um cartão estruturado em JSON válido seguindo estritamente o schema fornecido.',
      '',
      'Regras obrigatórias:',
      '- `id`: exatamente o ID da entrada (ex.: CON-901).',
      '- `surface`: APENAS APIs, funções, RPCs, tabelas, rotas ou módulo (sem repetir frase descritiva do título).',
      '- `guarantees`: o que o contrato GARANTE hoje no estado VIGENTE (incluindo extensões ativas).',
      '- `breaking`: proibições, limites, falhas proibidas e comportamentos REVOGADOS por emendas (prefixar revogações com `REVOGADO:`).',
      `- O cartão renderizado (\`\${id} | contract | surface: \${surface} | guarantees: \${guarantees} | breaking: \${breaking}\`) DEVE ter no máximo ${maxBytes} bytes UTF-8 (mire <= ${targetBytes} bytes UTF-8 para passar na 1ª tentativa).`,
      '- Preserve símbolos técnicos reais da fonte (nomes de funções, tabelas, RPCs, env vars, flags, caminhos).',
      '- NUNCA termine nenhum campo com reticências (`...` ou `…`). Escreva frases completas e densas.',
      '- REGRA CRONOLÓGICA DE EMENDAS: compare datas e emendas TANTO no índice QUANTO no final do `.md`; prevalece sempre o estado MAIS RECENTE. Se o `.md` registra o cumprimento posterior de algo pendente no índice, OU se o índice traz extensão posterior ao `.md`, reflita o estado vigente mais recente. O que foi revogado vai EXCLUSIVAMENTE para `breaking` com `REVOGADO:` e NUNCA reaparece como vigente.',
      '- REGRA ANTI-INVERSÃO DE POLARIDADE: nunca inverta permissões explícitas ou negativas duplas. Ex.: "X não recebe trava Y pois Z é permitido" => manter "X sem trava Y (Z permitido)"; NUNCA transformar em "proibido Z".',
      '',
      'Exemplo 1 (simples, sem emenda):',
      'Entrada:',
      '=== RESUMO E EMENDAS NO ÍNDICE ===\n- **[CON-901]** *(accepted)* `createLedgerEntry({accountId, amountCents, idempotencyKey})` em `billing_ledger` grava débito/crédito idempotente em `ledger_entries` via `post_ledger_entry_atomic`. Rejeita `amountCents <= 0` e exige `idempotencyKey` único por conta.',
      'Saída JSON:',
      JSON.stringify({
        id: 'CON-901',
        surface: 'createLedgerEntry / post_ledger_entry_atomic (billing_ledger)',
        guarantees: 'Grava débito/crédito idempotente em ledger_entries; exige idempotencyKey único por conta',
        breaking: 'Rejeita amountCents <= 0; proibido inserir em ledger_entries fora de post_ledger_entry_atomic',
      }),
      '',
      'Exemplo 2 (com emenda que revoga comportamento antigo):',
      'Entrada:',
      '=== RESUMO E EMENDAS NO ÍNDICE ===\n- **[CON-902]** *(accepted)* `issueSessionCookie(res, userId)` em `session_cookie` emite cookie HttpOnly `sid`. **EMENDA 2026-08:** fallback `?sid=` e `SameSite=None` sem `Secure` REVOGADOS; obrigatório `SameSite=Lax`, `Secure` e `rotateSessionToken()`.',
      'Saída JSON:',
      JSON.stringify({
        id: 'CON-902',
        surface: 'issueSessionCookie / rotateSessionToken (session_cookie)',
        guarantees: 'Emite cookie sid HttpOnly, Secure e SameSite=Lax com rotação via rotateSessionToken()',
        breaking: 'REVOGADO: fallback por query param ?sid= e SameSite=None sem Secure; nunca aceitar ?sid=',
      }),
    ].join('\n');
  }

  if (kind === 'ADR') {
    return [
      'Você é um compressor técnico de Decisões Arquiteturais (ADR) em PT-BR.',
      'Extraia um cartão estruturado em JSON válido seguindo estritamente o schema fornecido.',
      '',
      'Regras obrigatórias:',
      '- `id`: exatamente o ID da entrada (ex.: ADR-901).',
      '- `scope`: APENAS módulo, tabela, fluxo ou subsistema (sem repetir frase descritiva do título).',
      '- `decided`: decisão técnica VIGENTE adotada (incluindo ajustes de emendas ativas).',
      '- `forbidden`: alternativas rejeitadas, restrições e práticas REVOGADAS por emendas (prefixar revogações com `REVOGADO:`).',
      `- O cartão renderizado (\`\${id} | decision | scope: \${scope} | decided: \${decided} | forbidden: \${forbidden}\`) DEVE ter no máximo ${maxBytes} bytes UTF-8 (mire <= ${targetBytes} bytes UTF-8 para passar na 1ª tentativa).`,
      '- Preserve símbolos técnicos reais da fonte (nomes de funções, tabelas, RPCs, env vars, flags, caminhos).',
      '- NUNCA termine nenhum campo com reticências (`...` ou `…`). Escreva frases completas e densas.',
      '- REGRA CRONOLÓGICA DE EMENDAS: compare datas e emendas TANTO no índice QUANTO no final do `.md`; prevalece sempre o estado MAIS RECENTE. Se o `.md` registra o cumprimento posterior de algo pendente no índice, OU se o índice traz extensão posterior ao `.md`, reflita o estado vigente mais recente. O que foi revogado vai EXCLUSIVAMENTE para `forbidden` com `REVOGADO:` e NUNCA reaparece como vigente.',
      '- REGRA ANTI-INVERSÃO DE POLARIDADE: nunca inverta permissões explícitas ou negativas duplas.',
      '',
      'Exemplo 1 (simples, sem emenda):',
      'Entrada:',
      '=== RESUMO E EMENDAS NO ÍNDICE ===\n- **[ADR-901]** *(accepted)* `billing_ledger` armazena valores exclusivamente em inteiros `amount_cents` (bigint) com moeda ISO-4217; rejeitados floats e `NUMERIC` sem escala fixa.',
      'Saída JSON:',
      JSON.stringify({
        id: 'ADR-901',
        scope: 'billing_ledger / amount_cents',
        decided: 'Armazenar valores monetários apenas em inteiros amount_cents (bigint) com moeda ISO-4217',
        forbidden: 'Proibido usar floats ou colunas NUMERIC sem escala fixa',
      }),
      '',
      'Exemplo 2 (com emenda que revoga comportamento antigo):',
      'Entrada:',
      '=== RESUMO E EMENDAS NO ÍNDICE ===\n- **[ADR-902]** *(accepted)* `search_indexer` indexa documentos via `enqueueIndexJob()`. **EMENDA 2026-09:** `syncIndexDocument()` inline REVOGADA; toda escrita passa por `search_outbox` + `drainSearchOutbox()`.',
      'Saída JSON:',
      JSON.stringify({
        id: 'ADR-902',
        scope: 'search_indexer / search_outbox',
        decided: 'Toda indexação passa por enqueueIndexJob() gravando em search_outbox para drainSearchOutbox()',
        forbidden: 'REVOGADO: indexação síncrona inline via syncIndexDocument() no handler HTTP',
      }),
    ].join('\n');
  }

  // R / AP (v2-ptbr-2shot)
  return [
    'Você é um compressor técnico de regras e anti-patterns de code review em PT-BR.',
    'Extraia um Review Card estruturado em JSON válido seguindo estritamente o schema fornecido.',
    '',
    'Regras obrigatórias:',
    '- `id`: exatamente o ID da regra/AP (ex.: R-901 ou AP-901).',
    '- `severity`: `critical`, `high` ou `medium`.',
    '- `applies_when`: quando a regra se aplica (arquivo, camada, hook, API).',
    '- `invariant`: o que DEVE ser verdade no código.',
    '- `exception`: apenas exceção explícita da regra; se não houver, retorne string vazia `""` (nunca `none`/`n/a`).',
    '- `violation_pattern`: padrão ruim/proibido concreto.',
    '- `fix_pattern`: correção objetiva.',
    `- O cartão renderizado (\`\${id} | \${severity} | when: ... | inv: ... | bad: ... -> fix: ...\`) DEVE ter no máximo ${maxBytes} bytes UTF-8 (mire <= ${targetBytes} bytes UTF-8).`,
    '- Preserve ao menos os principais símbolos técnicos em backtick da fonte.',
    '- NUNCA termine nenhum campo com reticências (`...` ou `…`).',
    '',
    'Exemplo 1 (sem exceção):',
    'Entrada:\n# AP-901 — Interpolação direta em query SQL\nNunca interpole `userId` direto em string SQL. Use parâmetros preparados em `db.query()`.',
    'Saída JSON:',
    JSON.stringify({
      id: 'AP-901',
      severity: 'critical',
      applies_when: 'Queries SQL com parâmetros dinâmicos',
      invariant: 'Parâmetros devem ser passados via binding em db.query()',
      exception: '',
      violation_pattern: 'Interpolação direta de userId em template string SQL',
      fix_pattern: 'Usar placeholder ($1) com array de parâmetros em db.query()',
    }),
    '',
    'Exemplo 2 (com exceção):',
    'Entrada:\n# R-901 — Timeout explícito em chamadas HTTP\nToda chamada `fetch()` deve passar `AbortSignal.timeout()`, exceto em healthchecks locais de boot.',
    'Saída JSON:',
    JSON.stringify({
      id: 'R-901',
      severity: 'high',
      applies_when: 'Chamadas HTTP externas via fetch()',
      invariant: 'Toda chamada fetch() deve declarar timeout explícito',
      exception: 'healthchecks locais de boot',
      violation_pattern: 'fetch(url) sem AbortSignal.timeout()',
      fix_pattern: 'Passar signal: AbortSignal.timeout(ms) em fetch()',
    }),
  ].join('\n');
}

function buildUserPrompt(item) {
  const label = {
    R: 'Regra',
    AP: 'Anti-Pattern',
    CON: 'Contrato',
    ADR: 'Decisão Arquitetural',
  }[item.kind];
  return [
    `ID alvo: ${item.id} (${label})`,
    'Extraia o cartão vigente em JSON estrito com base apenas no texto abaixo:',
    '',
    item.sourceText,
  ].join('\n');
}

export function readSidecar(memoryRoot) {
  const sidecarPath = path.join(memoryRoot, 'review_cards.json');
  if (!fs.existsSync(sidecarPath)) {
    return {
      exists: false,
      sidecarPath,
      data: {
        version: 1,
        model: '',
        prompt_version: PROMPT_VERSION,
        updated_at: null,
        cards: {},
        source_hashes: {},
      },
    };
  }
  const st = fs.lstatSync(sidecarPath);
  if (st.isSymbolicLink()) {
    throw new Error(`Recusado: ${sidecarPath} é um symlink`);
  }
  const parsed = JSON.parse(fs.readFileSync(sidecarPath, 'utf8'));
  const rawCards = parsed && typeof parsed.cards === 'object' && parsed.cards !== null && !Array.isArray(parsed.cards)
    ? parsed.cards
    : (parsed && typeof parsed === 'object' && !Array.isArray(parsed) ? parsed : {});
  const rawHashes = parsed && typeof parsed.source_hashes === 'object' && parsed.source_hashes !== null && !Array.isArray(parsed.source_hashes)
    ? parsed.source_hashes
    : {};

  const cards = {};
  for (const [k, v] of Object.entries(rawCards)) {
    if (typeof v === 'string' && v.trim().length > 0) cards[k] = v.trim();
  }
  const source_hashes = {};
  for (const [k, v] of Object.entries(rawHashes)) {
    if (typeof v === 'string' && v.trim().length > 0) source_hashes[k] = v.trim();
  }

  return {
    exists: true,
    sidecarPath,
    data: {
      version: 1,
      model: typeof parsed?.model === 'string' ? parsed.model : '',
      prompt_version: typeof parsed?.prompt_version === 'string' ? parsed.prompt_version : PROMPT_VERSION,
      updated_at: typeof parsed?.updated_at === 'string' ? parsed.updated_at : null,
      cards,
      source_hashes,
    },
  };
}

function sortObjectKeys(obj) {
  const out = {};
  for (const k of Object.keys(obj).sort((a, b) => a.localeCompare(b))) {
    out[k] = obj[k];
  }
  return out;
}

export function writeSidecarAtomic(memoryRoot, sidecarData) {
  const realRoot = fs.realpathSync(memoryRoot);
  const targetPath = path.join(realRoot, 'review_cards.json');
  if (fs.existsSync(targetPath) && fs.lstatSync(targetPath).isSymbolicLink()) {
    throw new Error(`Recusado: ${targetPath} é um symlink`);
  }
  // Mesmo se não existir como destino válido (symlink quebrado), lstat detecta
  try {
    if (fs.lstatSync(targetPath).isSymbolicLink()) {
      throw new Error(`Recusado: ${targetPath} é um symlink`);
    }
  } catch (err) {
    if (err.code !== 'ENOENT') throw err;
  }

  const payload = {
    version: 1,
    model: sidecarData.model || '',
    prompt_version: sidecarData.prompt_version || PROMPT_VERSION,
    updated_at: new Date().toISOString(),
    cards: sortObjectKeys(sidecarData.cards || {}),
    source_hashes: sortObjectKeys(sidecarData.source_hashes || {}),
  };

  const tmpName = `.review_cards.${process.pid}.${crypto.randomBytes(6).toString('hex')}.tmp`;
  const tmpPath = path.join(realRoot, tmpName);
  const fd = fs.openSync(tmpPath, 'wx', 0o600);
  try {
    fs.writeFileSync(fd, `${JSON.stringify(payload, null, 2)}\n`, 'utf8');
  } finally {
    fs.closeSync(fd);
  }
  fs.renameSync(tmpPath, targetPath);
  return targetPath;
}

export function computeDrift(scanResult, sidecarData, classesSet = new Set(ALL_CLASSES), onlySet = null) {
  const cards = sidecarData.cards || {};
  const hashes = sidecarData.source_hashes || {};

  const missing = [];
  const stale = [];
  const unhashed = [];
  const orphan = [];

  for (const [id, item] of scanResult.active.entries()) {
    if (onlySet && !onlySet.has(id)) continue;
    const hasCard = typeof cards[id] === 'string' && cards[id].length > 0;
    const storedHash = hashes[id];
    if (!hasCard) {
      missing.push(id);
    } else if (!storedHash) {
      unhashed.push(id);
    } else if (storedHash !== item.sourceHash) {
      stale.push(id);
    }
  }

  for (const id of Object.keys(cards)) {
    const kind = inferKindFromId(id);
    if (!kind || !classesSet.has(kind)) continue;
    if (onlySet && !onlySet.has(id)) continue;
    if (!scanResult.active.has(id)) {
      orphan.push(id);
    }
  }

  missing.sort();
  stale.sort();
  unhashed.sort();
  orphan.sort();

  return { missing, stale, unhashed, orphan };
}

function tryParseJson(rawText) {
  const trimmed = String(rawText || '').trim();
  try {
    return { ok: true, value: JSON.parse(trimmed) };
  } catch {
    const fenced = trimmed.match(/```(?:json)?\s*([\s\S]*?)\s*```/i);
    if (fenced) {
      try {
        return { ok: true, value: JSON.parse(fenced[1]) };
      } catch {
        // fall through
      }
    }
    return { ok: false, value: null };
  }
}

async function checkOllamaAlive(ollamaUrl) {
  try {
    const res = await fetch(`${ollamaUrl}/api/tags`, { signal: AbortSignal.timeout(5000) });
    return res.ok;
  } catch {
    return false;
  }
}

async function callOllama({ ollamaUrl, model, schema, messages }) {
  const res = await fetch(`${ollamaUrl}/api/chat`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Connection: 'close' },
    signal: AbortSignal.timeout(180_000),
    body: JSON.stringify({
      model,
      stream: false,
      think: false,
      format: schema,
      options: { temperature: 0.1, num_ctx: 16384 },
      messages,
    }),
  });
  if (!res.ok) {
    const errText = await res.text().catch(() => '');
    throw new Error(`Ollama HTTP ${res.status}: ${errText.slice(0, 240)}`);
  }
  const data = await res.json();
  return String(data?.message?.content ?? '');
}

async function generateCardWithRetry(item, { ollamaUrl, model }) {
  const maxBytes = CARD_LIMITS[item.kind];
  const retryDelayMs = Math.max(0, Number(process.env.RC6_RETRY_DELAY_MS ?? 1500));
  const schema = getJsonSchema(item.kind);
  const messages = [
    { role: 'system', content: buildSystemPrompt(item.kind) },
    { role: 'user', content: buildUserPrompt(item) },
  ];

  let lastValidation = null;
  for (let attempt = 1; attempt <= 2; attempt += 1) {
    let content;
    try {
      content = await callOllama({ ollamaUrl, model, schema, messages });
    } catch (err) {
      lastValidation = {
        ok: false,
        errors: [`ollama_call_error: ${err?.message || String(err)}`],
        warnings: [],
        normalized: null,
        rendered: '',
        bytes: 0,
        symbolHits: 0,
      };
      if (attempt === 1) {
        if (retryDelayMs > 0) await new Promise((r) => setTimeout(r, retryDelayMs));
        continue;
      }
      break;
    }
    const parsed = tryParseJson(content);
    const validation = parsed.ok
      ? validateCard(parsed.value, item)
      : {
          ok: false,
          errors: ['json_invalido'],
          warnings: [],
          normalized: null,
          rendered: content,
          bytes: Buffer.byteLength(content, 'utf8'),
          symbolHits: 0,
        };
    lastValidation = validation;
    if (validation.ok) {
      return { ok: true, attempts: attempt, validation };
    }
    if (attempt === 1) {
      messages.push({ role: 'assistant', content });
      messages.push({
        role: 'user',
        content: [
          'Sua tentativa anterior falhou na validação determinística.',
          `Contagem de bytes UTF-8 da tentativa anterior: ${validation.bytes} B (teto permitido: ${maxBytes} B).`,
          'Erros exatos:',
          ...validation.errors.map((e) => `- ${e}`),
          `Corrija todos os erros mantendo JSON estrito no schema e teto <= ${maxBytes} bytes UTF-8.`,
        ].join('\n'),
      });
    }
  }
  return { ok: false, attempts: 2, validation: lastValidation };
}

function parseCliArgs(argv) {
  const opts = {
    root: '.agent/memory',
    classes: new Set(ALL_CLASSES),
    only: null,
    limit: null,
    model: process.env.RC6_CARDS_MODEL || 'gemma4:12b-mlx',
    ollamaUrl: (process.env.RC6_OLLAMA_URL || 'http://127.0.0.1:11434').replace(/\/+$/, ''),
    json: false,
    check: false,
    sync: false,
    prune: false,
    stampHashes: false,
    applyJson: null,
  };

  for (let i = 0; i < argv.length; i += 1) {
    const arg = argv[i];
    const readVal = () => {
      if (arg.includes('=')) return arg.slice(arg.indexOf('=') + 1);
      if (i + 1 >= argv.length) throw new Error(`Faltou valor para ${arg}`);
      i += 1;
      return argv[i];
    };

    if (arg === '--root' || arg.startsWith('--root=')) {
      opts.root = readVal();
    } else if (arg === '--classes' || arg.startsWith('--classes=')) {
      const parsed = readVal().split(',').map((s) => s.trim().toUpperCase()).filter(Boolean);
      if (parsed.length === 0) throw new Error('--classes vazio');
      for (const c of parsed) {
        if (!ALL_CLASSES.includes(c)) throw new Error(`Classe inválida: "${c}" (use r,ap,con,adr)`);
      }
      opts.classes = new Set(parsed);
    } else if (arg === '--only' || arg.startsWith('--only=')) {
      opts.only = new Set(readVal().split(',').map((s) => s.trim()).filter(Boolean));
    } else if (arg === '--limit' || arg.startsWith('--limit=')) {
      const n = Number(readVal());
      if (!Number.isInteger(n) || n < 1) throw new Error('--limit deve ser inteiro >= 1');
      opts.limit = n;
    } else if (arg === '--model' || arg.startsWith('--model=')) {
      opts.model = readVal().trim();
    } else if (arg === '--ollama-url' || arg.startsWith('--ollama-url=')) {
      opts.ollamaUrl = readVal().trim().replace(/\/+$/, '');
    } else if (arg === '--json') {
      opts.json = true;
    } else if (arg === '--check') {
      opts.check = true;
    } else if (arg === '--sync') {
      opts.sync = true;
    } else if (arg === '--prune') {
      opts.prune = true;
    } else if (arg === '--stamp-hashes') {
      opts.stampHashes = true;
    } else if (arg === '--apply-json' || arg.startsWith('--apply-json=')) {
      opts.applyJson = readVal();
    } else if (arg === '--help' || arg === '-h') {
      console.log(`Uso: node scripts/review-cards.mjs [ação] [opções]

Ações:
  --check                  Audita missing, stale, unhashed e orphan (exit 0 limpo, 1 drift)
  --sync                   Gera/atualiza apenas missing + stale via Ollama local (exit 3 se offline)
  --prune                  Remove órfãos/inativos de review_cards.json (combinável com --sync)
  --stamp-hashes           Carimba SHA-256 nos cards existentes sem chamar LLM
  --apply-json <file|->    Aplica lote JSON validado pelo mesmo validador determinístico

Opções:
  --root <dir>             Diretório de memória (default: .agent/memory)
  --classes r,ap,con,adr   Classes alvo (default: todas)
  --only ID1,ID2           Restringe a IDs específicos
  --limit N                Limite de itens processados no --sync
  --model <name>           Modelo Ollama (default: gemma4:12b-mlx)
  --ollama-url <url>       URL do Ollama (default: http://127.0.0.1:11434)
  --json                   Saída estruturada em JSON`);
      process.exit(0);
    } else {
      throw new Error(`Argumento desconhecido: ${arg}`);
    }
  }

  return opts;
}

function readApplyJsonInput(target) {
  const raw = target === '-' ? fs.readFileSync(0, 'utf8') : fs.readFileSync(target, 'utf8');
  const parsed = JSON.parse(raw);
  if (Array.isArray(parsed)) return parsed;
  if (parsed && Array.isArray(parsed.cards)) return parsed.cards;
  throw new Error('--apply-json espera array JSON ou objeto { cards: [...] }');
}

async function main() {
  let opts;
  try {
    opts = parseCliArgs(process.argv.slice(2));
  } catch (err) {
    console.error(`[review-cards] erro de uso: ${err.message}`);
    process.exit(2);
  }

  const hasAction = opts.check || opts.sync || opts.prune || opts.stampHashes || opts.applyJson !== null;
  if (!hasAction) opts.check = true;

  const memoryRoot = path.resolve(opts.root);
  if (!fs.existsSync(memoryRoot)) {
    console.error(`[review-cards] diretório inexistente: ${memoryRoot}`);
    process.exit(2);
  }

  let sidecar;
  try {
    sidecar = readSidecar(memoryRoot);
  } catch (err) {
    console.error(`[review-cards] ${err.message}`);
    process.exit(2);
  }

  const scan = scanMemory(memoryRoot, opts.classes);
  const drift = computeDrift(scan, sidecar.data, opts.classes, opts.only);

  // --apply-json (fail-closed atômico)
  if (opts.applyJson !== null) {
    let entries;
    try {
      entries = readApplyJsonInput(opts.applyJson);
    } catch (err) {
      console.error(`[review-cards] erro ao ler --apply-json: ${err.message}`);
      process.exit(2);
    }

    const validated = [];
    const failures = [];
    for (const rawEntry of entries) {
      const id = normField(rawEntry?.id);
      const item = scan.active.get(id);
      if (!item) {
        failures.push({ id: id || '<sem-id>', errors: ['id_ausente_ou_inativo_na_memoria'] });
        continue;
      }
      const res = validateCard(rawEntry, item);
      if (!res.ok) {
        failures.push({ id, errors: res.errors });
      } else {
        validated.push({ item, res });
      }
    }

    if (failures.length > 0) {
      if (opts.json) {
        console.log(JSON.stringify({ ok: false, applied: 0, failures }, null, 2));
      } else {
        console.error(`[review-cards] --apply-json REJEITADO (${failures.length} falha(s); nenhum card gravado):`);
        for (const f of failures) console.error(`  - ${f.id}: ${f.errors.join('; ')}`);
      }
      process.exit(1);
    }

    for (const { item, res } of validated) {
      sidecar.data.cards[item.id] = res.rendered;
      sidecar.data.source_hashes[item.id] = item.sourceHash;
    }
    sidecar.data.prompt_version = PROMPT_VERSION;
    if (!sidecar.data.model) sidecar.data.model = 'manual/apply-json';
    writeSidecarAtomic(memoryRoot, sidecar.data);

    if (opts.json) {
      console.log(JSON.stringify({ ok: true, applied: validated.length, ids: validated.map((v) => v.item.id) }, null, 2));
    } else {
      console.log(`[review-cards] applied=${validated.length} card(s) -> ${sidecar.sidecarPath}`);
    }
    process.exit(0);
  }

  // --stamp-hashes
  if (opts.stampHashes) {
    let stamped = 0;
    for (const [id, item] of scan.active.entries()) {
      if (opts.only && !opts.only.has(id)) continue;
      if (typeof sidecar.data.cards[id] === 'string' && !sidecar.data.source_hashes[id]) {
        sidecar.data.source_hashes[id] = item.sourceHash;
        stamped += 1;
      }
    }
    if (stamped > 0 || !sidecar.exists) {
      writeSidecarAtomic(memoryRoot, sidecar.data);
    }
    if (opts.json) {
      console.log(JSON.stringify({ ok: true, stamped }, null, 2));
    } else {
      console.log(`[review-cards] stamped=${stamped} hash(es) sem chamar LLM`);
    }
    if (!opts.prune && !opts.sync && !opts.check) process.exit(0);
  }

  // --prune
  let prunedIds = [];
  if (opts.prune) {
    for (const id of drift.orphan) {
      delete sidecar.data.cards[id];
      delete sidecar.data.source_hashes[id];
      prunedIds.push(id);
    }
    if (prunedIds.length > 0) {
      writeSidecarAtomic(memoryRoot, sidecar.data);
    }
    if (!opts.sync && !opts.check) {
      if (opts.json) {
        console.log(JSON.stringify({ ok: true, pruned: prunedIds.length, ids: prunedIds }, null, 2));
      } else {
        console.log(`[review-cards] pruned=${prunedIds.length} órfão(s)${prunedIds.length ? `: ${prunedIds.join(', ')}` : ''}`);
      }
      process.exit(0);
    }
  }

  // --sync
  if (opts.sync) {
    let pending = [...drift.missing, ...drift.stale];
    if (opts.limit !== null) pending = pending.slice(0, opts.limit);

    if (pending.length === 0) {
      if (opts.json) {
        console.log(JSON.stringify({ ok: true, generated: 0, updated: 0, pruned: prunedIds.length, failed: [] }, null, 2));
      } else {
        console.log(`[review-cards] em dia (0 pendentes, pruned=${prunedIds.length})`);
      }
      process.exit(0);
    }

    const alive = await checkOllamaAlive(opts.ollamaUrl);
    if (!alive) {
      const hint = pending.length <= 5
        ? 'Delta <= 5: gere os cards no schema e aplique via --apply-json.'
        : 'Suba o Ollama local ou rode em lotes com --limit.';
      if (opts.json) {
        console.log(JSON.stringify({ ok: false, reason: 'ollama_offline', pending, pruned: prunedIds.length, hint }, null, 2));
      } else {
        console.error(`[review-cards] Ollama offline em ${opts.ollamaUrl} — ${pending.length} pendente(s): ${pending.join(', ')}`);
        console.error(`[review-cards] ${hint}`);
      }
      process.exit(3);
    }

    let generated = 0;
    let updated = 0;
    const failed = [];
    const missingSet = new Set(drift.missing);

    for (const id of pending) {
      const item = scan.active.get(id);
      const res = await generateCardWithRetry(item, { ollamaUrl: opts.ollamaUrl, model: opts.model });
      if (res.ok) {
        sidecar.data.cards[id] = res.validation.rendered;
        sidecar.data.source_hashes[id] = item.sourceHash;
        sidecar.data.model = opts.model;
        sidecar.data.prompt_version = PROMPT_VERSION;
        writeSidecarAtomic(memoryRoot, sidecar.data);
        if (missingSet.has(id)) generated += 1;
        else updated += 1;
      } else {
        failed.push({ id, errors: res.validation?.errors || ['falha_desconhecida'] });
      }
    }

    if (opts.json) {
      console.log(JSON.stringify({ ok: failed.length === 0, generated, updated, pruned: prunedIds.length, failed }, null, 2));
    } else {
      console.log(`[review-cards] sync: generated=${generated} updated=${updated} pruned=${prunedIds.length} failed=${failed.length}`);
      for (const f of failed) console.error(`  - FAIL ${f.id}: ${f.errors.join('; ')}`);
    }
    process.exit(failed.length === 0 ? 0 : 1);
  }

  // --check
  const hasDrift = drift.missing.length > 0 || drift.stale.length > 0 || drift.orphan.length > 0;
  if (opts.json) {
    console.log(JSON.stringify({
      ok: !hasDrift,
      active_count: scan.active.size,
      missing: drift.missing,
      stale: drift.stale,
      unhashed: drift.unhashed,
      orphan: drift.orphan,
    }, null, 2));
  } else {
    console.log(
      `[review-cards] active=${scan.active.size} missing=${drift.missing.length} stale=${drift.stale.length} orphan=${drift.orphan.length} unhashed=${drift.unhashed.length}`
    );
    if (drift.missing.length) console.log(`  missing: ${drift.missing.join(', ')}`);
    if (drift.stale.length) console.log(`  stale:   ${drift.stale.join(', ')}`);
    if (drift.orphan.length) console.log(`  orphan:  ${drift.orphan.join(', ')}`);
    if (drift.unhashed.length) {
      console.log(`  ⚠ unhashed=${drift.unhashed.length} (rode --stamp-hashes para selar sem chamar LLM)`);
    }
  }
  process.exit(hasDrift ? 1 : 0);
}

function isEntrypoint(argv1) {
  if (!argv1) return false;
  try {
    return import.meta.url === pathToFileURL(fs.realpathSync(argv1)).href;
  } catch {
    return import.meta.url === pathToFileURL(argv1).href;
  }
}

if (isEntrypoint(process.argv[1])) {
  main().catch((err) => {
    console.error(`[review-cards] fatal: ${err.message}`);
    process.exit(2);
  });
}
