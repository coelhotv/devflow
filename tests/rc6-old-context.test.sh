#!/usr/bin/env bash
# rc6-old-context.test.sh — Offline suite for Fase 2 (Surgical Old-Side Context:
# base function definitions on rewrites/renames/drops + removed exported symbols callers).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="$ROOT/scripts/rc6_graph_context.py"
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

chmod +x "$T/fake-agy" "$T/fake-claude"
ln -s "$T/fake-agy" "$BIN/agy"
ln -s "$T/fake-claude" "$BIN/claude"

mk_old_repo() {
  local R="$T/repo"
  rm -rf "$R"
  mkdir -p "$R/src" "$R/.agent/memory"
  git -C "$R" init -q
  git -C "$R" config user.email rc6@fixture.local
  git -C "$R" config user.name rc6-fixture
  printf '# RULES_INDEX\n' > "$R/.agent/memory/RULES_INDEX.md"
  printf '# ANTI_PATTERNS_INDEX\n' > "$R/.agent/memory/ANTI_PATTERNS_INDEX.md"

  # 60-line function to verify <= 45 line bounding on rewrite
  python3 - "$R/src/rewrite.ts" <<'PY'
import sys
lines = ["export function bigDoseCalc(x: number): number {\n"]
for i in range(1, 59):
    lines.append(f"  const step_{i} = x + {i};\n")
lines.append("  return step_58;\n}\n")
open(sys.argv[1], "w").writelines(lines)
PY

  # File with drops > 0 candidate (2-arg call reduced to 1-arg call)
  cat > "$R/src/drops.ts" <<'TS'
export function formatDosage(amount: number, unit: string): string {
  return `${amount} ${unit}`;
}
export function renderDosageLabel(n: number): string {
  return formatDosage(n, "mg");
}
TS

  # File with removed exports (one with caller outside chunk, one with zero external callers)
  cat > "$R/src/exports.ts" <<'TS'
export function legacyDoseHelper(v: number): number {
  return v * 2;
}
export const orphanUnusedExport = (v: number): number => v + 10;
export function keptExport(v: number): number {
  return v + 1;
}
TS

  # Untouched caller outside chunk
  cat > "$R/src/caller_outside.ts" <<'TS'
import { legacyDoseHelper } from "./exports";
export const callLegacy = (n: number) => legacyDoseHelper(n);
TS

  # Purely additive target file
  cat > "$R/src/additive.ts" <<'TS'
export const baseVal = 1;
TS

  git -C "$R" add -A
  git -C "$R" commit -qm "base"
  git -C "$R" branch -M main
  git -C "$R" checkout -qb feat/old-ctx

  # Rewrite bigDoseCalc (>= 15 deleted lines)
  cat > "$R/src/rewrite.ts" <<'TS'
export function bigDoseCalc(x: number): number {
  return x * 2;
}
TS

  # Drop argument on drops.ts (few deleted lines, relies on drops > 0 in cands.tsv)
  cat > "$R/src/drops.ts" <<'TS'
export function formatDosage(amount: number, unit?: string): string {
  return `${amount} ${unit ?? "mg"}`;
}
export function renderDosageLabel(n: number): string {
  return formatDosage(n);
}
TS

  # Remove legacyDoseHelper & orphanUnusedExport
  cat > "$R/src/exports.ts" <<'TS'
export function keptExport(v: number): number {
  return v + 1;
}
TS

  # Purely additive change
  cat > "$R/src/additive.ts" <<'TS'
export const baseVal = 1;
export const addedVal = 2;
export const anotherVal = 3;
TS

  git -C "$R" add -A
  git -C "$R" commit -qm "feat"
}

mk_old_repo
R="$T/repo"
BASE="$(git -C "$R" merge-base HEAD main)"

echo "[1/5] Rewrite (>=15 deleted lines) & drops > 0 emit BASE DEFINITION bounded to <= 45 lines"
git -C "$R" diff -M "$BASE" HEAD -- src/rewrite.ts src/drops.ts > "$T/diff1.txt"
printf 'src/rewrite.ts\nsrc/drops.ts\n' > "$T/files1.txt"
printf '1\t2\t1\tsrc/drops.ts\n0\t58\t1\tsrc/rewrite.ts\n' > "$T/cands1.tsv"
python3 "$HELPER" old-context "$T/diff1.txt" "$T/files1.txt" "$R" "$BASE" 8000 "$T/cands1.tsv" > "$T/out1.txt"
python3 - "$T/out1.txt" <<'PY' && ok "BASE DEFINITION emitted for rewrite and drops > 0, bounded <= 45 lines" || bad "BASE DEFINITION emitted for rewrite and drops > 0, bounded <= 45 lines"
import sys
txt = open(sys.argv[1]).read()
assert "### BASE DEFINITION: src/rewrite.ts:" in txt, txt
assert "### BASE DEFINITION: src/drops.ts:" in txt, txt
assert "export function bigDoseCalc" in txt, txt
assert "formatDosage(n, \"mg\")" in txt, txt
# Verify rewrite block has <= 45 body lines
blocks = txt.split("### BASE DEFINITION: ")
for blk in blocks[1:]:
    lines = [l for l in blk.splitlines()[1:] if l.strip() and not l.startswith("### ")]
    assert len(lines) <= 45, f"expected <= 45 lines, got {len(lines)}"
