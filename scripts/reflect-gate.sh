#!/usr/bin/env bash
# reflect-gate.sh — gate de reflexão determinístico do RC6 (spec 058).
#
# Lê na stdin o $MERGED do ai-review.sh ({"summary":…,"findings":[…]}) e devolve o
# mesmo JSON com `refuted` e `refutation` nos findings. Zero LLM, zero quota.
#
#   RC6_REFLECT=annotate  (default)  marca `refuted:true`, mantém o finding
#   RC6_REFLECT=drop                 remove o finding refutado
#   RC6_REFLECT=0                    desliga (passthrough puro)
#
# ⚠️ O INVARIANTE (FR-004). `refuted:true` exige CONTRA-PROVA POSITIVA: o verificador
# rodou, respondeu, e a resposta contradiz o finding. Qualquer outro desfecho — classe
# não reconhecida, verificador ausente, erro, timeout, credencial faltando, resultado
# ambíguo — deixa o finding PASSAR. O modo de falha inaceitável desta spec não é deixar
# passar um falso positivo (custa atenção); é refutar um achado verdadeiro (custa o bug
# em produção, com o carimbo do gate por cima). A assimetria é o produto.

set -uo pipefail

REFLECT_MODE="${RC6_REFLECT:-annotate}"
REFLECT_TIMEOUT="${RC6_REFLECT_TIMEOUT:-120}"
REPO_ROOT="${RC6_REPO_ROOT:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"

rlog() { printf 'reflect: %s\n' "$*" >&2; }   # FR-009

if [ "$REFLECT_MODE" = "0" ]; then
  rlog "desligado (RC6_REFLECT=0) — passthrough"
  cat
  exit 0
fi

# T010 unifica: quando o gate for sourced pelo ai-review.sh, o run_bounded de lá (que
# preserva o fd 3) já existe e esta definição não sobrescreve.
if ! declare -f run_bounded >/dev/null 2>&1; then
  run_bounded() {
    local secs="$1"; shift
    exec 3<&0
    "$@" <&3 & local cmd_pid=$!
    exec 3<&-
    ( sleep "$secs"; kill -TERM "$cmd_pid" 2>/dev/null ) & local wd_pid=$!
    wait "$cmd_pid" 2>/dev/null; local rc=$?
    kill "$wd_pid" 2>/dev/null; wait "$wd_pid" 2>/dev/null
    return "$rc"
  }
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/rc6-reflect.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/in.json"

# ---- T003 — classificador determinístico -------------------------------------
# Casa `issue`+`causation` contra padrões de classe. Sem LLM, sem heurística de
# similaridade. Classe não reconhecida => vazio => nenhum verificador roda => passa.
# Casar DUAS classes é ambiguidade, não escolha: vira `?` e também passa (FR-004).
python3 - "$WORK/in.json" > "$WORK/classes.tsv" <<'PY'
import json, re, sys, unicodedata

def norm(s):
    s = unicodedata.normalize('NFD', s or '')
    s = ''.join(c for c in s if unicodedata.category(c) != 'Mn')
    return s.lower()

PATTERNS = {
    'compile': [
        r'\bts\d{4}\b',
        r'syntax error', r'invalid syntax', r'sintaxe invalida',
        r'nao compila', r'quebra o build', r'falha no build',
    ],
    'schema': [
        r'\b42703\b',
        r'coluna\s+\S+\s+nao existe', r'column\s+\S+\s+does not exist',
        r'nao existe (?:em|na tabela)', r'tabela inexistente', r'relation .* does not exist',
        # T021 — a frase do FP do #801. O revisor nao disse "nao existe", disse "entra
        # sem verificacao"; o verificador ja resolvia (a coluna existe, HTTP 200) e quem
        # falhava era o classificador. Seguro por construcao: esta classe so refuta se a
        # coluna EXISTIR, e se existe a preocupacao do finding e vazia por definicao.
        r'sem verifica[cç]', r'nao (?:foi )?verificad', r'nao verificou',
    ],
}

data = json.load(open(sys.argv[1], encoding='utf-8'))
for i, f in enumerate(data.get('findings', [])):
    text = norm((f.get('issue') or '') + ' ' + (f.get('causation') or ''))
    hits = [c for c, pats in PATTERNS.items() if any(re.search(p, text) for p in pats)]
    cls = hits[0] if len(hits) == 1 else ('?' if len(hits) > 1 else '')
    print('\t'.join([str(i), cls, f.get('file', '')]))
