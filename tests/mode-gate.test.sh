#!/usr/bin/env bash
# mode-gate.test.sh — spec 001 slice A, fecha PO-1 e PO-2.
#
#   bash tests/mode-gate.test.sh              casos de decisão (PO-1)
#   bash tests/mode-gate.test.sh --degraded   casos degradados: nenhum pode bloquear (PO-2)

set -uo pipefail
cd "$(dirname "$0")/.." || exit 1

GATE="./scripts/mode-gate.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0

ok_field() { printf '%s' "$1" | python3 -c 'import json,sys; print(str(json.load(sys.stdin)["ok"]).lower())' 2>/dev/null; }

check() { # $1=nome  $2=esperado(true|false)  $3=saida
  local got; got="$(ok_field "$3")"
  if [ "$got" = "$2" ]; then
    PASS=$((PASS+1)); printf '  ok   %s\n' "$1"
  else
    FAIL=$((FAIL+1)); printf '  FAIL %s — esperado ok=%s, veio ok=%s\n       %s\n' "$1" "$2" "${got:-<vazio>}" "$3"
  fi
}

mk_state() { # $1=arquivo  $2=mode  $3=spec_dir  $4=loaded(1|0)
  local gates='"quality_gates": {"index_loaded_at": "2026-09-19T10:00:00Z"}'
  [ "$4" = "0" ] && gates='"quality_gates": {}'
  cat > "$1" <<JSON
{"project": "t", $gates,
 "session": {"mode": "$2", "status": "$2", "spec_dir": "$3"}}
JSON
}

if [ "${1:-}" = "--degraded" ]; then
  echo "PO-2 — degradados nunca bloqueiam:"

  check "state.json ausente" true "$($GATE --state "$TMP/nao-existe.json" --skill devflow-code)"

  printf 'isto nao e json {{{' > "$TMP/bad.json"
  check "JSON malformado" true "$($GATE --state "$TMP/bad.json" --skill devflow-code)"

  printf '{"session":{"mode":"coding","campo_desconhecido":42},"quality_gates":{"index_loaded_at":"x"}}' > "$TMP/unknown.json"
  check "campo desconhecido" true "$($GATE --state "$TMP/unknown.json" --skill devflow-code)"

  printf '' > "$TMP/empty.json"
  check "state vazio" true "$($GATE --state "$TMP/empty.json" --skill devflow-code)"

  printf '[1,2,3]' > "$TMP/arr.json"
  check "JSON que nao e objeto" true "$($GATE --state "$TMP/arr.json" --skill devflow-code)"

  mk_state "$TMP/ok.json" coding "" 1
  check "skill desconhecida" true "$($GATE --state "$TMP/ok.json" --skill devflow-inexistente)"

  mk_state "$TMP/ok2.json" coding "" 1
  check "kill switch MODE_GATE=0" true "$(MODE_GATE=0 $GATE --state "$TMP/ok2.json" --skill devflow-spec --to specifying)"
