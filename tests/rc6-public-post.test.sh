#!/usr/bin/env bash
# rc6-public-post.test.sh — PO-1, PO-2, PO-SEC-2, PO-SEC-3, INV-5 (spec 004). Sem LLM/rede.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/ai-review.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { echo "  ok   $1"; pass=$((pass+1)); }
bad() { echo "  FALHA  $1"; fail=$((fail+1)); }

BIN="$T/bin"; mkdir -p "$BIN"
for b in git python3 bc; do ln -s "$(command -v "$b")" "$BIN/$b"; done
ISOPATH="$BIN:/usr/bin:/bin"

cat > "$BIN/agy" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: agy [--sandbox] [--json-schema] [--output-format] [--disable-slash-commands]"; exit 0
fi
cat <<'JSON'
{
  "status": "SUCCESS",
  "structured_output": {
    "summary": "SENSITIVE-SUMMARY-SECRET-DETAIL",
    "executive_summary": {
      "user_impact": "SENSITIVE-USER-IMPACT",
      "product_risk": "high",
      "risk_reason": "SENSITIVE-RISK-REASON",
      "verdict": "block",
      "manual_qa": ["SENSITIVE-QA-STEP"],
      "product_decisions": ["SENSITIVE-DECISION"],
      "behavior_deltas": [{"aspect": "SENSITIVE-ASPECT", "before": "OLD-VAL", "after": "NEW-VAL"}]
    },
    "findings": [
      {
        "file": "packages/core/auth.ts",
        "line": 2,
        "snippet": "export const token = req.query.next;",
        "severity": "high",
        "introduced": true,
        "rule": "R-999",
        "issue": "SENSITIVE-ISSUE-OPEN-REDIRECT https://dosiq.app//evil.com/x",
        "causation": "SENSITIVE-CAUSATION-LINE",
        "fix": "SENSITIVE-FIX-DETAILS"
      },
      {
        "file": "packages/core/auth.ts",
        "line": 3,
        "snippet": "export const b = 2;",
        "severity": "medium",
        "introduced": true,
        "rule": "none",
        "issue": "MEDIUM-INTRODUCED-ISSUE",
        "causation": "MEDIUM-CAUSATION",
        "fix": "MEDIUM-FIX"
      },
      {
        "file": "packages/core/auth.ts",
        "line": 1,
        "snippet": "export const a = 1;",
        "severity": "critical",
        "introduced": false,
        "rule": "AP-888",
        "issue": "PREEXISTING-ZERO-DAY-SECRET",
        "causation": "PREEXISTING-CAUSATION",
        "fix": "PREEXISTING-FIX"
      },
      {
        "file": "nonexistent/orphan.ts",
        "line": 99,
        "snippet": "unmatched",
        "severity": "low",
        "introduced": true,
        "rule": "none",
        "issue": "ORPHAN-SECRET-ISSUE",
        "causation": "ORPHAN-CAUSATION",
        "fix": "ORPHAN-FIX"
      }
    ]
  }
}
JSON
SH

cat > "$BIN/claude" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: claude [--json-schema] [--output-format] [--disable-slash-commands] [--no-session-persistence]"; exit 0
fi
cat > /dev/null
printf '[{"type":"result","subtype":"success","structured_output":{"summary":"fake B","findings":[]}}]\n'
SH

cat > "$BIN/node" <<'SH'
#!/usr/bin/env bash
echo "SECRET-SELECTOR-PATH /private/moat/R-999" >&2
exit 1
SH