PY

# ---- verificadores -----------------------------------------------------------
# Contrato: recebem o arquivo TSV dos findings da sua classe (idx \t file) e escrevem
# em stdout `idx \t OUTCOME \t evidência`.
#   REFUTED       contra-prova positiva; é o ÚNICO desfecho que refuta
#   INCONCLUSIVE  verificador rodou e não contradisse
#   UNAVAILABLE   pré-requisito ausente (credencial, tsconfig, binário)
#   ERROR         verificador quebrou
#   TIMEOUT       estourou RC6_REFLECT_TIMEOUT
# Nenhum outcome além de REFUTED altera o finding.

# T005 — verificador de compile. Reusa a LISTA de programas do strict-island.sh
# (R-283/R-284), não o script: aquele é gate de ratchet do repo inteiro, este pergunta
# uma coisa só — "há diagnóstico NESTE arquivo?".
#   sem diagnóstico no arquivo citado => o finding ("não compila") está errado => REFUTED
#   com diagnóstico                    => o finding pode estar certo => INCONCLUSIVE
# Teto de custo (T010/FR-007): UM tsc por PROGRAMA por run, não um por finding.
_reflect_program_for() {
  local rel="$1" dir root="${RC6_REPO_ROOT:-.}"
  dir="$(dirname "$rel")"
  while true; do
    if [ "$dir" = "." ] || [ "$dir" = "/" ]; then
      if [ -f "$root/tsconfig.strict.json" ]; then
        printf 'tsconfig.strict.json'
      elif [ -f "$root/tsconfig.json" ]; then
        printf 'tsconfig.json'
      else
        printf ''
      fi
      return 0
    fi
    if [ -f "$root/$dir/tsconfig.json" ]; then
      printf '%s/tsconfig.json' "$dir"
      return 0
    fi
    dir="$(dirname "$dir")"
  done
}