PY

echo "[2/5] Removed export (len >= 4) with untouched caller outside chunk emits HEAD reference"
git -C "$R" diff -M "$BASE" HEAD -- src/exports.ts > "$T/diff2.txt"
printf 'src/exports.ts\n' > "$T/files2.txt"
python3 "$HELPER" old-context "$T/diff2.txt" "$T/files2.txt" "$R" "$BASE" 6000 > "$T/out2.txt"
python3 - "$T/out2.txt" <<'PY' && ok "Removed export caller in HEAD emitted outside chunk" || bad "Removed export caller in HEAD emitted outside chunk"
import sys
txt = open(sys.argv[1]).read()
assert "### REMOVED EXPORT: legacyDoseHelper" in txt, txt
assert "src/caller_outside.ts:" in txt, txt
assert "keptExport" not in txt, txt
PY

echo "[3/5] Removed export with no external callers emits '0 remaining references in HEAD outside chunk'"
python3 - "$T/out2.txt" <<'PY' && ok "Zero external callers reported accurately" || bad "Zero external callers reported accurately"
import sys
txt = open(sys.argv[1]).read()
assert "### REMOVED EXPORT: orphanUnusedExport" in txt, txt
assert "0 remaining references in HEAD outside chunk" in txt, txt
PY

echo "[4/5] Purely additive diff emits 0 bytes"
git -C "$R" diff -M "$BASE" HEAD -- src/additive.ts > "$T/diff4.txt"
printf 'src/additive.ts\n' > "$T/files4.txt"
python3 "$HELPER" old-context "$T/diff4.txt" "$T/files4.txt" "$R" "$BASE" 6000 > "$T/out4.txt"
sz4="$(wc -c < "$T/out4.txt" | tr -d ' ')"
if [ "$sz4" -eq 0 ]; then
  ok "Purely additive diff emitted 0 bytes"
else
  bad "Purely additive diff emitted ${sz4}B instead of 0B"
fi

echo "[5/5] RC6_OLD_CONTEXT=1 injects OLD-SIDE CONTEXT in ai-review.sh; RC6_OLD_CONTEXT=0 disables it"
L5a="$T/log5a"; mkdir -p "$L5a"
(
  cd "$R"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L5a" FAKE_AGY_FILE="$T/default-agy.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_MAIN=main RC6_SELECTOR=0 RC6_REFLECT=0 RC6_AB=0 RC6_JITTER=0 RC6_OLD_CONTEXT=1 \
    bash "$SCRIPT" --tier2 --dry-run --json-out="$T/out5a.json" >/dev/null 2>&1
)
L5b="$T/log5b"; mkdir -p "$L5b"
(
  cd "$R"
  PATH="$ISOPATH" FAKE_LOG_DIR="$L5b" FAKE_AGY_FILE="$T/default-agy.json" FAKE_CLAUDE_FILE="$T/default-claude.json" \
    RC6_MAIN=main RC6_SELECTOR=0 RC6_REFLECT=0 RC6_AB=0 RC6_JITTER=0 RC6_OLD_CONTEXT=0 \
    bash "$SCRIPT" --tier2 --dry-run --json-out="$T/out5b.json" >/dev/null 2>&1
)
python3 - "$L5a/promptA.txt" "$L5a/promptB.txt" "$L5b/promptA.txt" "$L5b/promptB.txt" <<'PY' && ok "RC6_OLD_CONTEXT toggle verified in Pass A & Pass B" || bad "RC6_OLD_CONTEXT toggle verified in Pass A & Pass B"
import sys
pa_on, pb_on, pa_off, pb_off = [open(p).read() for p in sys.argv[1:5]]
assert "===== OLD-SIDE CONTEXT" in pa_on, "Pass A missing OLD-SIDE CONTEXT when enabled"
assert "===== OLD-SIDE CONTEXT" in pb_on, "Pass B missing OLD-SIDE CONTEXT when enabled"
assert "===== OLD-SIDE CONTEXT" not in pa_off, "Pass A has OLD-SIDE CONTEXT when disabled"
assert "===== OLD-SIDE CONTEXT" not in pb_off, "Pass B has OLD-SIDE CONTEXT when disabled"
PY

echo ""
echo "Summary: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
