#!/usr/bin/env bash
# engine-providers.test.sh — offline tests for codex, gemini, and openai providers (T3.3).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE="$ROOT/scripts/lib/engine-core.sh"
SO="$ROOT/scripts/second-opinion.sh"
AI="$ROOT/scripts/ai-review.sh"

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

PASS=0; FAIL=0
ok()   { printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '  FAIL %s\n' "$1"; FAIL=$((FAIL+1)); }

# Isolated PATH: keep python3/git/bash, exclude any real agy/claude/codex/gemini binaries.
BIN="$T/bin"
mkdir -p "$BIN"
for cmd in python3 git bash; do
  p="$(command -v "$cmd" 2>/dev/null || true)"
  [ -n "$p" ] && ln -sf "$p" "$BIN/$cmd"
done
ISOPATH="$BIN:/usr/bin:/bin"

# Verify real agy/claude are not leaked in ISOPATH
if PATH="$ISOPATH" command -v agy >/dev/null 2>&1 || PATH="$ISOPATH" command -v claude >/dev/null 2>&1; then
  echo "test setup error: agy or claude found in ISOPATH ($ISOPATH)" >&2
  exit 2
fi

# =============================================================================
# 1. codex provider
# =============================================================================
echo "== 1. codex provider =="
CODEX_BIN="$T/bin_codex"
mkdir -p "$CODEX_BIN"
cp -P "$BIN/"* "$CODEX_BIN/" 2>/dev/null || true

cat > "$CODEX_BIN/codex" <<'SH'
#!/usr/bin/env bash
cat >/dev/null
printf '{"summary":"codex review ok","findings":[{"section":"Plan","quote":"T3.3","severity":"low","kind":"risk","issue":"minor note","suggestion":"keep clean"}]}\n'
SH
chmod +x "$CODEX_BIN/codex"
CODEX_PATH="$CODEX_BIN:/usr/bin:/bin"

# 1a. probe_engines + pick_default_engine + run_engine codex
mkdir -p "$T/wd_codex"
codex_unit_out="$(
  PATH="$CODEX_PATH" bash -c '
    set -euo pipefail
    WORKDIR="$1"; PASSB_TIMEOUT=30; IDX_LINE_MAX=80
    source "$2"
    probe_engines
    def="$(pick_default_engine)"
    printf "HAVE_CODEX=%s HAVE_AGY=%s HAVE_CLAUDE=%s DEF=%s\n" \
      "$HAVE_CODEX" "$HAVE_AGY" "$HAVE_CLAUDE" "$def"
    printf "Review this diff\n" > "$WORKDIR/prompt.txt"
    run_engine codex "$WORKDIR/prompt.txt" "$WORKDIR/out.json"
    cat "$WORKDIR/out.json"
  ' _ "$T/wd_codex" "$CORE" 2>"$T/codex_unit.err"
)"
rc=$?

if [ "$rc" -eq 0 ] && printf '%s' "$codex_unit_out" | grep -q 'HAVE_CODEX=1 HAVE_AGY=0 HAVE_CLAUDE=0 DEF=codex'; then
  ok "probe_engines sets HAVE_CODEX=1, HAVE_AGY=0, HAVE_CLAUDE=0 and pick_default_engine=codex"
else
  bad "probe/pick codex failed (rc=$rc): $codex_unit_out | $(cat "$T/codex_unit.err")"
fi

if python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert isinstance(d.get("findings"), list)' "$T/wd_codex/out.json" 2>/dev/null; then
  ok "run_engine codex writes valid JSON containing findings"
else
  bad "run_engine codex output invalid: $(cat "$T/wd_codex/out.json" 2>/dev/null)"
fi

# 1b. second-opinion.sh with codex on temp spec dir containing spec.md + plan.md
SD="$T/spec_codex"
mkdir -p "$SD"
printf '# Spec 999\n\n## Acceptance\n1. T3.3 works.\n' > "$SD/spec.md"
printf '# Plan\n\n- T3.3 tests providers.\n' > "$SD/plan.md"

so_rc=0
PATH="$CODEX_PATH" bash "$SO" --artifact plan --spec-dir "$SD" > "$T/so_codex.json" 2>"$T/so_codex.err" || so_rc=$?
if [ "$so_rc" -eq 0 ] && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d.get("engine")=="codex" and isinstance(d.get("findings"), list)' "$T/so_codex.json" 2>/dev/null; then
  ok "second-opinion.sh succeeds using codex"