verify_compile() {
  local batch="$1"
  command -v npx >/dev/null 2>&1 || {
    awk -F'\t' '{print $1"\tUNAVAILABLE\tnpx não encontrado no PATH"}' "$batch"; return 0; }

  # agrupa por programa
  local progs=""
  while IFS=$'\t' read -r idx file; do
    local prog; prog="$(_reflect_program_for "$file")"
    if [ -z "$prog" ]; then
      printf '%s\tUNAVAILABLE\tarquivo %s não mapeia para nenhum programa tsc conhecido\n' "$idx" "$file"
      continue
    fi
    if [ ! -f "$REPO_ROOT/$prog" ]; then
      printf '%s\tUNAVAILABLE\ttsconfig ausente: %s\n' "$idx" "$prog"
      continue
    fi
    printf '%s\t%s\t%s\n' "$idx" "$file" "$prog" >> "$WORK/compile.batch"
    case " $progs " in *" $prog "*) ;; *) progs="$progs $prog" ;; esac
  done < "$batch"
  [ -f "$WORK/compile.batch" ] || return 0

  local prog
  for prog in $progs; do
    local safe out rc
    safe="$(printf '%s' "$prog" | tr '/.' '__')"
    out="$WORK/tsc.$safe.txt"
    ( cd "$REPO_ROOT" && npx tsc -p "$prog" --noEmit ) > "$out" 2>&1
    rc=$?
    # rc != 0 com diagnósticos é o caso NORMAL (o programa tem erros); rc != 0 SEM
    # nenhuma linha ': error TS' é o tsc falhando em rodar — indecidível, não refuta.
    # 🔴 REFUTED de compile é "o tsc rodou este programa e não reclamou DESTE arquivo".
    # Duas coisas se parecem com isso e não são, e ambas produziriam refutação FALSA:
    #   (a) o tsc não rodou (config quebrada, npx resolvendo outro binário — visto ao
    #       vivo: `npx tsc` num repo sem tsc local imprime banner e sai 0);
    #   (b) o tsc parou ANTES de tipar (erro de configuração TS5xxx/TS6xxx, que vem sem
    #       âncora `arquivo(linha,coluna)`), então "nenhum diagnóstico no arquivo" só
    #       significa que nada foi analisado.
    # Exigir prova de que o programa foi realmente tipado é o que mantém a assimetria.
    local diags cfg_only
    diags="$(grep -cE ': error TS' "$out" | tr -d ' ')"
    [ -n "$diags" ] || diags=0
    if [ "$rc" -eq 0 ] && [ -s "$out" ]; then
      awk -F'\t' -v p="$prog" '$3==p {print $1"\tERROR\ttsc -p "p" saiu 0 mas escreveu saída — provavelmente não é o tsc (npx resolveu outro binário)"}' "$WORK/compile.batch"
      continue
    fi
    if [ "$rc" -ne 0 ] && [ "$diags" -eq 0 ]; then
      awk -F'\t' -v p="$prog" '$3==p {print $1"\tERROR\ttsc -p "p" falhou sem emitir diagnóstico"}' "$WORK/compile.batch"
      continue
    fi
    # diagnóstico sem âncora arquivo(linha,coluna) = erro de CONFIGURAÇÃO, não de tipo
    cfg_only=0
    if [ "$diags" -gt 0 ] && ! grep -qE '^[^ ].*\([0-9]+,[0-9]+\): error TS' "$out"; then cfg_only=1; fi
    if [ "$cfg_only" -eq 1 ]; then
      awk -F'\t' -v p="$prog" '$3==p {print $1"\tERROR\ttsc -p "p" só emitiu erro de configuração (sem âncora arquivo:linha); o programa não chegou a ser tipado"}' "$WORK/compile.batch"
      continue
    fi
    while IFS=$'\t' read -r idx file fprog; do
      [ "$fprog" = "$prog" ] || continue
      if grep -qE "^$(printf '%s' "$file" | sed 's/[].[^$*\/]/\\&/g')\(.*: error TS" "$out"; then
        grep -E "^$(printf '%s' "$file" | sed 's/[].[^$*\/]/\\&/g')\([0-9]+,[0-9]+\): error TS" "$out" \
          | sed -E 's/^.*\(([0-9]+),[0-9]+\): error TS.*/\1/' \
          | while IFS= read -r dline; do
              [ -n "$dline" ] && printf '%s\t%s\t%s\n' "$idx" "$file" "$dline" >> "$WORK/tsc_hits.tsv"
            done
        printf '%s\tINCONCLUSIVE\ttsc -p %s reporta diagnóstico em %s; o finding pode estar certo\n' "$idx" "$prog" "$file"
      else
        printf '%s\tREFUTED\ttsc -p %s --noEmit: nenhum diagnóstico em %s (%s linhas de erro no programa, nenhuma neste arquivo)\n' \
          "$idx" "$prog" "$file" "$diags"
      fi
    done < "$WORK/compile.batch"
  done
}

# T006 — verificador de schema. Segue o gate de saída do R-295: o select EXECUTADO
# contra o PostgREST é a verdade, não o information_schema lido por tipo gerado.
#   HTTP 200  => o objeto EXISTE => o finding ("não existe") está errado => REFUTED
#   42703     => a coluna de fato não existe => o finding está CERTO => INCONCLUSIVE
#   42501     => grant faltando: não dá para saber => UNAVAILABLE (o finding passa)
#   PGRST205  => tabela inexistente: o finding pode estar certo => INCONCLUSIVE
verify_schema() {
  local batch="$1"
  local env_file="$REPO_ROOT/.env.local"
  local url="${SUPABASE_URL:-${VITE_SUPABASE_URL:-}}"
  local key="${SUPABASE_SERVICE_ROLE_KEY:-${VITE_SUPABASE_ANON_KEY:-}}"
  if [ -z "$url" ] || [ -z "$key" ]; then
    if [ -f "$env_file" ]; then
      local env_dump parsed_url parsed_key
      env_dump="$(python3 - "$env_file" <<'PYE'
import re, sys

vals = {}
with open(sys.argv[1], encoding="utf-8", errors="replace") as fh:
    for raw in fh:
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("export ") or line.startswith("export\t"):
            line = line[6:].lstrip()
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$", line)
        if not m:
            continue
        k, v = m.group(1), m.group(2).strip()
        if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
            v = v[1:-1]
        else:
            v = re.sub(r"\s+#.*$", "", v).strip()
        vals[k] = v.replace("\r", "").replace("\n", "")

u = vals.get("SUPABASE_URL") or vals.get("VITE_SUPABASE_URL") or ""
k = vals.get("SUPABASE_SERVICE_ROLE_KEY") or vals.get("SUPABASE_ANON_KEY") or vals.get("VITE_SUPABASE_ANON_KEY") or ""
print(u)
print(k)
PYE
)"
      parsed_url="$(printf '%s\n' "$env_dump" | sed -n '1p')"
      parsed_key="$(printf '%s\n' "$env_dump" | sed -n '2p')"
      url="${url:-$parsed_url}"
      key="${key:-$parsed_key}"
    fi
  fi
  if [ -z "$url" ] || [ -z "$key" ]; then
    awk -F'\t' '{print $1"\tUNAVAILABLE\tsem credencial Supabase (SUPABASE_URL/KEY ausentes e .env.local não legível)"}' "$batch"
    return 0
  fi

  local hdr_cfg="$WORK/curl.cfg"
  RC6_CURL_KEY="$key" python3 - "$hdr_cfg" <<'PYK'
