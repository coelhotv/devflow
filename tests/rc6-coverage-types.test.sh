#!/usr/bin/env bash
# rc6-coverage-types.test.sh — MP-2026-10-11-RC6, sem nenhum LLM.
#
# 1. Arquivo de RISCO fora dos CODE_GLOBS (.sql/.swift/...) entra na cobertura como NÃO revisado,
#    por tipo, e torna o veredito `partial` (dosiq 098: PR de migração SQL saía coverage=full).
# 2. PR só com arquivo de risco não sai "limpo": coverage zero, partial=true.
# 3. O veredito vai para --json-out e o arquivo é JSON puro, mesmo com stderr no mesmo stream
#    (dosiq 082 D1 e 101 #878 quebraram fazendo parse do stdout misturado).
#
# Uso:  bash tests/rc6-coverage-types.test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/ai-review.sh"
FIX503="$ROOT/tests/fixtures/rc6-resilience/agy-503-envelope.json"
T="$(mktemp -d)"
trap '[ -n "${KEEP_T:-}" ] || rm -rf "$T"' EXIT
pass=0; fail=0
ok()   { echo "  ok   $1"; pass=$((pass+1)); }
bad()  { echo "  FALHA  $1"; fail=$((fail+1)); }

# --- PATH isolado: git/python3 + agy/claude falsos; nunca os reais ----------
BIN="$T/bin"; mkdir -p "$BIN"
for b in git python3 bc; do ln -s "$(command -v "$b")" "$BIN/$b"; done
ISOPATH="$BIN:/usr/bin:/bin"

cat > "$T/fake-agy" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: agy [--sandbox] [--json-schema] [--output-format] [--disable-slash-commands]"; exit 0
fi
model=""; prompt=""; prev=""
for a in "$@"; do
  [ "$prev" = --model ] && model="$a"
  [ "$prev" = -p ] && prompt="$a"
  prev="$a"
done
chunk="$(printf '%s' "$prompt" | grep -oE 'part [0-9]+/' | head -1 | tr -dc '0-9')"
if [ "$model" = "${FAKE_FB_MODEL:-gemini-3.7-flash-medium}" ]; then
  tok="${FAKE_AGY_FB:-ok}"
else
  n="$(cat "$FAKE_DIR/agy.n" 2>/dev/null || echo 0)"; n=$((n+1)); echo "$n" > "$FAKE_DIR/agy.n"
  tok="$(printf '%s,' "${FAKE_AGY_SCRIPT:-}" | cut -s -d, -f"$n")"
  [ -n "$tok" ] || tok="${FAKE_AGY_DEFAULT:-ok}"
fi
echo "model=$model chunk=${chunk:-?} tok=$tok" >> "$FAKE_DIR/agy.calls"
printf '%s' "$prompt" > "$FAKE_DIR/last_promptA.txt"
case "$tok" in
  ok)    printf '{"status":"SUCCESS","structured_output":{"summary":"fake A","findings":[]}}\n' ;;
  503)   cat "$FAKE_503" ;;                                    # envelope FAILED, exit 0 (formato real)
  503x)  cat "$FAKE_503"; exit 1 ;;                            # mesmo envelope, exit 1
  429)   echo "API error: RESOURCE_EXHAUSTED (code 429): quota exceeded" >&2; exit 1 ;;
  fatal) echo "error: unknown flag --bogus" >&2; exit 2 ;;
  hang)  sleep 30 ;;
esac
SH
cat > "$T/fake-claude" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: claude [--json-schema] [--output-format] [--disable-slash-commands] [--no-session-persistence]"; exit 0
fi
cat > /dev/null
echo call >> "$FAKE_DIR/claude.calls"
case "${FAKE_CLAUDE:-ok}" in
  ok)   printf '[{"type":"result","subtype":"success","structured_output":{"summary":"fake B","findings":[]}}]\n' ;;
  fail) echo "claude down" >&2; exit 1 ;;
esac
SH
chmod +x "$T/fake-agy" "$T/fake-claude"
ln -s "$T/fake-agy" "$BIN/agy"
ln -s "$T/fake-claude" "$BIN/claude"