cat > "$BIN/gh" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$FAKE_DIR/gh.calls"
case "${1:-} ${2:-}" in
  "api repos/:owner/:repo/pulls/"*)
    cat > "$FAKE_DIR/gh.review.payload"
    if [ "${FAKE_GH_API:-ok}" = "422" ]; then
      echo "gh: Unprocessable Entity (HTTP 422)" >&2
      printf '{"message":"Unprocessable Entity","errors":["422-fixture"],"status":"422"}'
      exit 1
    fi
    printf '{"id":1,"state":"COMMENTED"}\n'
    ;;
  "api repos/:owner/:repo"*)
    if [ "${FAKE_GH_VISIBILITY:-private}" = "err" ]; then
      echo "gh: error querying repo visibility" >&2
      exit 1
    fi
    printf '%s\n' "${FAKE_GH_VISIBILITY:-private}"
    ;;
  "pr comment")
    cat > "$FAKE_DIR/gh.comment.body"
    if [ "${FAKE_GH_COMMENT:-ok}" = "fail" ]; then
      echo "gh: Resource not accessible (HTTP 403)" >&2
      exit 1
    fi
    echo "https://github.com/x/y/pull/42#issuecomment-1"
    ;;
  "pr view")
    echo "main"
    ;;
  *)
    echo "fake-gh: chamada inesperada: $*" >&2
    exit 9
    ;;
esac
SH

chmod +x "$BIN/agy" "$BIN/claude" "$BIN/node" "$BIN/gh"

# --- Repo principal com vault externo ----------------------------------------
VAULT="$T/vault"
mkdir -p "$VAULT/agent/memory"
printf '# RULES_INDEX\n' > "$VAULT/agent/memory/RULES_INDEX.md"
printf '# ANTI_PATTERNS_INDEX\n' > "$VAULT/agent/memory/ANTI_PATTERNS_INDEX.md"

R="$T/repo"
mkdir -p "$R/packages/core" "$R/scripts"
git -C "$R" init -q
git -C "$R" config user.email rc6@fixture.local
git -C "$R" config user.name rc6-fixture
ln -s "$VAULT/agent" "$R/.agent"
printf '.agent\n' > "$R/.gitignore"
printf '// dummy selector\n' > "$R/scripts/select-rules.mjs"
printf 'export const a = 1;\n' > "$R/packages/core/auth.ts"
git -C "$R" add -A
git -C "$R" commit -qm base
git -C "$R" branch -M main
git -C "$R" checkout -qb feature
mkdir -p "$R/migrations"
printf 'export const a = 1;\nexport const token = req.query.next;\nexport const b = 2;\n' > "$R/packages/core/auth.ts"
printf 'SELECT 1;\n' > "$R/migrations/001.sql"
git -C "$R" add -A
git -C "$R" commit -qm feature

run_post() {
  local repo="$1" name="$2" vis="$3" api_mode="$4" cmt_mode="$5" post_mode="${6:-auto}" extra_tmp="${7:-}"
  D="$T/out-$name"; mkdir -p "$D"
  local td="${extra_tmp:-$D}"
  mkdir -p "$td"
  RC=0
  ( cd "$repo" && PATH="$ISOPATH" FAKE_DIR="$D" FAKE_GH_VISIBILITY="$vis" \
      FAKE_GH_API="$api_mode" FAKE_GH_COMMENT="$cmt_mode" TMPDIR="$td" \
      RC6_MAIN=main RC6_POLYGLOT=0 RC6_SELECTOR=1 RC6_SKIP_PROBE=1 \
      RC6_AB=0 RC6_REFLECT=0 RC6_JITTER=0 RC6_POST_RETRIES=0 RC6_POST_BACKOFF=0 \
      RC6_POST_MODE="$post_mode" RC6_STATUS_FILE="$D/status.jsonl" \
      bash "$SCRIPT" 42 --post --json-out="$D/verdict.json" > "$D/out.txt" 2> "$D/err.txt" ) || RC=$?
}

