#!/usr/bin/env bash
# rc6-post-fallback.test.sh — o `--post` não pode perder o veredito por um 422 da API de reviews. Sem LLM.
#
# POR QUE ISTO EXISTE (leia antes de "simplificar"):
#   dosiq#974 (2026-11-23): o RC6 rodou (0 findings, cobertura full), mas o `--post` morreu com
#   `gh api failed: gh: Unprocessable Entity (HTTP 422)` e exit 1. Três defeitos juntos:
#     1. o `gh api` põe o MOTIVO do erro (message + errors) em STDOUT como JSON; o script só
#        registrava stderr ⇒ a causa ficou invisível e irreprodutível;
#     2. 422 sem comentário inline não tem "linha inválida" para descartar — saía na 1ª falha, sem retry;
#     3. sem plano B: o veredito ficava sem publicação, embora válido e salvo em --json-out.
#   Nenhum teste cobria o caminho `--post`; este cobre. O `gh` é FALSO (nunca a API real).
#
# Cenários:  A) 422 sempre, `gh pr comment` ok  → exit 0, motivo (stdout) no log, 1 + RETRIES tentativas
#            B) 422 uma vez, depois ok          → exit 0, review publicada, SEM comentário de fallback
#            C) 422 sempre e comentário falha   → exit 1, motivo no log, veredito preservado em arquivo
#
# Uso:  bash tests/rc6-post-fallback.test.sh
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$ROOT/scripts/ai-review.sh"
T="$(mktemp -d)"
trap '[ -n "${KEEP_T:-}" ] || rm -rf "$T"' EXIT
pass=0; fail=0
ok()   { echo "  ok   $1"; pass=$((pass+1)); }
bad()  { echo "  FALHA  $1"; fail=$((fail+1)); }

# --- PATH isolado: git/python3 + agy/claude/gh falsos; nunca os reais ---------
BIN="$T/bin"; mkdir -p "$BIN"
for b in git python3 bc; do ln -s "$(command -v "$b")" "$BIN/$b"; done
ISOPATH="$BIN:/usr/bin:/bin"

cat > "$T/fake-agy" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: agy [--sandbox] [--json-schema] [--output-format] [--disable-slash-commands]"; exit 0
fi
printf '{"status":"SUCCESS","structured_output":{"summary":"fake A","findings":[]}}\n'
SH
cat > "$T/fake-claude" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = --help ]; then
  echo "usage: claude [--json-schema] [--output-format] [--disable-slash-commands] [--no-session-persistence]"; exit 0
fi
cat > /dev/null
printf '[{"type":"result","subtype":"success","structured_output":{"summary":"fake B","findings":[]}}]\n'
SH

# gh falso: replica o comportamento REAL do gh (verificado em 2026-11-23) — em erro HTTP, a linha
# curta vai para STDERR e o corpo JSON (message/errors) para STDOUT.
#   FAKE_GH_API:     422 (sempre) | 422once (só a 1ª) | ok
#   FAKE_GH_COMMENT: ok | fail
cat > "$T/fake-gh" <<'SH'
#!/usr/bin/env bash
echo "$*" >> "$FAKE_DIR/gh.calls"
case "$1 ${2:-}" in
  "api repos/:owner/:repo/pulls/"*)
    n="$(cat "$FAKE_DIR/gh.api.n" 2>/dev/null || echo 0)"; n=$((n+1)); echo "$n" > "$FAKE_DIR/gh.api.n"
    cat > "$FAKE_DIR/gh.api.payload.$n"
    mode="${FAKE_GH_API:-ok}"
    if [ "$mode" = 422 ] || { [ "$mode" = 422once ] && [ "$n" = 1 ]; }; then
      echo "gh: Unprocessable Entity (HTTP 422)" >&2
      printf '{"message":"Unprocessable Entity","errors":["MOTIVO-FIXTURE: review body rejected"],"status":"422"}'
      exit 1
    fi
    printf '{"id":1,"state":"COMMENTED"}\n' ;;
  "api repos/:owner/:repo"*)
    printf 'private\n' ;;
  "pr comment")
    cat > "$FAKE_DIR/gh.comment.body"
    if [ "${FAKE_GH_COMMENT:-ok}" = fail ]; then
      echo "gh: Resource not accessible (HTTP 403)" >&2; exit 1
    fi
    echo "https://github.com/x/y/pull/1#issuecomment-1" ;;
  *) echo "fake-gh: chamada inesperada: $*" >&2; exit 9 ;;
