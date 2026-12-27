#!/usr/bin/env node
/**
 * select-rules.mjs — Generic, zero-dependency rule & anti-pattern selector for DEVFLOW.
 *
 * Selects the most relevant R-NNN / AP-NNN entries for a given diff or path list.
 * Prefers `.agent/memory/review_cards.json` when `--format card` is requested and
 * falls back cleanly to `.agent/memory/RULES_INDEX.md` + `ANTI_PATTERNS_INDEX.md`
 * (and detail Markdown files for `--format full`).
 *
 * Fail-open: exits 0 with empty stdout if `.agent/memory/` is absent.
 *
 * Usage:
 *   node scripts/select-rules.mjs [--diff-file <path>] [--paths <p1 ...>]
 *        [--related-paths <p1 ...>] [--format card|full] [--limit <N>] [--repo <dir>]
 */
import fs from 'node:fs';
import path from 'node:path';

function parseArgs(argv) {
  const opts = {
    diffFile: null,
    paths: [],
    relatedPaths: [],
    format: 'card',
    limit: 10,
    repo: process.cwd(),
  };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--diff-file' && i + 1 < argv.length) {
      opts.diffFile = argv[++i];
    } else if (a === '--format' && i + 1 < argv.length) {
      opts.format = argv[++i];
    } else if (a === '--limit' && i + 1 < argv.length) {
      const n = Number.parseInt(argv[++i], 10);
      if (Number.isFinite(n) && n > 0) opts.limit = n;
    } else if (a === '--repo' && i + 1 < argv.length) {
      opts.repo = path.resolve(argv[++i]);
    } else if (a === '--paths') {
      while (i + 1 < argv.length && !argv[i + 1].startsWith('--')) {
        opts.paths.push(argv[++i]);
      }
    } else if (a === '--related-paths') {
      while (i + 1 < argv.length && !argv[i + 1].startsWith('--')) {
        opts.relatedPaths.push(argv[++i]);
      }
    } else if (a === '-h' || a === '--help') {
      process.stdout.write(
        'Usage: node scripts/select-rules.mjs [--diff-file <p>] [--paths <p...>] [--related-paths <p...>] [--format card|full] [--limit <N>] [--repo <dir>]\n',
      );
      process.exit(0);
    }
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
    'all', 'any', 'use', 'src', 'apps', 'packages', 'index', 'test', 'spec',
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

function extractFromDiff(diffText) {
  const files = new Set();
  const addedTokens = new Set();
  for (const line of diffText.split(/\r?\n/)) {
    if (line.startsWith('+++ b/')) {
      files.add(line.slice(6).trim());
    } else if (line.startsWith('diff --git ')) {
      const m = line.match(/b\/(.+)$/);
      if (m) files.add(m[1].trim());
    } else if (line.startsWith('+') && !line.startsWith('+++')) {
      for (const t of tokenize(line.slice(1))) addedTokens.add(t);
    }
  }
  return { files: [...files], tokens: addedTokens };
}

function inferCategories(filePaths) {
  const cats = new Set();
  for (const p of filePaths) {
    const s = p.toLowerCase();
    if (/(schema|service|model|repo|sql|migration|database|supabase|types)/.test(s)) cats.add('data_and_schema');
    if (/(component|view|hook|modal|page|layout|\.tsx$|\.jsx$|\.css$)/.test(s)) cats.add('react_and_ui');
    if (/(mobile|ios|android|\.kt$|\.kts$|\.swift$)/.test(s)) cats.add('mobile_and_platform');
    if (/(^api\/|workflow|github|docker|terraform|deploy|ci\/|infra)/.test(s)) cats.add('infra_and_deploy');
    if (/(test|spec|__tests__|__mocks__|fixture|jest|vitest|playwright)/.test(s)) cats.add('process_and_testing');
  }
  return cats;
}