import os, sys

cfg_path = sys.argv[1]
key = os.environ.get("RC6_CURL_KEY", "").replace("\r", "").replace("\n", "")
esc = key.replace("\\", "\\\\").replace('"', '\\"')
flags = os.O_WRONLY | os.O_CREAT | os.O_TRUNC | getattr(os, "O_NOFOLLOW", 0)
fd = os.open(cfg_path, flags, 0o600)
try:
    os.chmod(cfg_path, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        fh.write(f'header = "apikey: {esc}"\n')
        fh.write(f'header = "Authorization: Bearer {esc}"\n')
except Exception:
    try:
        os.close(fd)
    except OSError:
        pass
    raise
PYK

  while IFS=$'\t' read -r idx _file; do
    # O par tabela.coluna sai do texto do finding. Ambíguo (nenhum par, ou pares
    # divergentes) NÃO é chute: é AMBIGUOUS e o finding passa.
    local pair
    pair="$(python3 - "$WORK/in.json" "$idx" <<'PYX'
import json, re, sys, unicodedata
d = json.load(open(sys.argv[1], encoding='utf-8'))
f = d['findings'][int(sys.argv[2])]
raw = (f.get('issue') or '') + ' ' + (f.get('causation') or '')
cands = set()
for t, c in re.findall(r'\b([a-z][a-z0-9_]{2,})\.([a-z][a-z0-9_]{2,})\b', raw):
    cands.add((t, c))
if not cands:
    # forma "coluna `X` não existe em `Y`"
    def norm(s):
        s = unicodedata.normalize('NFD', s)
        return ''.join(ch for ch in s if unicodedata.category(ch) != 'Mn').lower()
    m = re.search(r'`([a-z0-9_]+)`[^`]{0,40}(?:em|na tabela)\s+`([a-z0-9_]+)`', norm(raw))
    if m:
        cands.add((m.group(2), m.group(1)))
print('%s.%s' % cands.pop() if len(cands) == 1 else '')
PYX
)"
    if [ -z "$pair" ]; then
      printf '%s\tAMBIGUOUS\tnão foi possível extrair um único par tabela.coluna do texto\n' "$idx"
      continue
    fi
    local tbl="${pair%%.*}" col="${pair##*.}" code body
    body="$(curl -s -m 20 --max-redirs 0 -K "$hdr_cfg" -w '\n%{http_code}' \
      "$url/rest/v1/$tbl?select=$col&limit=0" 2>/dev/null)"
    code="$(printf '%s' "$body" | tail -1)"
    body="$(printf '%s' "$body" | sed '$d' | head -c 200)"
    case "$code" in
      200) printf '%s\tREFUTED\tGET /rest/v1/%s?select=%s&limit=0 -> HTTP 200; o objeto EXISTE\n' "$idx" "$tbl" "$col" ;;
      400|401|403|404)
        case "$body" in
          *42703*)   printf '%s\tINCONCLUSIVE\t42703 confirma o finding: %s.%s não existe\n' "$idx" "$tbl" "$col" ;;
          *42501*)   printf '%s\tUNAVAILABLE\t42501 (grant): a credencial não enxerga %s; indecidível\n' "$idx" "$tbl" ;;
          *PGRST205*|*PGRST200*) printf '%s\tINCONCLUSIVE\t%s: objeto/relacionamento não resolvido\n' "$idx" "$code" ;;
          *)         printf '%s\tINCONCLUSIVE\tHTTP %s inesperado (corpo omitido)\n' "$idx" "$code" ;;
        esac ;;
      000) printf '%s\tUNAVAILABLE\tsem resposta do PostgREST (rede/timeout do curl)\n' "$idx" ;;
      *)   printf '%s\tINCONCLUSIVE\tHTTP %s não interpretável (corpo omitido)\n' "$idx" "$code" ;;
    esac
  done < "$batch"
  rm -f "$hdr_cfg"
}