esac
SH
chmod +x "$T/fake-agy" "$T/fake-claude" "$T/fake-gh"
ln -s "$T/fake-agy" "$BIN/agy"; ln -s "$T/fake-claude" "$BIN/claude"; ln -s "$T/fake-gh" "$BIN/gh"

# --- repo: base com 1 js; feature muda o js ------------------------------------
R="$T/repo"; mkdir -p "$R/src" "$R/.agent/memory"
git -C "$R" init -q
git -C "$R" config user.email rc6@fixture.local
git -C "$R" config user.name  rc6-fixture
printf '# RULES_INDEX\n' > "$R/.agent/memory/RULES_INDEX.md"
printf '# ANTI_PATTERNS_INDEX\n' > "$R/.agent/memory/ANTI_PATTERNS_INDEX.md"
printf 'export const a = 0;\n' > "$R/src/a.js"
git -C "$R" add -A; git -C "$R" commit -qm base; git -C "$R" branch -M main
git -C "$R" checkout -qb feature
printf 'export const a = 1;\nexport const b = 2;\n' > "$R/src/a.js"
git -C "$R" add -A; git -C "$R" commit -qm feature

run() {  # run <nome> <FAKE_GH_API> <FAKE_GH_COMMENT>
  local name="$1"
  D="$T/out-$name"; mkdir -p "$D"
  RC=0
  ( cd "$R" && PATH="$ISOPATH" FAKE_DIR="$D" FAKE_GH_API="$2" FAKE_GH_COMMENT="$3" TMPDIR="$D" \
      RC6_MAIN=main RC6_SELECTOR=0 RC6_SKIP_PROBE=1 RC6_AB=0 RC6_REFLECT=0 RC6_JITTER=0 \
      RC6_POST_RETRIES=2 RC6_POST_BACKOFF=0 RC6_STATUS_FILE="$D/status.jsonl" \
      bash "$SCRIPT" 1 --post --json-out="$D/verdict.json" > "$D/out.txt" 2> "$D/err.txt" ) || RC=$?
}
api_calls() { cat "$D/gh.api.n" 2>/dev/null || echo 0; }

echo "== A) 422 sempre, comentário de fallback funciona"
run A 422 ok
[ "$RC" = 0 ] && ok "exit 0 — o veredito chegou ao PR" || bad "exit $RC (esperado 0)"
[ "$(api_calls)" = 3 ] && ok "1 tentativa + 2 retries antes do fallback" || bad "tentativas=$(api_calls) (esperado 3)"
grep -q 'MOTIVO-FIXTURE' "$D/err.txt" && ok "motivo do 422 (corpo em STDOUT do gh) aparece no log" \
  || bad "motivo do 422 NÃO apareceu no log — a causa continua invisível"
[ -s "$D/gh.comment.body" ] && grep -q 'RC6 — Independent AI Review' "$D/gh.comment.body" \
  && ok "gh pr comment recebeu o corpo do veredito" || bad "fallback não publicou o corpo do RC6"
grep -q 'fallback' "$D/err.txt" && ok "log declara que foi fallback" || bad "fallback silencioso"

echo "== B) 422 transitório: o retry basta"
run B 422once ok
[ "$RC" = 0 ] && ok "exit 0" || bad "exit $RC (esperado 0)"
[ "$(api_calls)" = 2 ] && ok "2ª tentativa passou" || bad "tentativas=$(api_calls) (esperado 2)"
[ ! -e "$D/gh.comment.body" ] && ok "sem comentário de fallback (a review foi publicada)" \
  || bad "fallback usado sem necessidade — duplicaria o veredito"
grep -q 'posted RC6 review' "$D/out.txt" && ok "saída confirma a review" || bad "sem confirmação de review"

echo "== C) 422 sempre e o comentário também falha"
run C 422 fail
[ "$RC" = 1 ] && ok "exit 1 — falha real continua sendo falha" || bad "exit $RC (esperado 1)"
grep -q 'MOTIVO-FIXTURE' "$D/err.txt" && ok "motivo do 422 no log" || bad "motivo ausente"
[ -s "$D/rc6_review_pr1.json" ] && ok "veredito preservado em arquivo (nada se perde)" \
  || bad "veredito NÃO preservado: $(ls "$D" | tr '\n' ' ')"

echo
echo "rc6-post-fallback: $pass passaram, $fail falharam"
[ "$fail" = 0 ]