else
  bad "second-opinion.sh codex failed (rc=$so_rc): $(cat "$T/so_codex.json" 2>/dev/null) | $(cat "$T/so_codex.err" 2>/dev/null)"
fi

# 1c. ai-review.sh with codex on temp git repo with 1 .ts commit
REPO="$T/repo_codex"
mkdir -p "$REPO/src"
git -C "$REPO" init -q
git -C "$REPO" config user.email "test@example.com"
git -C "$REPO" config user.name "Test"
printf 'export const base = 1;\n' > "$REPO/src/base.ts"
git -C "$REPO" add -A
git -C "$REPO" commit -qm "base"
git -C "$REPO" branch -M main
git -C "$REPO" checkout -qb feat
printf 'export function greet(name: string) { if (!name) return "hi"; return "hi " + name; }\n' > "$REPO/src/greet.ts"
git -C "$REPO" add -A
git -C "$REPO" commit -qm "add greet"

ai_rc=0
(cd "$REPO" && PATH="$CODEX_PATH" RC6_SKIP_PROBE=1 RC6_SELECTOR=0 RC6_MAIN=main bash "$AI" --json-out="$T/rc6.json" > "$T/ai_stdout.json" 2>"$T/ai_stderr.log") || ai_rc=$?
if [ "$ai_rc" -eq 0 ] \
   && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
c = d.get("coverage", {})
assert d.get("engine") == "codex", d.get("engine")
assert c.get("partial") is False, c
assert c.get("per_pass", {}).get("A", {}).get("ok") == 1, c
' "$T/rc6.json" 2>/dev/null \
   && grep -q 'VERDICT coverage=full' "$T/ai_stderr.log"; then
  ok "ai-review.sh runs Pass A with codex and reports coverage=full"
else
  bad "ai-review.sh codex failed (rc=$ai_rc): json=$(cat "$T/rc6.json" 2>/dev/null) err=$(tail -n 10 "$T/ai_stderr.log" 2>/dev/null)"
fi

# =============================================================================
# 2. gemini provider
# =============================================================================
echo "== 2. gemini provider =="
GEM_BIN="$T/bin_gemini"
mkdir -p "$GEM_BIN"
cp -P "$BIN/"* "$GEM_BIN/" 2>/dev/null || true

cat > "$GEM_BIN/gemini" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = "--help" ]; then
  echo "usage: gemini [--model M] [--output-format json] -p PROMPT"
  exit 0
fi
if [ "${FAKE_GEMINI_MODE:-raw}" = "fenced" ]; then
  python3 -c '
import json
inner = json.dumps({"summary": "gemini fenced", "findings": [{"file": "a.ts", "line": 1, "severity": "low", "issue": "fenced test"}]})
print(json.dumps({"response": "```json\n" + inner + "\n```"}))
'
else
  printf '{"summary":"gemini raw","findings":[{"file":"a.ts","line":1,"severity":"low","issue":"raw test"}]}\n'
fi
SH
chmod +x "$GEM_BIN/gemini"
GEM_PATH="$GEM_BIN:/usr/bin:/bin"

mkdir -p "$T/wd_gemini"
gem_out="$(
  PATH="$GEM_PATH" bash -c '
    set -euo pipefail
    WORKDIR="$1"; PASSB_TIMEOUT=30; IDX_LINE_MAX=80
    source "$2"
    probe_engines
    printf "HAVE_GEMINI=%s GEMINI_JSON=%s\n" "$HAVE_GEMINI" "$GEMINI_JSON"
    printf "Review prompt\n" > "$WORKDIR/prompt.txt"
    FAKE_GEMINI_MODE=raw run_engine gemini "$WORKDIR/prompt.txt" "$WORKDIR/raw_out.json"
    FAKE_GEMINI_MODE=fenced run_engine gemini "$WORKDIR/prompt.txt" "$WORKDIR/fenced_out.json"
  ' _ "$T/wd_gemini" "$CORE" 2>"$T/gem.err"
)"
gem_rc=$?

if [ "$gem_rc" -eq 0 ] && printf '%s' "$gem_out" | grep -q 'HAVE_GEMINI=1 GEMINI_JSON=1'; then
  ok "probe_engines sets HAVE_GEMINI=1 and GEMINI_JSON=1"