check_no_leaks() {
  local text_file="$1" label="$2"
  if python3 - "$text_file" "$VAULT" <<'PYL'
import sys
txt = open(sys.argv[1], encoding="utf-8", errors="replace").read()
vault = sys.argv[2]
forbidden = [
    "total", "pre-existing", "pre_existing",
    "SENSITIVE-ISSUE-OPEN-REDIRECT", "evil.com",
    "SENSITIVE-CAUSATION-LINE", "SENSITIVE-FIX-DETAILS",
    "SENSITIVE-SUMMARY-SECRET-DETAIL", "SENSITIVE-USER-IMPACT",
    "SENSITIVE-RISK-REASON", "SENSITIVE-QA-STEP",
    "SENSITIVE-DECISION", "SENSITIVE-ASPECT",
    "PREEXISTING-ZERO-DAY-SECRET", "ORPHAN-SECRET-ISSUE",
    "SECRET-SELECTOR-PATH", "migrations/001.sql",
    "packages/core/auth.ts", "Alerta de testes", vault
]
hits = [w for w in forbidden if w in txt]
if hits:
    sys.stderr.write("LEAKED: " + ", ".join(hits) + "\n")
    sys.exit(1)
PYL
  then
    ok "$label sem vazamentos"
  else
    bad "$label vazou dados proibidos"
  fi
}

file_mode() {
  python3 -c 'import os,sys; print(f"{os.stat(sys.argv[1]).st_mode & 0o777:04o}")' "$1"
}

echo "== A) PUBLIC com vault externo (PO-1, PO-2, PO-SEC-2)"
run_post "$R" A public ok ok auto
if [ "$RC" = 0 ]; then ok "A exit 0"; else bad "A exit $RC"; fi
if [ -s "$D/gh.review.payload" ] && python3 - "$D/gh.review.payload" <<'PYA'
import json, re, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))
assert p.get("comments") == [], p.get("comments")
body = p.get("body") or ""
assert "RC6 — Independent AI Review" in body, body
assert re.search(r"\*\*Introduced:\*\*\s*0\s*critical\s*·\s*1\s*high\s*·\s*1\s*medium\s*·\s*1\s*low", body), body
assert ".agent/reviews/pr-42.md" in body, body
PYA
then
  ok "A payload receipt 2A valido (comments=[], introduced 0c/1h/1m/1l, hint .agent/reviews/pr-42.md)"
else
  bad "A payload receipt invalido"
fi
if [ -s "$D/gh.review.payload" ]; then
  python3 -c 'import json,sys; open(sys.argv[2],"w").write(json.load(open(sys.argv[1])).get("body",""))' "$D/gh.review.payload" "$D/review.body.txt"
  check_no_leaks "$D/review.body.txt" "A receipt body"
fi
REPORT="$VAULT/agent/reviews/pr-42.md"
if [ -s "$REPORT" ] \
  && grep -q '## Rodada 1' "$REPORT" \
  && grep -q 'R1-F1' "$REPORT" \
  && grep -q 'R1-F3' "$REPORT" \
  && grep -q '\[ \] Pendente' "$REPORT" \
  && grep -q 'SENSITIVE-ISSUE-OPEN-REDIRECT' "$REPORT" \
  && grep -q 'PREEXISTING-ZERO-DAY-SECRET' "$REPORT" \
  && grep -q 'SENSITIVE-QA-STEP' "$REPORT" \
  && grep -q 'SENSITIVE-SUMMARY-SECRET-DETAIL' "$REPORT"; then
  ok "A relatorio privado gravado em vault com todos os achados e Status"
else
  bad "A relatorio privado ausente ou incompleto"