# ---- T010 — teto de custo: 1 execução por verificador por run ----------------
: > "$WORK/verdicts.tsv"
for cls in compile schema; do
  awk -F'\t' -v c="$cls" '$2==c {print $1"\t"$3}' "$WORK/classes.tsv" > "$WORK/batch.$cls"
  [ -s "$WORK/batch.$cls" ] || continue
  n=$(wc -l < "$WORK/batch.$cls" | tr -d ' ')
  rlog "classe=$cls findings=$n — acionando verificador (1 execução)"
  if run_bounded "$REFLECT_TIMEOUT" "verify_$cls" "$WORK/batch.$cls" >> "$WORK/verdicts.tsv" 2>"$WORK/err.$cls"; then :; else
    rc=$?
    if [ "$rc" -ge 124 ]; then
      rlog "classe=$cls — TIMEOUT após ${REFLECT_TIMEOUT}s; findings PASSAM"
      awk -F'\t' -v t="$REFLECT_TIMEOUT" '{print $1"\tTIMEOUT\tverificador excedeu "t"s"}' "$WORK/batch.$cls" >> "$WORK/verdicts.tsv"
    else
      rlog "classe=$cls — verificador saiu $rc; findings PASSAM"
      awk -F'\t' -v r="$rc" '{print $1"\tERROR\tverificador saiu "r}' "$WORK/batch.$cls" >> "$WORK/verdicts.tsv"
    fi
  fi
done

# ---- T004 — núcleo assimétrico + T007 refutação citável + C4 determinístico ----
RC6_REPO_ROOT="$REPO_ROOT" RC6_TSC_HITS="$WORK/tsc_hits.tsv" \
python3 - "$WORK/in.json" "$WORK/classes.tsv" "$WORK/verdicts.tsv" "$REFLECT_MODE" <<'PY'
import json, os, re, sys, unicodedata

src, classes_f, verdicts_f, mode = sys.argv[1:5]
data = json.load(open(src, encoding='utf-8'))
findings = data.get('findings', [])

cls = {}
for line in open(classes_f, encoding='utf-8'):
    if not line.strip(): continue
    i, c, _ = (line.rstrip('\n').split('\t') + ['', ''])[:3]
    cls[int(i)] = c

verdict = {}
for line in open(verdicts_f, encoding='utf-8'):
    if not line.strip(): continue
    parts = line.rstrip('\n').split('\t')
    if len(parts) < 2: continue
    i, outcome = parts[0], parts[1]
    evidence = parts[2] if len(parts) > 2 else ''
    try: verdict[int(i)] = (outcome, evidence)
    except ValueError: continue

# C4.1: diff line index for comment-only and Ground A (out_of_diff_scope) checks
diff_file = os.environ.get('RC6_DIFF_FILE', '')
line_idx = {}
added_lines_idx = {}
if diff_file and os.path.isfile(diff_file):
    cur, rline = None, 0
    for raw in open(diff_file, encoding='utf-8', errors='replace'):
        if raw.startswith('+++ b/'):
            cur = raw[6:].rstrip('\n')
            line_idx.setdefault(cur, [])
            added_lines_idx.setdefault(cur, [])
            continue
        if raw.startswith('@@'):
            m = re.search(r'\+(\d+)', raw)
            rline = int(m.group(1)) if m else 0; continue
        if cur is None or raw.startswith(('---', 'diff --git', 'index ', '\\')): continue
        if raw.startswith('+'):
            txt = raw[1:].rstrip('\n')
            line_idx[cur].append((rline, txt))
            added_lines_idx[cur].append((rline, txt))
            rline += 1
        elif raw.startswith('-'):
            pass
        elif raw.startswith(' '):
            line_idx[cur].append((rline, raw[1:].rstrip('\n'))); rline += 1
