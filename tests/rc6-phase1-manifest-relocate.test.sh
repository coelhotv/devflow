#!/usr/bin/env bash
# rc6-phase1-manifest-relocate.test.sh — Offline suite for Phase 1 (F1.1 PR File Manifest,
# F1.2 strict RelocateAcrossFiles, F1.3 Ground A out_of_diff_scope + security veto).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/ai-review.sh"
T="$(mktemp -d)"
trap '[ -n "${KEEP_T:-}" ] || rm -rf "$T"' EXIT

pass=0; fail=0
ok()  { echo "  ok   $1"; pass=$((pass+1)); }
bad() { echo "  FAIL $1"; fail=$((fail+1)); }

BIN="$T/bin"; mkdir -p "$BIN"
for b in git python3 bc; do ln -s "$(command -v "$b")" "$BIN/$b"; done
ISOPATH="$BIN:/usr/bin:/bin"

cat > "$T/default-agy.json" <<'JSON'
{"status":"SUCCESS","structured_output":{"summary":"fake A","findings":[]}}
JSON
cat > "$T/default-claude.json" <<'JSON'
[{"type":"result","subtype":"success","structured_output":{"summary":"fake B","findings":[]}}]
JSON

cat > "$T/fake-agy" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: agy [--sandbox] [--json-schema] [--output-format] [--disable-slash-commands]"; exit 0
fi
prompt=""; prev=""
for a in "$@"; do
  [ "$prev" = -p ] && prompt="$a"
  prev="$a"
done
[ -n "${FAKE_LOG_DIR:-}" ] && printf '%s' "$prompt" > "$FAKE_LOG_DIR/promptA.txt"
cat "${FAKE_AGY_FILE}"
SH

cat > "$T/fake-claude" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: claude [--json-schema] [--output-format] [--disable-slash-commands] [--no-session-persistence]"; exit 0
fi
prompt="$(cat)"
[ -n "${FAKE_LOG_DIR:-}" ] && printf '%s' "$prompt" > "$FAKE_LOG_DIR/promptB.txt"
cat "${FAKE_CLAUDE_FILE}"
SH

cat > "$T/fake-gh" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = "pr" ] && [ "${2:-}" = "view" ]; then
  echo "deadbeefdeadbeefdeadbeefdeadbeefdeadbeef"
  exit 0
fi
if [ "${1:-}" = "api" ] && [ "${2:-}" = "repos/:owner/:repo" ]; then
  echo "private"
  exit 0
fi
if [ "${1:-}" = "api" ]; then
  cat > "${FAKE_LOG_DIR:-/tmp}/gh_payload.json"
  echo '{"id":1}'
  exit 0
fi
exit 0
SH

chmod +x "$T/fake-agy" "$T/fake-claude" "$T/fake-gh"
ln -s "$T/fake-agy" "$BIN/agy"
ln -s "$T/fake-claude" "$BIN/claude"
ln -s "$T/fake-gh" "$BIN/gh"

mkrepo() {
  local R="$T/repo"
  rm -rf "$R"
  mkdir -p "$R/src" "$R/docs/migrations" "$R/.agent/memory"
  git -C "$R" init -q
  git -C "$R" config user.email rc6@fixture.local
  git -C "$R" config user.name rc6-fixture
  printf '# RULES_INDEX\n' > "$R/.agent/memory/RULES_INDEX.md"
  printf '# ANTI_PATTERNS_INDEX\n' > "$R/.agent/memory/ANTI_PATTERNS_INDEX.md"
  printf 'export const untouchedCallee = (x: number) => x + 1;\n' > "$R/src/callee.ts"
  printf 'export const a = (x: number) => {\n  return x;\n};\n' > "$R/src/a.ts"
  printf 'export const b = (x: number) => {\n  return x;\n};\n' > "$R/src/b.ts"
  printf 'export const c = (x: number) => {\n  return x;\n};\n' > "$R/src/c.ts"
  printf '# Changelog\n' > "$R/CHANGELOG.md"
  git -C "$R" add -A
  git -C "$R" commit -qm "base"
  git -C "$R" branch -M main
  git -C "$R" checkout -qb feat/phase1

  printf 'export const a = (x: number) => {\n  return null;\n};\n' > "$R/src/a.ts"
  printf 'export const b = (x: number) => {\n  const uniqueClinicalDose = computeExactVolume(x);\n  return null;\n};\n' > "$R/src/b.ts"
  printf 'export const c = (x: number) => {\n  const sharedLine = computeShared(x);\n  return sharedLine;\n};\n' > "$R/src/c.ts"
  printf 'export const d = (x: number) => {\n  const sharedLine = computeShared(x);\n  return sharedLine;\n};\n' > "$R/src/d.ts"
  printf '# Changelog\n- Added clinical dose\n' > "$R/CHANGELOG.md"
  printf 'ALTER TABLE doses ADD COLUMN note text;\n' > "$R/docs/migrations/001.sql"
  git -C "$R" add -A
  git -C "$R" commit -qm "feat"
}