function parseIndexMarkdown(text, kind) {
  const items = [];
  for (const line of text.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (!trimmed.startsWith('|')) continue;
    const cols = trimmed.split('|').slice(1, -1).map((c) => c.trim());
    if (cols.length < 2) continue;
    const idMatch = cols[0].match(/\b((?:R|AP)-\d{3,})\b/);
    if (!idMatch) continue;
    const id = idMatch[1];
    const normCells = cols.map((c) => c.replace(/[`*_]/g, '').trim().toLowerCase());
    if (normCells.some((c) => /^(archived|superseded|deprecated)$/.test(c))) continue;
    const linkMatch = trimmed.match(/\(([^)]+\.md)\)/);
    const relPath = linkMatch ? linkMatch[1].replace(/^\.\//, '') : null;
    let category = '';
    if (relPath) {
      const catMatch = relPath.match(/(?:rules|anti-patterns)\/([^/]+)\//);
      if (catMatch) category = catMatch[1];
    }
    const layer = normCells.includes('hot') ? 'hot' : normCells.includes('cold') ? 'cold' : 'warm';
    const summary = cols.slice(1).join(' | ');
    items.push({
      id,
      kind,
      category,
      layer,
      relPath,
      summary,
      tokens: tokenize(`${id} ${category} ${summary}`),
    });
  }
  return items;
}

function loadCards(memDir) {
  const cardsPath = path.join(memDir, 'review_cards.json');
  if (!fs.existsSync(cardsPath)) return {};
  try {
    const raw = JSON.parse(fs.readFileSync(cardsPath, 'utf8'));
    if (raw && typeof raw === 'object' && raw.cards && typeof raw.cards === 'object') {
      return raw.cards;
    }
    return raw && typeof raw === 'object' ? raw : {};
  } catch {
    return {};
  }
}

function formatCardText(id, card, fallbackSummary) {
  if (!card || typeof card !== 'object') {
    return `### ${id}\n${fallbackSummary}`;
  }
  if (typeof card.text === 'string' && card.text.trim()) {
    return `### ${id}\n${card.text.trim()}`;
  }
  const parts = [];
  if (card.when) parts.push(`when: ${card.when}`);
  if (card.inv) parts.push(`inv: ${card.inv}`);
  if (card.bad && card.fix) parts.push(`bad -> fix: ${card.bad} -> ${card.fix}`);
  else if (card.rule) parts.push(`rule: ${card.rule}`);
  else if (card.summary) parts.push(card.summary);
  const body = parts.length > 0 ? parts.join(' | ') : fallbackSummary;
  return `### ${id}\n${body}`;
}

function scoreItem(item, primaryPaths, relatedPaths, cats, diffTokens, card) {
  let score = 0;
  if (item.layer === 'hot') score += 3;
  else if (item.layer === 'warm') score += 1;
  else score -= 1;

  if (item.category && cats.has(item.category)) score += 4;

  const itemTokens = new Set(item.tokens);
  if (card && typeof card === 'object') {
    for (const t of tokenize(JSON.stringify(card))) itemTokens.add(t);
  }

  let tokenHits = 0;
  for (const t of diffTokens) {
    if (itemTokens.has(t)) tokenHits++;
  }
  score += Math.min(tokenHits, 8);

  const primaryStr = primaryPaths.join(' ').toLowerCase();
  const relStr = relatedPaths.join(' ').toLowerCase();
  for (const t of itemTokens) {
    if (t.length >= 4 && primaryStr.includes(t)) score += 2;
    else if (t.length >= 4 && relStr.includes(t)) score += 1;
  }

  return score;
}

function main() {
  const opts = parseArgs(process.argv.slice(2));
  const memDir = path.join(opts.repo, '.agent', 'memory');
  if (!fs.existsSync(memDir)) process.exit(0);

  const diffInfo = opts.diffFile ? extractFromDiff(readText(opts.diffFile)) : { files: [], tokens: new Set() };
  const primaryPaths = [...new Set([...opts.paths, ...diffInfo.files])];
  const relatedPaths = [...new Set(opts.relatedPaths)];
  const allPaths = [...primaryPaths, ...relatedPaths];
  const cats = inferCategories(allPaths);

  const allTokens = new Set(diffInfo.tokens);
  for (const p of allPaths) {
    for (const t of tokenize(p.replace(/[/_.-]+/g, ' '))) allTokens.add(t);
  }

  const rules = parseIndexMarkdown(readText(path.join(memDir, 'RULES_INDEX.md')), 'rule');
  const aps = parseIndexMarkdown(readText(path.join(memDir, 'ANTI_PATTERNS_INDEX.md')), 'anti-pattern');
  const cards = loadCards(memDir);

  const candidates = [];
  const seen = new Set();
  for (const item of [...rules, ...aps]) {
    if (seen.has(item.id)) continue;
    seen.add(item.id);
    const card = cards[item.id] || null;
    const score = scoreItem(item, primaryPaths, relatedPaths, cats, allTokens, card);
    if (score > 0 || item.layer === 'hot') {
      candidates.push({ item, card, score });
    }
  }

  candidates.sort((a, b) => b.score - a.score || a.item.id.localeCompare(b.item.id));
  const selected = candidates.slice(0, opts.limit);

  if (selected.length === 0) process.exit(0);

  const out = [];
  for (const { item, card } of selected) {
    if (opts.format === 'full' && item.relPath) {
      const fullPath = path.join(memDir, item.relPath);
      const body = readText(fullPath).trim();
      if (body) {
        out.push(`### ${item.id}\n${body}`);
        continue;
      }
    }
    out.push(formatCardText(item.id, card, item.summary));
  }

  process.stdout.write(out.join('\n\n') + '\n');
}

main();
