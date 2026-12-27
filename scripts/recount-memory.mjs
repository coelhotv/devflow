#!/usr/bin/env node
/**
 * recount-memory.mjs — Generic, zero-dependency memory lifecycle counter for DEVFLOW.
 *
 * Scans `.agent/memory/journal/*.jsonl` and optional `git log --oneline` for citations
 * of memory IDs (R-NNN, AP-NNN, ADR-NNN, CON-NNN), supporting Distillation (D2/D3)
 * and duplicate-class search (C5 step 1).
 *
 * Fail-open: exits 0 with an informative message when `.agent/memory/` is absent.
 *
 * Usage:
 *   node scripts/recount-memory.mjs --report [--repo <dir>]
 *   node scripts/recount-memory.mjs --skills-layer --k <N> [--diff-against <file>] [--repo <dir>]
 *   node scripts/recount-memory.mjs --find-similar "<query>" [--repo <dir>]
 */
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';

const ID_RE = /\b((?:R|AP|ADR|CON)-\d{3,})\b/g;

function parseArgs(argv) {
  const opts = {
    report: false,
    skillsLayer: false,
    k: 12,
    diffAgainst: null,
    findSimilar: null,
    repo: process.cwd(),
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--report') opts.report = true;
    else if (a === '--skills-layer') opts.skillsLayer = true;
    else if (a === '--k' && i + 1 < argv.length) {
      const n = Number.parseInt(argv[++i], 10);
      if (Number.isFinite(n) && n > 0) opts.k = n;
    } else if (a === '--diff-against' && i + 1 < argv.length) {
      opts.diffAgainst = argv[++i];
    } else if (a === '--find-similar' && i + 1 < argv.length) {
      opts.findSimilar = argv[++i];
    } else if (a === '--repo' && i + 1 < argv.length) {
      opts.repo = path.resolve(argv[++i]);
    } else if (a === '-h' || a === '--help') {
      process.stdout.write(
        'Usage: node scripts/recount-memory.mjs [--report | --skills-layer --k <N> [--diff-against <file>] | --find-similar "<query>"] [--repo <dir>]\n',
      );
      process.exit(0);
    }
  }
  if (!opts.report && !opts.skillsLayer && opts.findSimilar === null) {
    opts.report = true;
  }
  return opts;
}

function readText(filePath) {
  try {
    return fs.readFileSync(filePath, 'utf8');
  } catch {
    return '';
  }
}

function tokenize(text) {
  const stop = new Set([
    'the', 'and', 'for', 'with', 'that', 'this', 'from', 'into', 'when', 'must',
    'not', 'are', 'was', 'were', 'has', 'have', 'had', 'will', 'can', 'should',
  ]);
  const tokens = new Set();
  const re = /[A-Za-z][A-Za-z0-9_-]{2,}/g;
  let m;
  while ((m = re.exec(text)) !== null) {
    const t = m[0].toLowerCase();
    if (!stop.has(t)) tokens.add(t);
  }
  return tokens;
}