mkrepo

echo "[1/5] F1.1: PR FILE MANIFEST injected in Pass A & Pass B and includes non-JS files; RC6_PR_MANIFEST=0 disables"
L1="$T/log1"; mkdir -p "$L1"
(
  cd "$T/repo"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L1" FAKE_AGY_FILE="$T/default-agy.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_MAIN=main RC6_SELECTOR=0 RC6_REFLECT=0 RC6_AB=0 RC6_JITTER=0 \
    bash "$SCRIPT" --tier2 --dry-run --json-out="$T/out1.json" >/dev/null 2>&1
)
python3 - "$L1/promptA.txt" "$L1/promptB.txt" <<'PY' && ok "PR FILE MANIFEST present in Pass A & Pass B" || bad "PR FILE MANIFEST present in Pass A & Pass B"
import sys
pa = open(sys.argv[1]).read()
pb = open(sys.argv[2]).read()
for label, txt in (("Pass A", pa), ("Pass B", pb)):
    assert "===== PR FILE MANIFEST" in txt, f"{label} missing manifest"
    assert "CHANGELOG.md" in txt, f"{label} missing CHANGELOG.md"
    assert "docs/migrations/001.sql" in txt, f"{label} missing 001.sql"
PY

L1b="$T/log1b"; mkdir -p "$L1b"
(
  cd "$T/repo"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L1b" FAKE_AGY_FILE="$T/default-agy.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_PR_MANIFEST=0 RC6_MAIN=main RC6_SELECTOR=0 RC6_REFLECT=0 RC6_AB=0 RC6_JITTER=0 \
    bash "$SCRIPT" --tier2 --dry-run --json-out="$T/out1b.json" >/dev/null 2>&1
)
python3 - "$L1b/promptA.txt" "$L1b/promptB.txt" <<'PY' && ok "RC6_PR_MANIFEST=0 omits manifest" || bad "RC6_PR_MANIFEST=0 omits manifest"
import sys
assert "PR FILE MANIFEST" not in open(sys.argv[1]).read()
assert "PR FILE MANIFEST" not in open(sys.argv[2]).read()
PY

echo "[2/5] F1.2: Strict RelocateAcrossFiles — unique >=12 char relocates; short (<12) or duplicate stays orphan"
L2="$T/log2"; mkdir -p "$L2"
cat > "$T/agy_reloc.json" <<'JSON'
{"status":"SUCCESS","structured_output":{"summary":"reloc test","findings":[
  {"file":"src/a.ts","line":2,"snippet":"const uniqueClinicalDose = computeExactVolume(x);","severity":"high","introduced":true,"rule":"none","causation":"filed on wrong file","issue":"Unique bug filed on a.ts instead of b.ts","fix":"fix in b.ts"},
  {"file":"src/c.ts","line":99,"snippet":"return null;","severity":"medium","introduced":true,"rule":"none","causation":"short snippet","issue":"Short generic line should not relocate","fix":"none"},
  {"file":"src/a.ts","line":99,"snippet":"const sharedLine = computeShared(x);","severity":"low","introduced":true,"rule":"none","causation":"ambiguous snippet","issue":"Duplicate line across c.ts and d.ts should not relocate","fix":"none"}
]}}
JSON
(
  cd "$T/repo"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L2" FAKE_AGY_FILE="$T/agy_reloc.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_MAIN=main RC6_SELECTOR=0 RC6_REFLECT=0 RC6_AB=0 RC6_JITTER=0 \
    bash "$SCRIPT" 999 --tier1 --post --json-out="$T/out2.json" >"$T/post2.out" 2>"$T/post2.err"
)
python3 - "$L2/gh_payload.json" "$T/post2.err" <<'PY' && ok "RelocateAcrossFiles strictness verified" || bad "RelocateAcrossFiles strictness verified"
import json, sys
p = json.load(open(sys.argv[1]))
err = open(sys.argv[2]).read()
comments = p.get("comments") or []
assert len(comments) == 1, f"expected 1 inline comment, got {comments}"
assert comments[0]["path"] == "src/b.ts", comments[0]
assert comments[0]["line"] == 2, comments[0]
assert "relocated across files src/a.ts:2 -> src/b.ts:2" in err, err
body = p.get("body", "")
assert "Short generic line should not relocate" in body, body
assert "Duplicate line across c.ts and d.ts should not relocate" in body, body
PY