diff_files = set(line_idx.keys())

def is_pure_comment(fpath, text):
    st = (text or '').strip()
    if not st:
        return False
    if st.startswith('//') or st.startswith('/*') or st == '*' or st.startswith('* ') or st.startswith('*/'):
        return True
    ext = os.path.splitext(fpath or '')[1].lower()
    if ext in ('.sh', '.bash', '.zsh', '.py', '.yml', '.yaml', '.toml') and st.startswith('#') and not st.startswith('#!'):
        return True
    return False

def norm_text(s):
    s = unicodedata.normalize('NFD', s or '')
    return ''.join(c for c in s if unicodedata.category(c) != 'Mn').lower()

def has_security_manipulation_veto(claim_txt):
    return bool(re.search(r'prompt injection|review manipulation|manipulacao|ignore previous', claim_txt))

def has_unique_added_relocation(raw_snip, orig_file):
    snip = re.sub(r'^[+\-\s]*\d+\s*\|\s?', '', (raw_snip or '').strip()).strip()
    if len(snip) < 12:
        return False
    hits = []
    for af, lines in added_lines_idx.items():
        if af == orig_file:
            continue
        for n, t in lines:
            if t.strip() == snip:
                hits.append((af, n))
    return len(hits) == 1

# C4.2: known R-NNN / AP-NNN IDs in .agent/memory
repo_root = os.environ.get('RC6_REPO_ROOT', '')
known_rule_ids = set()
mem_dir = os.path.join(repo_root, '.agent', 'memory') if repo_root else ''
if mem_dir and os.path.isdir(mem_dir):
    for idx_name in ('RULES_INDEX.md', 'ANTI_PATTERNS_INDEX.md'):
        ip = os.path.join(mem_dir, idx_name)
        if os.path.isfile(ip):
            known_rule_ids.update(re.findall(r'\b(?:R|AP)-\d{3}\b', open(ip, encoding='utf-8', errors='replace').read()))
    for sub in ('rules', 'anti-patterns'):
        sp = os.path.join(mem_dir, sub)
        if os.path.isdir(sp):
            for _r, _d, _fs in os.walk(sp):
                for fn in _fs:
                    m = re.match(r'^((?:R|AP)-\d{3})\.md$', fn)
                    if m:
                        known_rule_ids.add(m.group(1))

# C4.3: static tool corroboration (tsc + optional eslint JSON)
tsc_hits = {}
tsc_path = os.environ.get('RC6_TSC_HITS', '')
if tsc_path and os.path.isfile(tsc_path):
    for ln in open(tsc_path, encoding='utf-8'):
        ps = ln.rstrip('\n').split('\t')
        if len(ps) >= 3 and ps[0].isdigit() and ps[2].isdigit():
            tsc_hits.setdefault(int(ps[0]), []).append(int(ps[2]))

eslint_hits = {}
eslint_path = os.environ.get('RC6_ESLINT_JSON', '')
if eslint_path and os.path.isfile(eslint_path):
    try:
        ej = json.load(open(eslint_path, encoding='utf-8'))
        if isinstance(ej, list):
            for fobj in ej:
                fp = (fobj.get('filePath') or '').replace('\\', '/')
                for msg in (fobj.get('messages') or []):
                    ln = msg.get('line')
                    if fp and isinstance(ln, int):
                        eslint_hits.setdefault(fp, []).append((ln, msg.get('ruleId') or 'eslint'))
    except Exception:
        pass

