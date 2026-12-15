#!/usr/bin/env bash
# reflect-schema-privacy.test.sh — PO-3 + PO-SEC-1 (spec 004). Sem rede: fake curl.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/reflect-gate.sh"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok()  { echo "  ok   $1"; pass=$((pass+1)); }
bad() { echo "  FALHA  $1"; fail=$((fail+1)); }

BIN="$T/bin"; mkdir -p "$BIN"
for b in git python3; do ln -s "$(command -v "$b")" "$BIN/$b"; done
ISOPATH="$BIN:/usr/bin:/bin"

cat > "$BIN/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
: > "$FAKE_DIR/curl.argv"
k_target=""
prev=""
for arg in "$@"; do
  printf '%s\n' "$arg" >> "$FAKE_DIR/curl.argv"
  if [ "$prev" = "-K" ] || [ "$prev" = "--config" ]; then
    k_target="$arg"
  fi
  prev="$arg"
done
if [ -n "$k_target" ]; then
  if [ "$k_target" = "-" ]; then
    cat > "$FAKE_DIR/curl.k.content"
    printf 'stdin\n' > "$FAKE_DIR/curl.k.mode"
  elif [ -e "$k_target" ]; then
    cp "$k_target" "$FAKE_DIR/curl.k.content"
    python3 -c 'import os,sys; print(f"{os.stat(sys.argv[1]).st_mode & 0o777:04o}")' "$k_target" > "$FAKE_DIR/curl.k.mode"
  fi
fi
printf '%s\n%s' "${FAKE_CURL_BODY:-}" "${FAKE_CURL_CODE:-200}"
SH
chmod +x "$BIN/curl"

R="$T/repo"; mkdir -p "$R"
git -C "$R" init -q
CANARY="$T/canary-touched"
cat > "$R/.env.local" <<ENVEOF
export SUPABASE_URL="https://example.supabase.co"
SUPABASE_SERVICE_ROLE_KEY="srk-SUPER-SECRET-TOKEN-999"
EVIL=\$(touch "$CANARY")
ENVEOF

INPUT="$T/in.json"
cat > "$INPUT" <<'JSON'
{
  "summary": "s",
  "findings": [
    {
      "file": "src/a.ts",
      "line": 10,
      "severity": "high",
      "introduced": true,
      "rule": "none",
      "issue": "coluna patients.cpf_secret nao existe",
      "causation": "select patients.cpf_secret",
      "fix": "remove"
    }
  ]
}
JSON

run_gate() {
  local name="$1" code="$2" body="$3" mode="${4:-annotate}"
  D="$T/out-$name"; mkdir -p "$D"
  RC=0
  env -u SUPABASE_URL -u VITE_SUPABASE_URL -u SUPABASE_SERVICE_ROLE_KEY -u SUPABASE_ANON_KEY -u VITE_SUPABASE_ANON_KEY \
    PATH="$ISOPATH" FAKE_DIR="$D" FAKE_CURL_CODE="$code" FAKE_CURL_BODY="$body" \
    RC6_REPO_ROOT="$R" RC6_REFLECT="$mode" \
    bash "$SCRIPT" < "$INPUT" > "$D/out.json" 2> "$D/err.txt" || RC=$?
}

echo "== A) HTTP 200 com PII sintetica + .env.local malicioso"
run_gate A 200 '[{"cpf_secret":"PII-MARIA-SILVA-12345678900"}]'
if [ "$RC" = 0 ]; then ok "exit 0"; else bad "exit $RC (esperado 0)"; fi
if [ ! -e "$CANARY" ]; then ok ".env.local nao executou shell"; else bad "canary criado por .env.local!"; fi
if grep -q 'limit=0' "$D/curl.argv"; then ok "URL usa limit=0"; else bad "URL sem limit=0"; fi
if grep -q 'limit=1' "$D/curl.argv"; then bad "URL ainda usa limit=1"; else ok "URL sem limit=1"; fi
if python3 -c '
import sys
args = open(sys.argv[1]).read().splitlines()
ok_redir = "--max-redirs=0" in args or any(args[i] == "--max-redirs" and i + 1 < len(args) and args[i + 1] == "0" for i in range(len(args)))
sys.exit(0 if ok_redir else 1)
' "$D/curl.argv"; then
  ok "--max-redirs 0 presente"