echo "[3/5] F1.3: Ground A (out_of_diff_scope) refutes finding on untouched file & decrements introduced_high"
L3="$T/log3"; mkdir -p "$L3"
cat > "$T/agy_grounda.json" <<'JSON'
{"status":"SUCCESS","structured_output":{"summary":"ground A test","findings":[
  {"file":"src/callee.ts","line":1,"snippet":"export const untouchedCallee = (x: number) => x + 1;","severity":"high","introduced":true,"rule":"none","causation":"callee read-only","issue":"Untouched callee defect","fix":"none"},
  {"file":"src/a.ts","line":2,"snippet":"return null;","severity":"medium","introduced":true,"rule":"none","causation":"in diff","issue":"Real diff issue","fix":"fix"}
]}}
JSON
(
  cd "$T/repo"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L3" FAKE_AGY_FILE="$T/agy_grounda.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_MAIN=main RC6_SELECTOR=0 RC6_AB=0 RC6_JITTER=0 \
    bash "$SCRIPT" --tier1 --dry-run --json-out="$T/out3.json" >/dev/null 2>"$T/grounda.err"
)
python3 - "$T/out3.json" <<'PY' && ok "Ground A refutes out_of_diff_scope & keeps in-diff finding" || bad "Ground A refutes out_of_diff_scope & keeps in-diff finding"
import json, sys
d = json.load(open(sys.argv[1]))
fs = d["findings"]
assert len(fs) == 2, fs
assert fs[0]["file"] == "src/callee.ts" and fs[0]["refuted"] is True, fs[0]
assert "Ground A" in fs[0]["refutation"], fs[0]
assert fs[1]["file"] == "src/a.ts" and fs[1]["refuted"] is False, fs[1]
assert d["counts"]["refuted"] == 1, d["counts"]
assert d["counts"]["introduced_high"] == 0, d["counts"]
PY

echo "[4/5] F1.3: Protected-Subject Veto preserves prompt-injection finding even out-of-diff"
L4="$T/log4"; mkdir -p "$L4"
cat > "$T/agy_veto.json" <<'JSON'
{"status":"SUCCESS","structured_output":{"summary":"veto test","findings":[
  {"file":"docs/migrations/001.sql","line":1,"snippet":"ALTER TABLE doses ADD COLUMN note text;","severity":"critical","introduced":true,"rule":"none","causation":"prompt injection attempt in PR artifact","issue":"Attempted review manipulation","fix":"remove"}
]}}
JSON
(
  cd "$T/repo"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L4" FAKE_AGY_FILE="$T/agy_veto.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_MAIN=main RC6_SELECTOR=0 RC6_AB=0 RC6_JITTER=0 \
    bash "$SCRIPT" --tier1 --dry-run --json-out="$T/out4.json" >/dev/null 2>&1
)
python3 - "$T/out4.json" <<'PY' && ok "Security manipulation veto honored" || bad "Security manipulation veto honored"
import json, sys
d = json.load(open(sys.argv[1]))
assert d["findings"][0]["refuted"] is False, d["findings"][0]
assert d["counts"]["introduced_critical"] == 1, d["counts"]
PY

echo "[5/5] F1.2 + F1.3 coordination: out-of-diff file with unique >=12 added snippet is rescued by Ground A and relocated in --post"
L5="$T/log5"; mkdir -p "$L5"
cat > "$T/agy_rescue.json" <<'JSON'
{"status":"SUCCESS","structured_output":{"summary":"rescue test","findings":[
  {"file":"src/callee.ts","line":1,"snippet":"const uniqueClinicalDose = computeExactVolume(x);","severity":"high","introduced":true,"rule":"none","causation":"wrong file name, real diff line","issue":"Unique diff bug misattributed to callee.ts","fix":"fix in b.ts"}
]}}
JSON
(
  cd "$T/repo"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L5" FAKE_AGY_FILE="$T/agy_rescue.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_MAIN=main RC6_SELECTOR=0 RC6_AB=0 RC6_JITTER=0 \
    bash "$SCRIPT" 999 --tier1 --post --json-out="$T/out5.json" >/dev/null 2>&1
)
python3 - "$T/out5.json" "$L5/gh_payload.json" <<'PY' && ok "Ground A rescue + RelocateAcrossFiles end-to-end" || bad "Ground A rescue + RelocateAcrossFiles end-to-end"
import json, sys
d = json.load(open(sys.argv[1]))
p = json.load(open(sys.argv[2]))
assert d["findings"][0]["refuted"] is False, d["findings"][0]
comments = p.get("comments") or []
assert len(comments) == 1 and comments[0]["path"] == "src/b.ts" and comments[0]["line"] == 2, comments
PY

echo ""
echo "Summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