kept = []
for i, f in enumerate(findings):
    c = cls.get(i, '')
    outcome, evidence = verdict.get(i, ('NOT_RUN', ''))
    claim_txt = norm_text((f.get('issue') or '') + ' ' + (f.get('causation') or ''))

    # F1.3: Ground A deterministic check (out_of_diff_scope) with security veto + RelocateAcrossFiles rescue
    if outcome != 'REFUTED' and diff_files:
        fpath = f.get('file') or ''
        if fpath and fpath not in diff_files:
            if not has_security_manipulation_veto(claim_txt) and not has_unique_added_relocation(f.get('snippet') or '', fpath):
                outcome = 'REFUTED'
                evidence = 'arquivo %s não possui hunks no diff auditado (%d arquivo(s) no diff); FULL FILES / EXTERNAL CALLEES / PR MANIFEST são contexto read-only (Ground A)' % (fpath, len(diff_files))
                c = 'out_of_diff_scope'

    # C4.1: comment-only deterministic refutation (only when not already refuted)
    if outcome != 'REFUTED' and line_idx:
        fpath = f.get('file') or ''
        cands = line_idx.get(fpath) or []
        snip = re.sub(r'^[+\-\s]*\d+\s*\|\s?', '', (f.get('snippet') or '').strip()).strip()
        if cands and snip:
            hits = [(n, t) for n, t in cands if t.strip() == snip]
            if not hits:
                hits = [(n, t) for n, t in cands if snip in t.strip()]
            if hits:
                claimed = f.get('line')
                if claimed and str(claimed).isdigit():
                    ml, mt = min(hits, key=lambda p: abs(p[0] - int(claimed)))
                else:
                    ml, mt = hits[0]
                if is_pure_comment(fpath, mt) and not has_security_manipulation_veto(claim_txt):
                    outcome = 'REFUTED'
                    evidence = 'diff %s:%d é puramente comentário/JSDoc (%s); SCOPE DISCIPLINE proíbe findings sobre comentários' % (fpath, ml, mt.strip()[:100])
                    c = 'comment_only'

    # 🔴 O invariante. Só REFUTED com evidência citável refuta. Refutação sem evidência
    # trocaria a alucinação do revisor pela do gate (T007/SC-003), então é tratada como
    # bug e o finding passa — não como refutação silenciosa.
    refuted = (outcome == 'REFUTED' and bool(evidence.strip()))

    why = {
        'NOT_RUN': 'classe não reconhecida' if not c else 'classe %s sem verificador' % c,
        'UNAVAILABLE': 'verificador indisponível',
        'INCONCLUSIVE': 'verificador não contradisse o finding',
        'ERROR': 'verificador falhou',
        'TIMEOUT': 'verificador estourou o tempo',
        'AMBIGUOUS': 'verificador não conseguiu isolar o alvo no texto do finding',
    }.get(outcome, '')
    if c == '?':
        why = 'classificação ambígua (mais de uma classe casou)'
    if outcome == 'REFUTED' and not refuted:
        why = 'REFUTED sem evidência citável — tratado como bug do gate, finding preservado'

    sys.stderr.write('reflect: finding[%d] %s classe=%s verificador=%s desfecho=%s -> %s\n' % (
        i, f.get('file', '?'), c or '-', c or '-', outcome,
        'REFUTADO' if refuted else 'passa (%s)' % (why or outcome)))

    # C4.2: validate cited R-NNN / AP-NNN IDs (warning metadata only, never refutes)
    if known_rule_ids:
        cited = re.findall(r'\b(?:R|AP)-\d{3}\b', f.get('rule') or '')
        missing = [rid for rid in cited if rid not in known_rule_ids]
        if missing:
            f['rule_id_warning'] = 'ID(s) não encontrado(s) em .agent/memory: %s' % ', '.join(missing)
            sys.stderr.write('reflect: finding[%d] rule_id_warning=%s\n' % (i, ','.join(missing)))

    # C4.3: static corroboration (tsc / eslint) when not refuted
    if not refuted:
        fpath = (f.get('file') or '').replace('\\', '/')
        fline = f.get('line')
        fline_i = int(fline) if fline is not None and str(fline).isdigit() else None
        corrob = []
        if i in tsc_hits:
            if fline_i is None or any(abs(dl - fline_i) <= 2 for dl in tsc_hits[i]):
                corrob.append('tsc')
        if fpath and eslint_hits and fline_i is not None:
            for efp, msgs in eslint_hits.items():
                if efp == fpath or efp.endswith('/' + fpath):
                    for mln, mrule in msgs:
                        if abs(mln - fline_i) <= 1:
                            corrob.append('eslint:%s' % mrule)
                            break
        if corrob:
            f['corroborated_by_tool'] = ', '.join(dict.fromkeys(corrob))

    if refuted:
        f['refuted'] = True
        f['refutation'] = evidence
        if mode == 'drop':
            continue
    else:
        f['refuted'] = False
    kept.append(f)

data['findings'] = kept
json.dump(data, sys.stdout, ensure_ascii=False, indent=2)
sys.stdout.write('\n')
PY
