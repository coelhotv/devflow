#!/usr/bin/env bash
# generic-scripts.test.sh — offline tests for zero-dep Node 22 scripts:
#   - scripts/select-rules.mjs
#   - scripts/recount-memory.mjs
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SELECT="$ROOT/scripts/select-rules.mjs"
RECOUNT="$ROOT/scripts/recount-memory.mjs"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

pass=0
fail=0

ok() {
  printf '  ok   %s\n' "$1"
  pass=$((pass + 1))
}

bad() {
  printf '  FAIL %s\n' "$1"
  fail=$((fail + 1))
}

assert_eq() {
  local name="$1" expected="$2" actual="$3"
  if [ "$expected" = "$actual" ]; then
    ok "$name"
  else
    bad "$name (expected: '$expected', got: '$actual')"
  fi
}

assert_contains() {
  local name="$1" needle="$2" haystack="$3"
  if printf '%s' "$haystack" | grep -qF -- "$needle"; then
    ok "$name"
  else
    bad "$name (missing '$needle')"
    printf '%s\n' "$haystack" | sed 's/^/       | /'
  fi
}

assert_not_contains() {
  local name="$1" needle="$2" haystack="$3"
  if ! printf '%s' "$haystack" | grep -qF -- "$needle"; then
    ok "$name"
  else
    bad "$name (unexpected '$needle')"
    printf '%s\n' "$haystack" | sed 's/^/       | /'
  fi
}

# ---------------------------------------------------------------------------
# 1 & 3. Fail-open when .agent/memory is absent
# ---------------------------------------------------------------------------
EMPTY_REPO="$T/empty-repo"
mkdir -p "$EMPTY_REPO"

out="$(node "$SELECT" --repo "$EMPTY_REPO" --paths src/index.ts 2>&1)"
rc=$?
assert_eq "1a. select-rules fail-open exit 0 without .agent/memory" "0" "$rc"
assert_eq "1b. select-rules fail-open empty stdout without .agent/memory" "" "$out"

out="$(node "$RECOUNT" --report --repo "$EMPTY_REPO" 2>&1)"
rc=$?
assert_eq "3. recount-memory fail-open exit 0 without .agent/memory" "0" "$rc"

# ---------------------------------------------------------------------------
# Build synthetic .agent/memory fixture + offline git repo
# ---------------------------------------------------------------------------
REPO="$T/repo"
MEM="$REPO/.agent/memory"
mkdir -p "$MEM/rules/data_and_schema" "$MEM/anti-patterns/data_and_schema" "$MEM/rules/react_and_ui" "$MEM/journal"

cat > "$MEM/RULES_INDEX.md" <<'EOF'
# Rules Index
| ID | Layer | Summary |
|---|---|---|
| [R-001](rules/data_and_schema/r-001.md) | hot | Validate supabase migration schema before deploy |
| [R-002](rules/react_and_ui/r-002.md) | warm | Debounce modal search input handler in component |
| [R-003](rules/data_and_schema/r-003.md) | cold | Archive legacy database dump scripts |
| [R-004](rules/react_and_ui/r-004.md) | warm deprecated | Old focus ring rule |
| [R-099](rules/infra_and_deploy/r-099.md) | warm | Avoid deprecated fetch on cold start |
EOF

cat > "$MEM/ANTI_PATTERNS_INDEX.md" <<'EOF'
# Anti-Patterns Index
| ID | Layer | Summary |
|---|---|---|
| [AP-001](anti-patterns/data_and_schema/ap-001.md) | warm | Skipping migration rollback script on table drop |
EOF

cat > "$MEM/rules/data_and_schema/r-001.md" <<'EOF'
# R-001: Validate supabase migration schema before deploy
FULL_DETAIL_MARKER_R001: Always run dry-run SQL verification before applying migrations.
EOF

cat > "$MEM/rules/react_and_ui/r-002.md" <<'EOF'
# R-002: Debounce modal search input handler
FULL_DETAIL_MARKER_R002: Debounce user typing in modal search components.
EOF

cat > "$MEM/anti-patterns/data_and_schema/ap-001.md" <<'EOF'
# AP-001: Skipping migration rollback script
FULL_DETAIL_MARKER_AP001: Never drop columns without a reversible down migration.
EOF

cat > "$MEM/review_cards.json" <<'EOF'
{
  "cards": {
    "R-001": {
      "when": "editing sql migration or supabase schema",
      "inv": "CARD_INV_R001 validate schema before deploy",
      "bad": "apply unverified DDL",
      "fix": "run migration check first"
    },
    "R-002": {
      "text": "CARD_TEXT_R002 debounce modal search handler"
    },
    "AP-001": {
      "when": "dropping database column",
      "rule": "CARD_RULE_AP001 include reversible rollback"
    }
  }
}
EOF

cat > "$T/sample.diff" <<'EOF'
diff --git a/db/migrations/001_init.sql b/db/migrations/001_init.sql
+++ b/db/migrations/001_init.sql
+ALTER TABLE users ADD COLUMN role text;
+CREATE INDEX idx_users_role ON users(role);
EOF

# ---------------------------------------------------------------------------
# 2. select-rules.mjs (--diff-file, --paths, --related-paths, --limit, card/full)
# ---------------------------------------------------------------------------
card_out="$(node "$SELECT" \
  --repo "$REPO" \
  --diff-file "$T/sample.diff" \
  --paths "src/services/userSchema.ts" \
  --related-paths "src/components/UserModal.tsx" \
  --limit 2 \
  --format card)"