fi
if grep -q 'SENSITIVE-SUMMARY-SECRET-DETAIL' "$VAULT"/agent/memory/journal/*.jsonl 2>/dev/null; then
  ok "A journal no vault preservou summary"
else
  bad "A journal no vault nao gravou summary"
fi
if [ "$(file_mode "$D/verdict.json")" = "0600" ] && [ "$(file_mode "$D/status.jsonl")" = "0600" ]; then
  ok "A verdict.json e status.jsonl com permissao 0600"
else
  bad "A permissoes inseguras em verdict.json/status.jsonl"
fi

echo "== B) 2a rodada append-only (PO-2 / INV-4)"
if [ -s "$REPORT" ]; then
  python3 - "$REPORT" <<'PYB'
import sys
p = sys.argv[1]
txt = open(p, encoding="utf-8").read()
txt = txt.replace("`[ ] Pendente` · commit: `—` · nota: `—`", "`[x] Aplicado` · commit: `abc1234` · nota: `corrigido`", 1)
open(p, "w", encoding="utf-8").write(txt)
PYB
fi
run_post "$R" B public ok ok auto
if [ -s "$REPORT" ] \
  && grep -q '\[x\] Aplicado.*abc1234.*corrigido' "$REPORT" \
  && grep -q '## Rodada 2' "$REPORT" \
  && grep -q 'R2-F1' "$REPORT"; then
  ok "B 2a rodada fez append preservando resolucao da Rodada 1"
else
  bad "B 2a rodada sobrescreveu ou falhou no append"
fi

echo "== C) Erro de visibilidade e RC6_POST_MODE invalido (fail-closed, PO-1)"
run_post "$R" Cerr err ok ok auto
if [ "$RC" = 0 ] && [ -s "$D/gh.review.payload" ] \
  && python3 -c 'import json,sys; p=json.load(open(sys.argv[1])); assert p.get("comments")==[]' "$D/gh.review.payload"; then
  ok "C1 erro de visibilidade entrou em modo receipt"
else
  bad "C1 erro de visibilidade nao fez fail-closed"
fi
if [ -s "$D/gh.review.payload" ]; then
  python3 -c 'import json,sys; open(sys.argv[2],"w").write(json.load(open(sys.argv[1])).get("body",""))' "$D/gh.review.payload" "$D/review.body.txt"
  check_no_leaks "$D/review.body.txt" "C1 err receipt body"
fi

run_post "$R" Cbogus private ok ok bogus_mode
if [ "$RC" = 0 ] && [ -s "$D/gh.review.payload" ] \
  && python3 -c 'import json,sys; p=json.load(open(sys.argv[1])); assert p.get("comments")==[]' "$D/gh.review.payload"; then
  ok "C2 RC6_POST_MODE invalido entrou em modo receipt (fail-closed)"
else
  bad "C2 RC6_POST_MODE invalido vazou full"
fi

echo "== D) Fallback HTTP 422 em PUBLIC (PO-1)"
run_post "$R" D public 422 ok auto
if [ "$RC" = 0 ] && [ -s "$D/gh.comment.body" ] && grep -q 'RC6 — Independent AI Review' "$D/gh.comment.body" && grep -q '\*\*Introduced:\*\*' "$D/gh.comment.body"; then
  ok "D fallback gh pr comment publicou receipt"
else
  bad "D fallback 422 falhou"
fi
if [ -s "$D/gh.comment.body" ]; then
  check_no_leaks "$D/gh.comment.body" "D fallback body"
fi

echo "== E) PRIVATE preserva modo full (PO-1)"
run_post "$R" E private ok ok auto
if [ "$RC" = 0 ] && [ -s "$D/gh.review.payload" ] && python3 - "$D/gh.review.payload" <<'PYE'
import json, sys
p = json.load(open(sys.argv[1], encoding="utf-8"))
assert len(p.get("comments") or []) >= 1, p
body = p.get("body") or ""
assert "SENSITIVE-SUMMARY-SECRET-DETAIL" in body
assert "SENSITIVE-QA-STEP" in body
PYE
then
  ok "E PRIVATE preservou modo full com inline e resumo completo"
else
  bad "E PRIVATE quebrou modo full"
fi

echo "== F) Guarda .agent (realpath + git ls-files) e redacao no journal (PO-2, PO-SEC-3)"
R_UNSAFE="$T/repo-unsafe"
mkdir -p "$R_UNSAFE/packages/core" "$R_UNSAFE/_internal_agent/memory"
git -C "$R_UNSAFE" init -q
git -C "$R_UNSAFE" config user.email rc6@fixture.local
git -C "$R_UNSAFE" config user.name rc6-fixture
ln -s "_internal_agent" "$R_UNSAFE/.agent"
printf '# RULES_INDEX\n' > "$R_UNSAFE/_internal_agent/memory/RULES_INDEX.md"
printf '# ANTI_PATTERNS_INDEX\n' > "$R_UNSAFE/_internal_agent/memory/ANTI_PATTERNS_INDEX.md"
printf 'export const a = 1;\n' > "$R_UNSAFE/packages/core/auth.ts"
git -C "$R_UNSAFE" add -A
git -C "$R_UNSAFE" commit -qm base
git -C "$R_UNSAFE" branch -M main
git -C "$R_UNSAFE" checkout -qb feature
printf 'export const a = 1;\nexport const token = req.query.next;\n' > "$R_UNSAFE/packages/core/auth.ts"
git -C "$R_UNSAFE" add -A
git -C "$R_UNSAFE" commit -qm feature

TMP_F="$T/tmp-f"
run_post "$R_UNSAFE" F public ok ok auto "$TMP_F"
if [ ! -e "$R_UNSAFE/.agent/reviews/pr-42.md" ]; then
  ok "F nao gravou relatorio dentro de .agent nao isolado"
else
  bad "F gravou relatorio em .agent nao isolado!"
fi
if [ -s "$TMP_F/rc6-reports/pr-42.md" ] \
  && [ "$(file_mode "$TMP_F/rc6-reports")" = "0700" ] \
  && [ "$(file_mode "$TMP_F/rc6-reports/pr-42.md")" = "0600" ]; then
  ok "F desviou relatorio para /tmp/rc6-reports/pr-42.md (0700/0600)"
else
  bad "F falhou ao gravar relatorio seguro em TMPDIR"
fi
if grep -q 'redacted — public repo without isolated .agent' "$R_UNSAFE"/.agent/memory/journal/*.jsonl 2>/dev/null \
  && ! grep -q 'SENSITIVE-SUMMARY-SECRET-DETAIL' "$R_UNSAFE"/.agent/memory/journal/*.jsonl 2>/dev/null; then
  ok "F journal redigiu summary no caso residual de .agent nao isolado"
else
  bad "F journal vazou summary ou nao gravou entrada"
fi

echo "== G) Validacao estrita de PR (^[0-9]+$, PO-SEC-2)"
RC_G=0
( cd "$R" && PATH="$ISOPATH" RC6_MAIN=main RC6_SKIP_PROBE=1 bash "$SCRIPT" '1/../../evil' --dry-run >/dev/null 2>&1 ) || RC_G=$?
if [ "$RC_G" = 2 ]; then
  ok "G rejeitou PR path-traversal com exit 2"
else
  bad "G aceitou ou retornou exit $RC_G (esperado 2)"
fi

echo "== H) 0600 e anti-symlink em TMPDIR (3 pontos JSON + status + fallback dump)"
H_DIR="$T/h-tmp"; mkdir -p "$H_DIR"
printf 'VICTIM-INTACT' > "$H_DIR/victim-json.txt"
printf 'VICTIM-INTACT' > "$H_DIR/victim-status.txt"
printf 'VICTIM-INTACT' > "$H_DIR/victim-dump.txt"
ln -s "$H_DIR/victim-json.txt" "$H_DIR/verdict.json"
ln -s "$H_DIR/victim-status.txt" "$H_DIR/status.jsonl"
ln -s "$H_DIR/victim-dump.txt" "$H_DIR/rc6_review_pr42.json"

RC_H=0
( cd "$R" && PATH="$ISOPATH" FAKE_DIR="$H_DIR" FAKE_GH_VISIBILITY=public FAKE_GH_API=422 FAKE_GH_COMMENT=fail \
    TMPDIR="$H_DIR" RC6_MAIN=main RC6_POLYGLOT=0 RC6_SELECTOR=0 RC6_SKIP_PROBE=1 \
    RC6_AB=0 RC6_REFLECT=0 RC6_JITTER=0 RC6_POST_RETRIES=0 RC6_POST_BACKOFF=0 \
    RC6_STATUS_FILE="$H_DIR/status.jsonl" \
    bash "$SCRIPT" 42 --post --json-out="$H_DIR/verdict.json" > "$H_DIR/out.txt" 2> "$H_DIR/err.txt" ) || RC_H=$?
if [ "$RC_H" = 1 ]; then ok "H falhou com exit 1 preservando dump"; else bad "H exit=$RC_H (esperado 1)"; fi

if [ "$(cat "$H_DIR/victim-json.txt")" = "VICTIM-INTACT" ] \
  && [ "$(cat "$H_DIR/victim-status.txt")" = "VICTIM-INTACT" ] \
  && [ "$(cat "$H_DIR/victim-dump.txt")" = "VICTIM-INTACT" ]; then
  ok "H symlinks pre-plantados nao corromperam alvos"
else
  bad "H seguiu symlink e corrompeu arquivo alvo!"
fi
if [ -f "$H_DIR/verdict.json" ] && [ ! -L "$H_DIR/verdict.json" ] && [ "$(file_mode "$H_DIR/verdict.json")" = "0600" ] \
  && [ -f "$H_DIR/rc6_review_pr42.json" ] && [ ! -L "$H_DIR/rc6_review_pr42.json" ] && [ "$(file_mode "$H_DIR/rc6_review_pr42.json")" = "0600" ]; then
  ok "H verdict.json e fallback dump substituiram symlink atomicamente com 0600"
else
  bad "H verdict.json/fallback dump sem escrita atomica 0600"
fi

# Early-exit sem codigo revisavel (:177)
R_NOCODE="$T/repo-nocode"; mkdir -p "$R_NOCODE"
git -C "$R_NOCODE" init -q
git -C "$R_NOCODE" config user.email rc6@fixture.local
git -C "$R_NOCODE" config user.name rc6-fixture
printf 'v1\n' > "$R_NOCODE/README.md"
git -C "$R_NOCODE" add -A; git -C "$R_NOCODE" commit -qm base; git -C "$R_NOCODE" branch -M main
git -C "$R_NOCODE" checkout -qb feature
printf 'v2\n' > "$R_NOCODE/README.md"
git -C "$R_NOCODE" add -A; git -C "$R_NOCODE" commit -qm docs
printf 'VICTIM-INTACT' > "$H_DIR/victim-early.txt"
ln -s "$H_DIR/victim-early.txt" "$H_DIR/early.json"
( cd "$R_NOCODE" && PATH="$ISOPATH" TMPDIR="$H_DIR" RC6_MAIN=main RC6_SKIP_PROBE=1 \
    bash "$SCRIPT" 42 --dry-run --json-out="$H_DIR/early.json" >/dev/null 2>&1 ) || true
if [ "$(cat "$H_DIR/victim-early.txt")" = "VICTIM-INTACT" ] \
  && [ ! -L "$H_DIR/early.json" ] && [ "$(file_mode "$H_DIR/early.json")" = "0600" ]; then
  ok "H early-exit sem diff de codigo escreveu 0600 sem seguir symlink"
else
  bad "H early-exit falhou em proteger symlink ou 0600"
fi

echo "== I) Prompt budget RC6_INSTRUCTION = 7357 bytes (INV-5 / SC-003)"
instr_bytes="$(python3 - "$SCRIPT" <<'PYI'
import re, sys
s = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"read -r -d '' RC6_INSTRUCTION <<'PROMPT' \|\| true\n(.*?)\nPROMPT\n", s, re.S)
print(len(m.group(1).encode("utf-8")) if m else -1)
PYI
)"
if [ "$instr_bytes" = "7357" ]; then
  ok "I RC6_INSTRUCTION mantem exatamente 7357 bytes"
else
  bad "I RC6_INSTRUCTION alterou tamanho: $instr_bytes bytes"
fi

echo
echo "$pass passaram, $fail falharam"
[ "$fail" = 0 ]
