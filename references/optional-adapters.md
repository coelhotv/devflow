# Optional Project Adapters

DEVFLOW ships **built-in generic scripts** under `<devflow-root>/scripts/` so core workflows work out-of-the-box on any repository:

| Built-in Script | Purpose | Override |
|---|---|---|
| `scripts/select-rules.mjs` | Selects the top relevant `R-NNN` / `AP-NNN` items for a diff or path list (reads `.agent/memory/review_cards.json` when present, falling back to Markdown indexes). | Project-local `scripts/select-rules.mjs` or `RC6_SELECTOR_SCRIPT` |
| `scripts/recount-memory.mjs` | Computes `incident_count` and `last_referenced` from `.agent/memory/journal/*.jsonl` + `git log`, supports `--report`, `--skills-layer --k <N> [--diff-against <file>]`, and `--find-similar "<query>"`. | Project-local `scripts/recount-memory.mjs` |
| `scripts/review-cards.mjs` | Generates/validates compact Review Cards (`review_cards.json`) via local Ollama. | `RC6_CARDS_MODEL`, `RC6_OLLAMA_URL` |

## Optional Project-Local Adapters (Not Required)

Larger projects may provide optional local adapters or configuration files. When absent, DEVFLOW **fails open** and falls back to plain Markdown / `grep` / `git`:

| Adapter / Config | Expected Contract | Fallback When Absent |
|---|---|---|
| `scripts/compile-memory-index.mjs` | `--check` exits `0` when compiled indexes are fresh, non-zero when stale; re-run without `--check` to rebuild. | Edit `*_INDEX.md` directly under `.agent/sessions/.lock`. |
| `scripts/migrate-memory-frontmatter.mjs` | `--lifecycle --apply` writes recomputed lifecycle fields (`incident_count`, `last_referenced`) back to Markdown YAML frontmatter. | Use `recount-memory.mjs --report` read-only output during Distillation. |
| `scripts/specs-board.mjs` | Generates/checks the spec tracking board under `plans/specs/`. | Maintain `plans/specs/README.md` manually. |
| `scripts/attempts.mjs` | `--add '<json>'` appends reverted attempts; `--check` validates `.agent/memory/attempts.jsonl`. | Append one valid JSONL line directly to `.agent/memory/attempts.jsonl`. |
| `.agent/graph-aliases.json` | Optional JSON for `rc6_graph_context.py`: `{"packages": {"@scope/pkg": "packages/pkg/src"}, "scopes": {"apps/web/": {"@": "apps/web/src"}}}`. | Dynamic discovery from `tsconfig.json` `compilerOptions.paths` and workspace `package.json` manifests. |
| `.agent/packs.json` | Optional custom path-to-pack mapping for project-specific memory taxonomy. | Built-in generic path heuristics in `scripts/ai-review.sh`. |