rc=$?
assert_eq "2a. select-rules --format card exit 0" "0" "$rc"
assert_contains "2b. select-rules --format card reads review_cards.json R-001" "CARD_INV_R001" "$card_out"
card_headers="$(printf '%s\n' "$card_out" | grep -c '^### ')"
assert_eq "2c. select-rules --limit 2 caps output to 2 items" "2" "$card_headers"

# Verify --related-paths boosts react_and_ui card R-002 when limit allows
rel_out="$(node "$SELECT" \
  --repo "$REPO" \
  --paths "README.md" \
  --related-paths "src/components/SearchModal.tsx" \
  --limit 3 \
  --format card)"
assert_contains "2d. select-rules --related-paths selects R-002 card" "CARD_TEXT_R002" "$rel_out"

# Verify --format full reads synthetic detail .md file
full_out="$(node "$SELECT" \
  --repo "$REPO" \
  --diff-file "$T/sample.diff" \
  --paths "src/services/userSchema.ts" \
  --limit 1 \
  --format full)"
rc=$?
assert_eq "2e. select-rules --format full exit 0" "0" "$rc"
assert_contains "2f. select-rules --format full reads detail .md" "FULL_DETAIL_MARKER_R001" "$full_out"
assert_not_contains "2g. select-rules --limit 1 excludes second item" "### AP-001" "$full_out"

# Verify active rule whose description mentions "deprecated" and "cold start" is not dropped
cold_start_out="$(node "$SELECT" \
  --repo "$REPO" \
  --paths "src/cold-start-fetch.ts" \
  --limit 5 \
  --format card)"
rc=$?
assert_eq "2h. select-rules cold-start path exit 0" "0" "$rc"
assert_contains "2i. select-rules does not drop active R-099 mentioning deprecated/cold start" "### R-099" "$cold_start_out"

# ---------------------------------------------------------------------------
# 4. recount-memory.mjs --report (journal/2026-W52.jsonl + git commit)
# ---------------------------------------------------------------------------
cat > "$MEM/journal/2026-W52.jsonl" <<'EOF'
{"date":"2026-12-21","note":"Verified R-001 and AP-001 during migration review"}
{"timestamp":"2026-12-22T10:00:00Z","note":"Caught AP-001 again before drop"}
{"date":"2026-12-23","note":"Checked R-001 schema rule"}
{"date":"2026-12-24","note":"Fixed R-002 modal search"}
EOF

git -C "$REPO" init -q
git -C "$REPO" config user.email "test@devflow.local"
git -C "$REPO" config user.name "devflow-test"
printf '# Project\nAlways follow R-001 and R-002.\n' > "$REPO/CLAUDE.md"
git -C "$REPO" add CLAUDE.md
git -C "$REPO" commit -qm "fix(db): enforce R-001 migration check"

report_out="$(node "$RECOUNT" --report --repo "$REPO")"
rc=$?
assert_eq "4a. recount-memory --report exit 0" "0" "$rc"
assert_contains "4b. recount-memory --report includes header" "id | layer | status | incident_count | last_referenced" "$report_out"
# R-001: 2 journal citations + 1 git commit = 3
assert_contains "4c. recount-memory --report counts R-001 journal+git (3)" "R-001 | hot | active | 3 |" "$report_out"
# AP-001: 2 journal citations
assert_contains "4d. recount-memory --report counts AP-001 journal (2)" "AP-001 | warm | active | 2 | 2026-12-22" "$report_out"
# R-002: 1 journal citation
assert_contains "4e. recount-memory --report counts R-002 journal (1)" "R-002 | warm | active | 1 | 2026-12-24" "$report_out"
# R-003: 0 citations -> never
assert_contains "4f. recount-memory --report marks uncited R-003 as never" "R-003 | cold | active | 0 | never" "$report_out"
# R-099: description mentions "deprecated" and "cold start" -> must stay warm | active
assert_contains "4g. recount-memory --report keeps R-099 warm active (not cold/deprecated)" "R-099 | warm | active |" "$report_out"

# ---------------------------------------------------------------------------
# 5. recount-memory.mjs --skills-layer --k 2 --diff-against CLAUDE.md
# ---------------------------------------------------------------------------
# Top-2 active by incident_count: R-001 (3), AP-001 (2).
# CLAUDE.md cites R-001 and R-002 -> PROMOTE: AP-001, DEMOTE: R-002, KEEP: R-001.
skills_out="$(node "$RECOUNT" --skills-layer --k 2 --diff-against CLAUDE.md --repo "$REPO")"
rc=$?
assert_eq "5a. recount-memory --skills-layer exit 0" "0" "$rc"
assert_contains "5b. --skills-layer PROMOTE AP-001" "PROMOTE: AP-001 (incidents=2)" "$skills_out"
assert_contains "5c. --skills-layer DEMOTE R-002" "DEMOTE: R-002" "$skills_out"
assert_contains "5d. --skills-layer KEEP R-001" "KEEP: R-001" "$skills_out"

# ---------------------------------------------------------------------------
# 6. recount-memory.mjs --find-similar "<query>"
# ---------------------------------------------------------------------------
sim_out="$(node "$RECOUNT" --find-similar "supabase migration schema" --repo "$REPO")"
rc=$?
assert_eq "6a. recount-memory --find-similar exit 0" "0" "$rc"
assert_contains "6b. --find-similar returns R-001 with score=3" "R-001	score=3" "$sim_out"
assert_contains "6c. --find-similar returns AP-001 with score=1" "AP-001	score=1" "$sim_out"
assert_not_contains "6d. --find-similar excludes unrelated R-002" "R-002" "$sim_out"
first_id="$(printf '%s\n' "$sim_out" | head -n1 | cut -f1)"
assert_eq "6e. --find-similar ranks higher score first (R-001)" "R-001" "$first_id"

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