else
  bad "gemini probe failed (rc=$gem_rc): $gem_out | $(cat "$T/gem.err")"
fi

if python3 -c '
import json, sys
r = json.load(open(sys.argv[1]))
f = json.load(open(sys.argv[2]))
assert r["summary"] == "gemini raw" and len(r["findings"]) == 1
assert f["summary"] == "gemini fenced" and len(f["findings"]) == 1
' "$T/wd_gemini/raw_out.json" "$T/wd_gemini/fenced_out.json" 2>/dev/null; then
  ok "run_engine gemini unwraps both raw and fenced JSON cleanly"
else
  bad "gemini unwrap failed: raw=$(cat "$T/wd_gemini/raw_out.json" 2>/dev/null) fenced=$(cat "$T/wd_gemini/fenced_out.json" 2>/dev/null)"
fi

# =============================================================================
# 3. openai provider (offline/unit)
# =============================================================================
echo "== 3. openai provider =="
mkdir -p "$T/wd_openai"

# 3a. HAVE_OPENAI probe checks
oai_probe="$(
  PATH="$ISOPATH" bash -c '
    set -euo pipefail
    source "$1"
    unset RC6_LLM_BASE_URL RC6_ENGINE_OPENAI || true
    probe_engines; p0="$HAVE_OPENAI"
    RC6_LLM_BASE_URL="http://127.0.0.1:9999/v1" probe_engines; p1="$HAVE_OPENAI"
    RC6_LLM_BASE_URL="http://127.0.0.1:9999/v1" RC6_ENGINE_OPENAI=0 probe_engines; p2="$HAVE_OPENAI"
    printf "unset=%s set=%s disabled=%s\n" "$p0" "$p1" "$p2"
  ' _ "$CORE" 2>"$T/oai_probe.err"
)"
if [ "$oai_probe" = "unset=0 set=1 disabled=0" ]; then
  ok "HAVE_OPENAI probe: unset=0, base_url=1, RC6_ENGINE_OPENAI=0 -> 0"
else
  bad "HAVE_OPENAI probe unexpected: $oai_probe | $(cat "$T/oai_probe.err")"
fi

# 3b. unwrap_structured openai + usage output
python3 -c '
import json, sys
env = {
    "choices": [{"message": {"content": json.dumps({"summary": "oai ok", "findings": []})}}],
    "usage": {"prompt_tokens": 120, "completion_tokens": 30},
}
json.dump(env, open(sys.argv[1], "w"))
' "$T/wd_openai/raw.json"

oai_unwrap="$(
  PATH="$ISOPATH" bash -c '
    set -euo pipefail
    source "$1"
    unwrap_structured openai "$2" "$3"
  ' _ "$CORE" "$T/wd_openai/raw.json" "$T/wd_openai/out.json" 2>"$T/oai_unwrap.err"
)"
if [ "$oai_unwrap" = "input=120 output=30" ] \
   && python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["summary"]=="oai ok" and d["findings"]==[]' "$T/wd_openai/out.json" 2>/dev/null; then
  ok "unwrap_structured openai extracts JSON and prints input=120 output=30"
else
  bad "unwrap_structured openai failed: out=$oai_unwrap err=$(cat "$T/oai_unwrap.err")"
fi

# 3c. classify_engine_err for 429 and 503
oai_cls="$(
  PATH="$ISOPATH" bash -c '
    set -euo pipefail
    WORKDIR="$1"
    source "$2"
    ENGINE_KILLED=0
    printf "HTTP code 429: rate limit\n" > "$WORKDIR/openai.err"
    c429="$(classify_engine_err openai)"
    printf "HTTP code 503: unavailable\n" > "$WORKDIR/openai.err"
    c503="$(classify_engine_err openai)"
    printf "c429=%s c503=%s\n" "$c429" "$c503"
  ' _ "$T/wd_openai" "$CORE"
)"
if [ "$oai_cls" = "c429=quota c503=transient" ]; then
  ok "classify_engine_err maps 429->quota and 503->transient"
else
  bad "classify_engine_err unexpected: $oai_cls"
fi

# =============================================================================
# 4. free-text mode (build_engine_args /dev/null) & agy probe skip
# =============================================================================
echo "== 4. free-text mode & agy probe skip =="

# 4a. Free-text mode with codex and gemini shims returning plain prose
FREE_BIN="$T/bin_freetext"
mkdir -p "$FREE_BIN"
cp -P "$BIN/"* "$FREE_BIN/" 2>/dev/null || true