function loadCatalog(memDir) {
  const indexFiles = [
    'RULES_INDEX.md',
    'ANTI_PATTERNS_INDEX.md',
    'DECISIONS_INDEX.md',
    'CONTRACTS_INDEX.md',
  ];
  const entries = new Map();
  for (const name of indexFiles) {
    const content = readText(path.join(memDir, name));
    for (const line of content.split(/\r?\n/)) {
      const trimmed = line.trim();
      if (!trimmed.startsWith('|')) continue;
      const cols = trimmed.split('|').slice(1, -1).map((c) => c.trim());
      if (cols.length < 2) continue;
      const m = cols[0].match(/\b((?:R|AP|ADR|CON)-\d{3,})\b/);
      if (!m) continue;
      const id = m[1];
      const normCells = cols.map((c) => c.replace(/[`*_]/g, '').trim().toLowerCase());
      const layer = normCells.includes('hot') ? 'hot' : normCells.includes('cold') ? 'cold' : 'warm';
      let status = 'active';
      if (normCells.includes('archived')) status = 'archived';
      else if (normCells.includes('superseded')) status = 'superseded';
      else if (normCells.includes('deprecated')) status = 'deprecated';
      const title = cols.slice(1).join(' | ');
      entries.set(id, {
        id,
        layer,
        status,
        title,
        incident_count: 0,
        last_referenced: null,
      });
    }
  }
  return entries;
}

function recordCitation(entries, id, dateStr) {
  const item = entries.get(id);
  if (!item) return;
  item.incident_count += 1;
  if (dateStr && (!item.last_referenced || dateStr > item.last_referenced)) {
    item.last_referenced = dateStr;
  }
}

function scanJournals(memDir, entries) {
  const jDir = path.join(memDir, 'journal');
  if (!fs.existsSync(jDir)) return;
  let files = [];
  try {
    files = fs.readdirSync(jDir).filter((f) => f.endsWith('.jsonl'));
  } catch {
    return;
  }
  for (const file of files) {
    const raw = readText(path.join(jDir, file));
    for (const line of raw.split(/\r?\n/)) {
      if (!line.trim()) continue;
      let dateStr = null;
      try {
        const obj = JSON.parse(line);
        if (typeof obj.date === 'string') dateStr = obj.date.slice(0, 10);
        else if (typeof obj.timestamp === 'string') dateStr = obj.timestamp.slice(0, 10);
      } catch {
        // tolerate non-JSON lines when scanning citations
      }
      const seen = new Set();
      let m;
      ID_RE.lastIndex = 0;
      while ((m = ID_RE.exec(line)) !== null) {
        const id = m[1];
        if (!seen.has(id)) {
          seen.add(id);
          recordCitation(entries, id, dateStr);
        }
      }
    }
  }
}

function scanGitLog(repo, entries) {
  try {
    const out = execFileSync(
      'git',
      ['-C', repo, 'log', '--format=%cs %s', '-n', '500'],
      { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] },
    );
    for (const line of out.split(/\r?\n/)) {
      if (!line.trim()) continue;
      const dateStr = line.slice(0, 10);
      const seen = new Set();
      let m;
      ID_RE.lastIndex = 0;
      while ((m = ID_RE.exec(line)) !== null) {
        const id = m[1];
        if (!seen.has(id)) {
          seen.add(id);
          recordCitation(entries, id, dateStr);
        }
      }
    }
  } catch {
    // not a git repo or git unavailable — ignore gracefully
  }
}

function main() {
  const opts = parseArgs(process.argv.slice(2));
  const memDir = path.join(opts.repo, '.agent', 'memory');
  if (!fs.existsSync(memDir)) {
    process.stdout.write(`recount-memory: no .agent/memory found in ${opts.repo}\n`);
    process.exit(0);
  }

  const entries = loadCatalog(memDir);
  if (entries.size === 0) {
    process.stdout.write('recount-memory: no indexed memory items found.\n');
    process.exit(0);
  }

  if (opts.findSimilar !== null) {
    const qTokens = tokenize(opts.findSimilar);
    const ranked = [];
    for (const item of entries.values()) {
      const iTokens = tokenize(`${item.id} ${item.title}`);
      let hits = 0;
      for (const t of qTokens) {
        if (iTokens.has(t)) hits += 1;
      }
      if (hits > 0) ranked.push({ item, hits });
    }
    ranked.sort((a, b) => b.hits - a.hits || a.item.id.localeCompare(b.item.id));
    if (ranked.length === 0) {
      process.stdout.write('No similar memories found.\n');
      process.exit(0);
    }
    for (const { item, hits } of ranked.slice(0, 10)) {
      process.stdout.write(`${item.id}\tscore=${hits}\t${item.status}\t${item.title}\n`);
    }
    process.exit(0);
  }

  scanJournals(memDir, entries);
  scanGitLog(opts.repo, entries);

  const sorted = [...entries.values()].sort(
    (a, b) => b.incident_count - a.incident_count || a.id.localeCompare(b.id),
  );

  if (opts.skillsLayer) {
    const active = sorted.filter((e) => e.status === 'active');
    const topK = active.slice(0, opts.k);
    const topIds = new Set(topK.map((e) => e.id));

    if (opts.diffAgainst) {
      const targetPath = path.resolve(opts.repo, opts.diffAgainst);
      const targetText = readText(targetPath);
      const cited = new Set();
      let m;
      ID_RE.lastIndex = 0;
      while ((m = ID_RE.exec(targetText)) !== null) cited.add(m[1]);

      const promote = topK.filter((e) => !cited.has(e.id)).map((e) => `${e.id} (incidents=${e.incident_count})`);
      const demote = [...cited].filter((id) => !topIds.has(id) && entries.has(id)).sort();
      const keep = topK.filter((e) => cited.has(e.id)).map((e) => e.id);

      process.stdout.write(`PROMOTE: ${promote.length ? promote.join(', ') : 'none'}\n`);
      process.stdout.write(`DEMOTE: ${demote.length ? demote.join(', ') : 'none'}\n`);
      process.stdout.write(`KEEP: ${keep.length ? keep.join(', ') : 'none'}\n`);
      process.exit(0);
    }

    for (const e of topK) {
      process.stdout.write(`${e.id}\t${e.incident_count}\t${e.layer}\t${e.last_referenced || 'never'}\n`);
    }
    process.exit(0);
  }

  process.stdout.write('id | layer | status | incident_count | last_referenced\n');
  process.stdout.write('---|-------|--------|----------------|----------------\n');
  for (const e of sorted) {
    process.stdout.write(
      `${e.id} | ${e.layer} | ${e.status} | ${e.incident_count} | ${e.last_referenced || 'never'}\n`,
    );
  }
}

main();