else
  echo "PO-1 — decisões:"

  mk_state "$TMP/happy.json" coding "" 1
  check "caso feliz: coding + devflow-code" true "$($GATE --state "$TMP/happy.json" --skill devflow-code --to coding)"

  mk_state "$TMP/nb.json" coding "" 0
  check "violação: bootstrap não rodou" false "$($GATE --state "$TMP/nb.json" --skill devflow-code --to coding)"

  mk_state "$TMP/mm.json" coding "" 1
  check "violação: skill não cobre o modo alvo" false "$($GATE --state "$TMP/mm.json" --skill devflow-spec --to coding)"

  mk_state "$TMP/mm2.json" coding "" 1
  check "violação: skill incoerente com o modo corrente (sem --to)" false "$($GATE --state "$TMP/mm2.json" --skill devflow-spec)"

  mk_state "$TMP/tr.json" coding "" 1
  check "transição legítima concedida pelo operador (coding → specifying)" true "$($GATE --state "$TMP/tr.json" --skill devflow-spec --to specifying)"

  mk_state "$TMP/sd.json" planning "plans/specs/nao-existe" 1
  check "violação: spec_dir inexistente" false "$($GATE --state "$TMP/sd.json" --skill devflow-plan --to planning)"

  SPEC="$TMP/spec"; mkdir -p "$SPEC"
  printf 'ac: x\nstatus: [ ] open\n' > "$SPEC/spec.md"
  mk_state "$TMP/po.json" coding "$SPEC" 1
  check "violação: PO aberta em coding" false "$($GATE --state "$TMP/po.json" --skill devflow-code --to coding)"

  printf 'ac: x\nstatus: [x] done\n' > "$SPEC/spec.md"
  check "PO fechada: passa" true "$($GATE --state "$TMP/po.json" --skill devflow-code --to coding)"

  mk_state "$TMP/core.json" distillation "" 1
  check "núcleo /devflow opera em qualquer modo" true "$($GATE --state "$TMP/core.json" --skill devflow --to distillation)"

  check "stdin em vez de --state" true "$(cat "$TMP/happy.json" | $GATE --skill devflow-code --to coding)"

  # ---- Wave 3 T3.3: devflow-review + flow/tier + unknown flow ----
  mk_state_flow() { # $1=file $2=mode $3=spec_dir $4=loaded(1|0) $5=flow $6=tier(empty|0|1|2)
    local gates='"quality_gates": {"index_loaded_at": "2026-09-19T10:00:00Z"}'
    [ "$4" = "0" ] && gates='"quality_gates": {}'
    local tier_kv=""
    [ -n "${6:-}" ] && tier_kv=", \"tier\": $6"
    cat > "$1" <<JSON
{"project": "t", $gates,
 "session": {"mode": "$2", "status": "$2", "spec_dir": "$3", "flow": "$5"$tier_kv}}
JSON
  }
  json_py() { printf '%s' "$1" | python3 -c "import json,sys; d=json.load(sys.stdin); print($2)" 2>/dev/null; }

  mk_state "$TMP/rev_ok.json" reviewing "" 1
  check "devflow-review permitido em mode=reviewing" true "$($GATE --state "$TMP/rev_ok.json" --skill devflow-review --to reviewing)"

  mk_state "$TMP/rev_bad.json" coding "" 1
  rev_bad_out="$($GATE --state "$TMP/rev_bad.json" --skill devflow-review)"
  check "devflow-review rejeitado em mode=coding" false "$rev_bad_out"
  if [[ "$(json_py "$rev_bad_out" 'd.get("reason") or ""')" == *"skill_mode_mismatch"* ]]; then
    PASS=$((PASS+1)); printf '  ok   devflow-review em coding traz reason=skill_mode_mismatch\n'
  else
    FAIL=$((FAIL+1)); printf '  FAIL devflow-review em coding sem skill_mode_mismatch: %s\n' "$rev_bad_out"
  fi

  mk_state_flow "$TMP/vs_t0.json" coding "" 1 "vibe-safe" 0
  vs_t0_out="$($GATE --state "$TMP/vs_t0.json" --skill devflow-code --to coding)"
  check "vibe-safe tier=0: devflow-code passa sem spec_dir" true "$vs_t0_out"
  if [ "$(json_py "$vs_t0_out" '"DEGRADED:po_scan_no_spec_dir" not in (d.get("marks") or [])')" = "True" ]; then
    PASS=$((PASS+1)); printf '  ok   vibe-safe tier=0 sem DEGRADED:po_scan_no_spec_dir\n'
  else
    FAIL=$((FAIL+1)); printf '  FAIL vibe-safe tier=0 emitiu DEGRADED:po_scan_no_spec_dir: %s\n' "$vs_t0_out"
  fi

  mk_state_flow "$TMP/vs_t1_plan.json" planning "" 1 "vibe-safe" 1
  check "vibe-safe tier=1: devflow-code permitido em planning" true "$($GATE --state "$TMP/vs_t1_plan.json" --skill devflow-code --to planning)"

  mk_state_flow "$TMP/vs_t1_spec.json" specifying "" 1 "vibe-safe" 1
  check "vibe-safe tier=1: devflow-code permitido em specifying" true "$($GATE --state "$TMP/vs_t1_spec.json" --skill devflow-code --to specifying)"

  mk_state_flow "$TMP/vs_t1_nb.json" planning "" 0 "vibe-safe" 1
  check "vibe-safe tier=1: ainda bloqueia sem bootstrap" false "$($GATE --state "$TMP/vs_t1_nb.json" --skill devflow-code --to planning)"

  SPEC_VS="$TMP/spec_vs"; mkdir -p "$SPEC_VS"
  printf 'ac: x\nstatus: [ ] open\n' > "$SPEC_VS/spec.md"
  mk_state_flow "$TMP/vs_t1_po.json" coding "$SPEC_VS" 1 "vibe-safe" 1
  check "vibe-safe tier=1: ainda bloqueia PO aberta" false "$($GATE --state "$TMP/vs_t1_po.json" --skill devflow-code --to coding)"

  mk_state_flow "$TMP/vs_t2_plan.json" planning "" 1 "vibe-safe" 2
  check "vibe-safe tier=2: devflow-code rejeitado em planning (strict)" false "$($GATE --state "$TMP/vs_t2_plan.json" --skill devflow-code --to planning)"

  mk_state_flow "$TMP/unk_flow.json" coding "" 1 "experimental" ""
  unk_out="$($GATE --state "$TMP/unk_flow.json" --skill devflow-code --to coding)"
  check "flow desconhecido (experimental): fail-open ok=true" true "$unk_out"
  if [ "$(json_py "$unk_out" '"DEGRADED:unknown_flow" in (d.get("marks") or [])')" = "True" ]; then
    PASS=$((PASS+1)); printf '  ok   flow desconhecido marca DEGRADED:unknown_flow\n'
  else
    FAIL=$((FAIL+1)); printf '  FAIL flow desconhecido sem DEGRADED:unknown_flow: %s\n' "$unk_out"
  fi
fi

printf '\n%d passaram, %d falharam\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