else
  bad "--max-redirs 0 ausente"
fi
if grep -qE 'srk-SUPER-SECRET-TOKEN-999|Authorization:' "$D/curl.argv"; then
  bad "credencial exposta em argv do curl"
else
  ok "credencial ausente de argv do curl"
fi
if [ -s "$D/curl.k.content" ] && grep -q 'srk-SUPER-SECRET-TOKEN-999' "$D/curl.k.content"; then
  k_mode="$(cat "$D/curl.k.mode")"
  if [ "$k_mode" = "stdin" ] || [ "$k_mode" = "0600" ]; then
    ok "credencial passada via -K ($k_mode)"
  else
    bad "arquivo -K com permissao insegura: $k_mode"
  fi
else
  bad "credencial nao passada via -K"
fi
if python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
f = d["findings"][0]
assert f.get("refuted") is True and bool((f.get("refutation") or "").strip())
' "$D/out.json"; then
  ok "HTTP 200 refuta finding com refutation nao vazia"
else
  bad "HTTP 200 nao refutou corretamente"
fi
if grep -q 'PII-MARIA-SILVA-12345678900' "$D/out.json" "$D/err.txt"; then
  bad "PII do corpo HTTP 200 vazou em out.json/err.txt"
else
  ok "PII do corpo HTTP 200 ausente de out.json e err.txt"
fi

echo "== B) HTTP 400 generico e HTTP 500 com PII sintetica"
run_gate B400 400 '{"message":"bad query PII-LEAK-400-XYZ"}'
if [ "$RC" = 0 ]; then ok "400 exit 0"; else bad "400 exit $RC"; fi
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["findings"][0]["refuted"] is False' "$D/out.json"; then
  ok "400 generico nao refuta"
else
  bad "400 generico alterou refuted"
fi
if grep -q 'PII-LEAK-400-XYZ' "$D/out.json" "$D/err.txt"; then bad "PII vazou em 400"; else ok "PII ausente em 400"; fi

run_gate B500 500 'internal error PII-LEAK-500-ABC'
if [ "$RC" = 0 ]; then ok "500 exit 0"; else bad "500 exit $RC"; fi
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["findings"][0]["refuted"] is False' "$D/out.json"; then
  ok "500 nao refuta"
else
  bad "500 alterou refuted"
fi
if grep -q 'PII-LEAK-500-ABC' "$D/out.json" "$D/err.txt"; then bad "PII vazou em 500"; else ok "PII ausente em 500"; fi

echo "== C) Regressao PostgREST (42703 / 42501 / PGRST205)"
run_gate C42703 400 '{"code":"42703","message":"column does not exist"}'
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["findings"][0]["refuted"] is False' "$D/out.json" \
  && grep -q 'INCONCLUSIVE' "$D/err.txt"; then
  ok "42703 -> INCONCLUSIVE (refuted=false)"
else
  bad "42703 regressao"
fi

run_gate C42501 400 '{"code":"42501","message":"permission denied"}'
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["findings"][0]["refuted"] is False' "$D/out.json" \
  && grep -q 'UNAVAILABLE' "$D/err.txt"; then
  ok "42501 -> UNAVAILABLE (refuted=false)"
else
  bad "42501 regressao"
fi

run_gate CPGRST205 404 '{"code":"PGRST205","message":"table not found"}'
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["findings"][0]["refuted"] is False' "$D/out.json" \
  && grep -q 'INCONCLUSIVE' "$D/err.txt"; then
  ok "PGRST205 -> INCONCLUSIVE (refuted=false)"
else
  bad "PGRST205 regressao"
fi

echo "== D) Regressao RC6_REFLECT=0 e drop"
run_gate D0 200 '[]' 0
if [ ! -e "$D/curl.argv" ] && diff -u "$INPUT" "$D/out.json" >/dev/null; then
  ok "RC6_REFLECT=0 passthrough sem chamar curl"
else
  bad "RC6_REFLECT=0 falhou"
fi

run_gate Ddrop 200 '[{"cpf_secret":"x"}]' drop
if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["findings"] == []' "$D/out.json"; then
  ok "RC6_REFLECT=drop remove finding refutado"
else
  bad "RC6_REFLECT=drop falhou"
fi

echo
echo "$pass passaram, $fail falharam"
[ "$fail" = 0 ]