# --- repo: base com 1 js; feature muda o js e adiciona 1 .sql e 1 .swift --------
mkrepo() {
  R="$T/$1"; mkdir -p "$R/src" "$R/.agent/memory"
  git -C "$R" init -q
  git -C "$R" config user.email rc6@fixture.local
  git -C "$R" config user.name  rc6-fixture
  printf '# RULES_INDEX\n' > "$R/.agent/memory/RULES_INDEX.md"
  printf '# ANTI_PATTERNS_INDEX\n' > "$R/.agent/memory/ANTI_PATTERNS_INDEX.md"
  printf 'export const a = 0;\n' > "$R/src/a.js"
  git -C "$R" add -A; git -C "$R" commit -qm base; git -C "$R" branch -M main
  git -C "$R" checkout -qb feature
}
run() {
  local name="$1"; shift
  D="$T/out-$name"; mkdir -p "$D"; : > "$D/agy.calls"; : > "$D/claude.calls"
  ( cd "$R" && PATH="$ISOPATH" FAKE_DIR="$D" FAKE_503="$FIX503" \
      RC6_MAIN=main RC6_SELECTOR=0 RC6_SKIP_PROBE=1 RC6_AB=0 RC6_REFLECT=0 RC6_JITTER=0 \
      RC6_STATUS_FILE="$D/status.jsonl" \
      bash "$SCRIPT" --dry-run --json-out="$D/verdict.json" "$@" > "$D/mixed.txt" 2>&1 ) || echo "EXIT=$?" >> "$D/mixed.txt"
}
j() { python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(eval(sys.argv[2], {"d": d}))' "$D/verdict.json" "$1" 2>/dev/null || echo "<erro>"; }

echo "== RC6_POLYGLOT=1 (default): polyglot mixed + java/m unreviewed"
mkrepo mixed
mkdir -p "$R/.github/workflows" "$R/android/src/main" "$R/ios" "$R/scripts"
printf 'export const a = 1;\nexport const b = 2;\n' > "$R/src/a.js"
printf 'alter table t add column c int;\n' > "$R/m.sql"
printf 'let x = 1\n' > "$R/ios/B.swift"
printf 'fun f() {}\n' > "$R/android/src/main/C.kt"
printf 'def run(x):\n    return x\n' > "$R/worker.py"
printf '#!/usr/bin/env bash\necho ok\n' > "$R/scripts/deploy.sh"
printf 'name: ci\non: [push]\njobs:\n  t:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n' > "$R/.github/workflows/ci.yml"
printf 'class Legacy {}\n' > "$R/Legacy.java"
printf '@implementation Bridge @end\n' > "$R/Bridge.m"
git -C "$R" add -A; git -C "$R" commit -qm feature
run mixed
[ -s "$D/verdict.json" ] && ok "--json-out gravado" || bad "--json-out ausente"
python3 -c 'import json,sys; json.load(open(sys.argv[1]))' "$D/verdict.json" 2>/dev/null \
  && ok "arquivo é JSON puro (stdout+stderr misturados não importam)" || bad "verdict.json não é JSON"
[ "$(j 'd["coverage"]["partial"]')" = True ] && ok "partial=true só pelos tipos não revisados (.java/.m)" \
  || bad "partial=$(j 'd["coverage"]["partial"]')"
[ "$(j 'sorted(d["coverage"]["not_reviewed_by_type"].items())')" = "[('java', 1), ('m', 1)]" ] \
  && ok "not_reviewed_by_type = java:1, m:1 (sql/swift/kt/py/sh/yml revisados)" || bad "by_type=$(j 'd["coverage"].get("not_reviewed_by_type")')"
[ "$(j 'd["coverage"]["chunks_reviewed"] == d["coverage"]["chunks_planned"] and d["coverage"]["chunks_reviewed"] >= 1')" = True ] \
  && ok "chunks poliglotas revisados" || bad "chunks: $(j 'd["coverage"]')"
[ "$(j 'sorted(x["reason"] for x in d["coverage"]["not_reviewed_detail"])')" = "['type_not_reviewed', 'type_not_reviewed']" ] \
  && ok "detail com reason=type_not_reviewed" || bad "detail=$(j 'd["coverage"].get("not_reviewed_detail")')"
python3 - "$D/last_promptA.txt" <<'PYC' && ok "6 lang cards injetados no mixed" || bad "lang cards ausentes no mixed"
import sys
p = open(sys.argv[1], encoding="utf-8").read()
assert "===== LANGUAGE RULE CARDS" in p
for marker in ("# SQL Audit Card", "# Shell Audit Card", "# Python Audit Card", "# Swift Audit Card", "# Kotlin Audit Card", "# GitHub Workflows Audit Card"):
    assert marker in p, f"missing {marker}"
PYC

echo "== só código JS: segue full + 0-byte card overhead"
mkrepo jsonly
printf 'export const a = 1;\n' > "$R/src/a.js"
git -C "$R" add -A; git -C "$R" commit -qm feature
run jsonly
[ "$(j '(d["coverage"]["partial"], d["coverage"]["not_reviewed_by_type"])')" = "(False, {})" ] \
  && ok "sem arquivo de risco: partial=false, by_type vazio" || bad "jsonly: $(j 'd["coverage"]')"
! grep -q 'LANGUAGE RULE CARDS' "$D/last_promptA.txt" \
  && ok "JS puro: 0-byte lang card overhead" || bad "JS puro recebeu lang cards"

echo "== só SQL (RC6_POLYGLOT=1): revisado + apenas SQL card"
mkrepo sqlonly
printf 'drop table t;\n' > "$R/m.sql"
git -C "$R" add -A; git -C "$R" commit -qm feature
run sqlonly
[ "$(j '(d["coverage"]["partial"], d["coverage"]["chunks_reviewed"] >= 1, d["coverage"]["not_reviewed_by_type"])')" = "(False, True, {})" ] \
  && ok "só .sql: partial=false, revisado, by_type={}" || bad "sqlonly: $(j 'd.get("coverage")')"
[ "$(wc -l < "$D/agy.calls" | tr -d ' ')" -ge 1 ] && ok "motor chamado para .sql" || bad "motor não chamado para .sql"
python3 - "$D/last_promptA.txt" <<'PYSQL' && ok "só SQL: apenas SQL card injetado" || bad "só SQL: cards incorretos"
import sys
p = open(sys.argv[1], encoding="utf-8").read()
assert "===== LANGUAGE RULE CARDS" in p
assert "# SQL Audit Card" in p
for other in ("# Shell Audit Card", "# Python Audit Card", "# Swift Audit Card", "# Kotlin Audit Card", "# GitHub Workflows Audit Card"):
    assert other not in p, f"unexpected {other}"
PYSQL

echo "== só .java/.m: ainda partial=true e nenhum motor chamado"
mkrepo javaonly
printf 'class Legacy {}\n' > "$R/Legacy.java"
printf '@implementation Bridge @end\n' > "$R/Bridge.m"
git -C "$R" add -A; git -C "$R" commit -qm feature
run javaonly
[ "$(j '(d["coverage"]["partial"], d["coverage"]["chunks_reviewed"], sorted(d["coverage"]["not_reviewed_by_type"].items()))')" = "(True, 0, [('java', 1), ('m', 1)])" ] \
  && ok "só .java/.m: partial=true, 0 chunks, java:1 m:1" || bad "javaonly: $(j 'd.get("coverage")')"
[ "$(wc -l < "$D/agy.calls" | tr -d ' ')" = 0 ] && ok "nenhum motor chamado para .java/.m" || bad "motor chamado sem código revisável"

echo "== kill-switch RC6_POLYGLOT=0: legado .sql/.swift não revisados + sem cards"
mkrepo legacy
printf 'export const a = 1;\n' > "$R/src/a.js"
printf 'alter table t add column c int;\n' > "$R/m.sql"
printf 'let x = 1\n' > "$R/B.swift"
git -C "$R" add -A; git -C "$R" commit -qm feature
RC6_POLYGLOT=0 run legacy
[ "$(j '(d["coverage"]["partial"], sorted(d["coverage"]["not_reviewed_by_type"].items()))')" = "(True, [('sql', 1), ('swift', 1)])" ] \
  && ok "RC6_POLYGLOT=0: sql:1, swift:1 não revisados" || bad "legacy: $(j 'd.get("coverage")')"
! grep -q 'LANGUAGE RULE CARDS' "$D/last_promptA.txt" \
  && ok "RC6_POLYGLOT=0: sem LANGUAGE RULE CARDS" || bad "RC6_POLYGLOT=0 injetou lang cards"

echo "== B1 pairing: .sql<->.test.sql e .kt<->Test.kt no mesmo chunk"
mkrepo b1pair
mkdir -p "$R/android/src/main/java" "$R/android/src/test/java" "$R/supabase/migrations" "$R/supabase/tests" "$R/zzz"
python3 - "$R" <<'PYFILL'
import os, sys
R = sys.argv[1]
pad = "\n".join(f"// filler line {i:03d} padding padding padding padding" for i in range(60))
open(os.path.join(R, "android/src/main/java/Mod.kt"), "w").write("fun modVal() = 1\n" + pad + "\n")
open(os.path.join(R, "android/src/test/java/ModTest.kt"), "w").write("fun testModVal() {}\n" + pad + "\n")
open(os.path.join(R, "src/b_unrelated.js"), "w").write("export const u1 = 1;\n" + pad + "\n")
open(os.path.join(R, "src/c_unrelated.js"), "w").write("export const u2 = 2;\n" + pad + "\n")
open(os.path.join(R, "supabase/migrations/136_tok.sql"), "w").write("create table tok(id int);\n" + pad + "\n")
open(os.path.join(R, "supabase/tests/136_tok.test.sql"), "w").write("select 1;\n" + pad + "\n")
PYFILL
git -C "$R" add -A; git -C "$R" commit -qm feature
B1W="$T/b1work"; mkdir -p "$B1W"
git -C "$R" diff main...HEAD > "$B1W/diff.txt"
python3 "$ROOT/scripts/rc6_graph_context.py" chunk "$B1W/diff.txt" "$B1W" 6800 "$R" 1 >/dev/null
python3 - "$B1W" <<'PYB1' && ok "B1 pairing: .sql<->.test.sql e .kt<->Test.kt juntos no mesmo chunk" || bad "B1 pairing falhou"
import glob, os, sys
w = sys.argv[1]
chunks = [set(l.strip() for l in open(p) if l.strip()) for p in sorted(glob.glob(os.path.join(w, "chunk_*.files")))]
assert len(chunks) >= 2, f"expected >=2 chunks to test packing, got {chunks}"
assert any("supabase/migrations/136_tok.sql" in c and "supabase/tests/136_tok.test.sql" in c for c in chunks), chunks
assert any("android/src/main/java/Mod.kt" in c and "android/src/test/java/ModTest.kt" in c for c in chunks), chunks
PYB1

echo
echo "rc6-coverage-types: $pass passaram, $fail falharam"
[ "$fail" = 0 ]