cat > "$FREE_BIN/codex" <<'SH'
#!/usr/bin/env bash
cat >/dev/null
printf 'Plain prose response from codex: everything looks clean.\n'
SH
cat > "$FREE_BIN/gemini" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = "--help" ]; then
  echo "usage: gemini [--model M] [--output-format json] -p PROMPT"
  exit 0
fi
printf 'Plain prose response from gemini: everything looks clean.\n'
SH
chmod +x "$FREE_BIN/codex" "$FREE_BIN/gemini"
FREE_PATH="$FREE_BIN:/usr/bin:/bin"

mkdir -p "$T/wd_freetext"
free_rc=0
PATH="$FREE_PATH" bash -c '
  set -euo pipefail
  WORKDIR="$1"; PASSB_TIMEOUT=30; AGY_TIMEOUT=30; RC6_AGY_MODEL=test; IDX_LINE_MAX=80
  source "$2"
  probe_engines
  build_engine_args /dev/null
  printf "Summarize this change\n" > "$WORKDIR/prompt.txt"
  run_engine codex "$WORKDIR/prompt.txt" "$WORKDIR/codex_free.txt"
  run_engine gemini "$WORKDIR/prompt.txt" "$WORKDIR/gemini_free.txt"
' _ "$T/wd_freetext" "$CORE" 2>"$T/freetext.err" || free_rc=$?

expected_codex_prose="Plain prose response from codex: everything looks clean."
expected_gemini_prose="Plain prose response from gemini: everything looks clean."
actual_codex_prose="$(cat "$T/wd_freetext/codex_free.txt" 2>/dev/null || true)"
actual_gemini_prose="$(cat "$T/wd_freetext/gemini_free.txt" 2>/dev/null || true)"

if [ "$free_rc" -eq 0 ] \
   && [ "$actual_codex_prose" = "$expected_codex_prose" ] \
   && [ "$actual_gemini_prose" = "$expected_gemini_prose" ]; then
  ok "free-text mode (build_engine_args /dev/null) writes plain prose verbatim for codex and gemini"
else
  bad "free-text mode failed (rc=$free_rc): codex='$actual_codex_prose' gemini='$actual_gemini_prose' err=$(cat "$T/freetext.err" 2>/dev/null)"
fi

# 4b. agy probe skip when RC6_ENGINE=codex (without RC6_SKIP_PROBE=1)
AGY_SKIP_BIN="$T/bin_agy_skip"
mkdir -p "$AGY_SKIP_BIN"
cp -P "$CODEX_BIN/"* "$AGY_SKIP_BIN/" 2>/dev/null || true

cat > "$AGY_SKIP_BIN/agy" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = "--help" ]; then
  echo "usage: agy [--sandbox] [--json-schema] [--output-format] [--disable-slash-commands]"
  exit 0
fi
: > "${AGY_SENTINEL:?}"
exit 1
SH
chmod +x "$AGY_SKIP_BIN/agy"
AGY_SKIP_PATH="$AGY_SKIP_BIN:/usr/bin:/bin"

skip_rc=0
(cd "$REPO" && PATH="$AGY_SKIP_PATH" AGY_SENTINEL="$T/agy_called" RC6_ENGINE=codex RC6_SELECTOR=0 RC6_MAIN=main bash "$AI" --json-out="$T/rc6_skip.json" > "$T/ai_skip_stdout.json" 2>"$T/ai_skip_stderr.log") || skip_rc=$?
if [ "$skip_rc" -eq 0 ] \
   && [ ! -e "$T/agy_called" ] \
   && python3 -c '
import json, sys
d = json.load(open(sys.argv[1]))
c = d.get("coverage", {})
assert d.get("engine") == "codex", d.get("engine")
assert c.get("partial") is False, c
assert c.get("per_pass", {}).get("A", {}).get("ok") == 1, c
' "$T/rc6_skip.json" 2>/dev/null; then
  ok "ai-review.sh with RC6_ENGINE=codex skips agy probe without RC6_SKIP_PROBE=1"
else
  bad "agy probe skip failed (rc=$skip_rc, sentinel_exists=$([ -e "$T/agy_called" ] && echo 1 || echo 0)): json=$(cat "$T/rc6_skip.json" 2>/dev/null) err=$(tail -n 10 "$T/ai_skip_stderr.log" 2>/dev/null)"
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
