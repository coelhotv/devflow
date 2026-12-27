#!/usr/bin/env bash
# DEVFLOW Setup Script v3.0.0
# Usage: bash setup.sh <project-path> <project-name> <stack-csv> [--with-git-hook] [--public|--private] [--private-vault <path>]
# Example: bash setup.sh ~/git/my-app "my-app" "react,vite,supabase,typescript"
#
# Idempotent (spec 002 / INV-1): never overwrites existing files in .agent/. Running again
# only creates what is missing and reports what was skipped.

set -e

DEVFLOW_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# ─── Args ────────────────────────────────────────────────────────────────────
PROJECT_PATH="${1:?Usage: setup.sh <project-path> <project-name> <stack-csv> [--with-git-hook] [--public|--private] [--private-vault <path>]}"
PROJECT_NAME="${2:?Usage: setup.sh <project-path> <project-name> <stack-csv> [--with-git-hook] [--public|--private] [--private-vault <path>]}"
STACK_CSV="${3:-unknown}"
shift 3 2>/dev/null || true
WITH_GIT_HOOK=0
REPO_VISIBILITY_OVERRIDE=""
PRIVATE_VAULT=""
while [ $# -gt 0 ]; do
  case "$1" in
    --with-git-hook)
      WITH_GIT_HOOK=1
      shift ;;
    --public)
      if [ "$REPO_VISIBILITY_OVERRIDE" = "private" ]; then
        echo "--public and --private are mutually exclusive" >&2; exit 2
      fi
      REPO_VISIBILITY_OVERRIDE="public"
      shift ;;
    --private)
      if [ "$REPO_VISIBILITY_OVERRIDE" = "public" ]; then
        echo "--public and --private are mutually exclusive" >&2; exit 2
      fi
      REPO_VISIBILITY_OVERRIDE="private"
      shift ;;
    --private-vault)
      if [ $# -lt 2 ] || [ -z "$2" ]; then
        echo "--private-vault requires a path" >&2; exit 2
      fi
      PRIVATE_VAULT="$2"
      shift 2 ;;
    --private-vault=*)
      PRIVATE_VAULT="${1#--private-vault=}"
      if [ -z "$PRIVATE_VAULT" ]; then
        echo "--private-vault= requires a path" >&2; exit 2
      fi
      shift ;;
    *)
      echo "unknown flag: $1" >&2; exit 2 ;;
  esac
done
PROJECT_SLUG=$(echo "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd '[:alnum:]-')
CURRENT_SPRINT=$(date +%Y-W%V)

echo ""
echo "╔══════════════════════════════════════════╗"
echo "║  DEVFLOW v3.0 Setup — $PROJECT_NAME"
echo "╚══════════════════════════════════════════╝"
echo ""

# ─── 0. Private vault symlinks (before mkdir -p .agent) ──────────────────────
if [ -n "$PRIVATE_VAULT" ]; then
  mkdir -p "$PROJECT_PATH"
  if ! python3 - "$PROJECT_PATH" "$PRIVATE_VAULT" <<'PYV'
import os, sys
proj = os.path.realpath(sys.argv[1])
vault = os.path.realpath(sys.argv[2])
if vault == proj or vault.startswith(proj + os.sep):
    sys.stderr.write(f"Error: --private-vault ({vault}) cannot be equal to or inside PROJECT_PATH ({proj})\n")
    sys.exit(2)
PYV
  then
    exit 2
  fi

  for name in .agent plans; do
    if [ -e "$PROJECT_PATH/$name" ] && [ ! -L "$PROJECT_PATH/$name" ]; then
      echo "Error: $PROJECT_PATH/$name already exists as a real directory/file (not a symlink). Remove or move it manually before using --private-vault." >&2
      exit 1
    fi
  done

  mkdir -p "$PRIVATE_VAULT/agent" "$PRIVATE_VAULT/plans"
  VAULT_AGENT_REAL="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$PRIVATE_VAULT/agent")"
  VAULT_PLANS_REAL="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$PRIVATE_VAULT/plans")"

  for pair in ".agent:$VAULT_AGENT_REAL" "plans:$VAULT_PLANS_REAL"; do
    link_name="${pair%%:*}"
    link_target="${pair#*:}"
    link_path="$PROJECT_PATH/$link_name"
    if [ -L "$link_path" ]; then
      cur_real="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "$link_path")"
      if [ "$cur_real" = "$link_target" ]; then
        echo "  · symlink $link_name -> $link_target already exists — skipped"
      else
        echo "Error: symlink $link_path already points to another target ($cur_real != $link_target)" >&2
        exit 1
      fi
    else
      ln -s "$link_target" "$link_path"
      echo "  ✓ symlink $link_name -> $link_target"
    fi
  done

  if command -v gh >/dev/null 2>&1 && [ -n "$(git -C "$PRIVATE_VAULT" remote 2>/dev/null || true)" ]; then
    vault_vis="$(cd "$PRIVATE_VAULT" && gh repo view --json visibility -q .visibility 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
    if [ "$vault_vis" = "public" ]; then
      echo "  ⚠ WARNING: the --private-vault repository ($PRIVATE_VAULT) is marked as PUBLIC on GitHub!" >&2
    fi
  fi
fi

# ─── 0b. Target repository visibility ────────────────────────────────────────
IS_PUBLIC=0
VIS_UNKNOWN=0
if [ "$REPO_VISIBILITY_OVERRIDE" = "public" ]; then
  IS_PUBLIC=1
elif [ "$REPO_VISIBILITY_OVERRIDE" = "private" ]; then
  IS_PUBLIC=0
elif [ -n "$PRIVATE_VAULT" ]; then
  IS_PUBLIC=1
elif command -v gh >/dev/null 2>&1 && [ -n "$(git -C "$PROJECT_PATH" remote 2>/dev/null || true)" ]; then
  detected_vis="$(cd "$PROJECT_PATH" && gh repo view --json visibility -q .visibility 2>/dev/null | tr '[:upper:]' '[:lower:]' || true)"
  if [ "$detected_vis" = "public" ]; then
    IS_PUBLIC=1
  elif [ "$detected_vis" = "private" ]; then
    IS_PUBLIC=0
  else
    VIS_UNKNOWN=1
  fi
else
  VIS_UNKNOWN=1
fi

# ─── 1. Create directory structure ───────────────────────────────────────────
echo "→ Creating .agent/memory structure (v1.7 with categories)..."
AGENT_DIR="$PROJECT_PATH/.agent"
MEMORY_DIR="$AGENT_DIR/memory"

# Categories: data_and_schema, infra_and_deploy, mobile_and_platform, react_and_ui, process_and_testing
CATEGORIES=("data_and_schema" "infra_and_deploy" "mobile_and_platform" "react_and_ui" "process_and_testing")

# Create memory type dirs with category subdirs
for type in rules anti-patterns decisions contracts knowledge; do
  mkdir -p "$MEMORY_DIR/$type"
  for cat in "${CATEGORIES[@]}"; do
    mkdir -p "$MEMORY_DIR/$type/$cat"
  done
done

# Create journal with archive
mkdir -p "$MEMORY_DIR/journal/archive"

# Create evolution, sessions
# (synthesis/ was the staging area of the cross-project export, RETIRED 2026-09-04 — see SKILL.md D4)
mkdir -p "$AGENT_DIR/evolution"
mkdir -p "$AGENT_DIR/sessions"

echo "  ✓ Directory tree created with 5 categories"

# ─── 2. Symlink DEVFLOW.md ──────────────────────────────────────────────────
ln -sf "$DEVFLOW_DIR/DEVFLOW.md" "$AGENT_DIR/DEVFLOW.md"
echo "  ✓ DEVFLOW.md symlinked"

# ─── 3. Initialize state.json (idempotent — INV-1) ──────────────────────────
if [ -f "$AGENT_DIR/state.json" ]; then
  echo "  · state.json already exists — skipped"
else
  cat > "$AGENT_DIR/state.json" << EOF
{
  "schema_version": "3.0",
  "project": {
    "name": "$PROJECT_NAME",
    "slug": "$PROJECT_SLUG",
    "stack": [$(echo "$STACK_CSV" | sed 's/,/","/g' | sed 's/^/"/' | sed 's/$/"/')],
    "phase": "initial",
    "current_sprint": "$CURRENT_SPRINT"
  },
  "session": {
    "id": null,
    "started_at": null,
    "mode": null,
    "flow": "strict",
    "goal": null,
    "goal_type": null,
    "status": "idle",
    "handoff": null
  },
  "memory": {
    "rules_count": 0,
    "anti_patterns_count": 0,
    "decisions_count": 0,
    "contracts_count": 0,
    "knowledge_count": 0,
    "last_distillation": null,
    "journal_entries_since_distillation": 0
  },
  "evolution": {
    "genes_version": "3.0",
    "pending_mutations": []
  },
  "quality_gates": {
    "index_loaded_at": null,
    "relevant_rules_loaded_at": null
  }
}
EOF
  echo "  ✓ state.json initialized (v3.0 schema)"
fi

# ─── 4. Generate empty INDEX.md files ────────────────────────────────────────

# RULES_INDEX.md
if [ -f "$MEMORY_DIR/RULES_INDEX.md" ]; then
  echo "  · RULES_INDEX.md already exists — skipped"
else
cat > "$MEMORY_DIR/RULES_INDEX.md" << 'EOF'
# DEVFLOW Rules Index

Index is auto-populated as rules are added. Rules are organized by category.

## 📦 Data & Schema (`rules/data_and_schema`)

*No rules yet. Add rules here with format: `R-NNN.md`*

## 🚀 Infra & Deploy (`rules/infra_and_deploy`)

*No rules yet. Add rules here with format: `R-NNN.md`*

## 📱 Mobile & Platform (`rules/mobile_and_platform`)

*No rules yet. Add rules here with format: `R-NNN.md`*

## ⚛️ React & UI (`rules/react_and_ui`)

*No rules yet. Add rules here with format: `R-NNN.md`*

## 🧪 Process & Testing (`rules/process_and_testing`)

*No rules yet. Add rules here with format: `R-NNN.md`*

---

## Quick Links

- [Template](./templates/examples/RULE_TEMPLATE.md) — Copy to create new rule
- [DEVFLOW Schema](../DEVFLOW.md) — Full specification
EOF
  echo "  ✓ RULES_INDEX.md created"
fi

# ANTI_PATTERNS_INDEX.md
if [ -f "$MEMORY_DIR/ANTI_PATTERNS_INDEX.md" ]; then
  echo "  · ANTI_PATTERNS_INDEX.md already exists — skipped"
else
cat > "$MEMORY_DIR/ANTI_PATTERNS_INDEX.md" << 'EOF'
# DEVFLOW Anti-Patterns Index

Index is auto-populated as anti-patterns are added. Patterns are organized by category.

## 📦 Data & Schema (`anti-patterns/data_and_schema`)

*No anti-patterns yet. Add patterns here with format: `AP-NNN.md`*

## 🚀 Infra & Deploy (`anti-patterns/infra_and_deploy`)

*No anti-patterns yet. Add patterns here with format: `AP-NNN.md`*

## 📱 Mobile & Platform (`anti-patterns/mobile_and_platform`)

*No anti-patterns yet. Add patterns here with format: `AP-NNN.md`*

## ⚛️ React & UI (`anti-patterns/react_and_ui`)

*No anti-patterns yet. Add patterns here with format: `AP-NNN.md`*

## 🧪 Process & Testing (`anti-patterns/process_and_testing`)

*No anti-patterns yet. Add patterns here with format: `AP-NNN.md`*

---

## Quick Links

- [Template](./templates/examples/ANTI_PATTERN_TEMPLATE.md) — Copy to create new pattern
- [DEVFLOW Schema](../DEVFLOW.md) — Full specification
EOF
  echo "  ✓ ANTI_PATTERNS_INDEX.md created"
fi

# DECISIONS_INDEX.md
if [ -f "$MEMORY_DIR/DECISIONS_INDEX.md" ]; then
  echo "  · DECISIONS_INDEX.md already exists — skipped"
else
cat > "$MEMORY_DIR/DECISIONS_INDEX.md" << 'EOF'
# DEVFLOW Decisions Index

Architecture Decision Records (ADRs) are organized by category.

## 📦 Data & Schema (`decisions/data_and_schema`)

*No decisions yet. Add ADRs here with format: `ADR-NNN.md`*

## 🚀 Infra & Deploy (`decisions/infra_and_deploy`)

*No decisions yet. Add ADRs here with format: `ADR-NNN.md`*

## 📱 Mobile & Platform (`decisions/mobile_and_platform`)

*No decisions yet. Add ADRs here with format: `ADR-NNN.md`*

## ⚛️ React & UI (`decisions/react_and_ui`)

*No decisions yet. Add ADRs here with format: `ADR-NNN.md`*

## 🧪 Process & Testing (`decisions/process_and_testing`)

*No decisions yet. Add ADRs here with format: `ADR-NNN.md`*

---

## Quick Links

- [Template](./templates/examples/ADR_TEMPLATE.md) — Copy to create new ADR
- [DEVFLOW Schema](../DEVFLOW.md) — Full specification
EOF
  echo "  ✓ DECISIONS_INDEX.md created"
fi

# CONTRACTS_INDEX.md
if [ -f "$MEMORY_DIR/CONTRACTS_INDEX.md" ]; then
  echo "  · CONTRACTS_INDEX.md already exists — skipped"
else
cat > "$MEMORY_DIR/CONTRACTS_INDEX.md" << 'EOF'
# DEVFLOW Contracts Index

Service contracts, API specs, and interfaces organized by category.

## 📦 Data & Schema (`contracts/data_and_schema`)

*No contracts yet. Add contracts here with format: `CON-NNN.md`*

## 🚀 Infra & Deploy (`contracts/infra_and_deploy`)

*No contracts yet. Add contracts here with format: `CON-NNN.md`*

## 📱 Mobile & Platform (`contracts/mobile_and_platform`)

*No contracts yet. Add contracts here with format: `CON-NNN.md`*

## ⚛️ React & UI (`contracts/react_and_ui`)

*No contracts yet. Add contracts here with format: `CON-NNN.md`*

## 🧪 Process & Testing (`contracts/process_and_testing`)

*No contracts yet. Add contracts here with format: `CON-NNN.md`*

---

## Quick Links

- [Template](./templates/examples/CONTRACT_TEMPLATE.md) — Copy to create new contract
- [DEVFLOW Schema](../DEVFLOW.md) — Full specification
EOF
  echo "  ✓ CONTRACTS_INDEX.md created"
fi

# KNOWLEDGE_INDEX.md
if [ -f "$MEMORY_DIR/KNOWLEDGE_INDEX.md" ]; then
  echo "  · KNOWLEDGE_INDEX.md already exists — skipped"
else
cat > "$MEMORY_DIR/KNOWLEDGE_INDEX.md" << 'EOF'
# DEVFLOW Knowledge Index

Reusable facts, specs, and technical information organized by category.

## 📦 Data & Schema (`knowledge/data_and_schema`)

*No knowledge yet. Add facts here with format: `K-NNN.md`*

## 🚀 Infra & Deploy (`knowledge/infra_and_deploy`)

*No knowledge yet. Add facts here with format: `K-NNN.md`*

## 📱 Mobile & Platform (`knowledge/mobile_and_platform`)

*No knowledge yet. Add facts here with format: `K-NNN.md`*

## ⚛️ React & UI (`knowledge/react_and_ui`)

*No knowledge yet. Add facts here with format: `K-NNN.md`*

## 🧪 Process & Testing (`knowledge/process_and_testing`)

*No knowledge yet. Add facts here with format: `K-NNN.md`*

---

## Quick Links

- [Template](./templates/examples/KNOWLEDGE_TEMPLATE.md) — Copy to create new fact
- [DEVFLOW Schema](../DEVFLOW.md) — Full specification
EOF
  echo "  ✓ KNOWLEDGE_INDEX.md created"
fi

# ─── 4b. Create the two lifecycle ledgers (PO-2 / spec 002) ─────────────────
# Intentionally empty: the clock for each ledger only starts ticking when the file
# is COMMITTED (FR-003 — derived from git, Q1 decided). See notice in final summary.
for ledger in process-friction.jsonl attempts.jsonl; do
  L="$MEMORY_DIR/$ledger"
  if [ -f "$L" ]; then
    echo "  · $ledger already exists — skipped"
  else
    : > "$L"
    echo "  ✓ $ledger created (empty)"
  fi
done

# ─── 5. .gitignore: create if missing, complete line by line if partial ─────
GITIGNORE="$PROJECT_PATH/.gitignore"
if [ "$IS_PUBLIC" = 1 ]; then
  GITIGNORE_LINES=(".agent" "plans")
  if [ ! -f "$GITIGNORE" ]; then
    {
      echo "# DEVFLOW public repo isolation"
      for l in "${GITIGNORE_LINES[@]}"; do echo "$l"; done
    } > "$GITIGNORE"
    echo "  ✓ .gitignore created (public mode: .agent and plans ignored)"
  else
    added=0
    for l in "${GITIGNORE_LINES[@]}"; do
      grep -qxF "$l" "$GITIGNORE" || { echo "$l" >> "$GITIGNORE"; added=$((added+1)); }
    done
    if [ "$added" -gt 0 ]; then
      echo "  ✓ .gitignore updated ($added line(s) added — public mode)"
    else
      echo "  · .gitignore already has all public entries — skipped"
    fi
  fi

  tracked_files="$(git -C "$PROJECT_PATH" ls-files .agent plans 2>/dev/null || true)"
  if [ -n "$tracked_files" ]; then
    echo "  ⚠ WARNING: there are files already tracked by Git in .agent/ or plans/:" >&2
    while IFS= read -r tf; do
      [ -n "$tf" ] && printf '    %s\n' "$tf" >&2
    done <<< "$tracked_files"
    echo "    Run: git rm -r --cached .agent plans" >&2
  fi
  if [ -z "$PRIVATE_VAULT" ]; then
    echo "  ⚠ Memory and plans are configured as local-only (no private vault). Use --private-vault <path> to version them in a private repo."
  fi
else
  GITIGNORE_LINES=(".agent/sessions/" ".agent/evolution/" ".agent/state.json")
  if [ ! -f "$GITIGNORE" ]; then
    {
      echo "# DEVFLOW runtime"
      for l in "${GITIGNORE_LINES[@]}"; do echo "$l"; done
      echo "# Keep memory (rules, ADRs, etc.) in git"
    } > "$GITIGNORE"
    echo "  ✓ .gitignore created"
  else
    added=0
    for l in "${GITIGNORE_LINES[@]}"; do
      grep -qxF "$l" "$GITIGNORE" || { echo "$l" >> "$GITIGNORE"; added=$((added+1)); }
    done
    if [ "$added" -gt 0 ]; then
      echo "  ✓ .gitignore updated ($added line(s) added)"
    else
      echo "  · .gitignore already has all entries — skipped"
    fi
  fi
  if [ "$VIS_UNKNOWN" = 1 ]; then
    echo "  · Repository visibility not detected — private default preserved. If this is a public repository, use --public or --private-vault <path>."
  fi
fi

# ─── 5b2. --with-git-hook: FR-003 level 2 (mode-gate.sh), optional ───────────
if [ "$WITH_GIT_HOOK" = 1 ]; then
  GIT_HOOKS_DIR="$PROJECT_PATH/.git/hooks"
  if [ -d "$GIT_HOOKS_DIR" ]; then
    HOOK_FILE="$GIT_HOOKS_DIR/pre-commit"
    if [ -e "$HOOK_FILE" ]; then
      echo "  ⚠ $HOOK_FILE already exists — not overwritten (install manually if you want mode-gate)"
    else
      cat > "$HOOK_FILE" << HOOKEOF
#!/usr/bin/env bash
# Installed by setup.sh --with-git-hook (spec 002, FR-006).
# Level 2 of FR-003 (spec 001): only INVOKES level 1 (mode-gate.sh), never copies its logic.
# Fail-open by design — see the header of mode-gate.sh.
GATE="$DEVFLOW_DIR/scripts/mode-gate.sh"
[ -x "\$GATE" ] || exit 0
[ -f .agent/state.json ] || exit 0
out="\$("\$GATE" --state .agent/state.json)"
ok="\$(printf '%s' "\$out" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("ok", True))' 2>/dev/null)"
if [ "\$ok" = "False" ]; then
  echo "DEVFLOW mode-gate blocked commit: \$out" >&2
  exit 1
fi
exit 0
HOOKEOF
      chmod +x "$HOOK_FILE"
      echo "  ✓ pre-commit hook installed ($HOOK_FILE)"
    fi
  else
    echo "  ⚠ $GIT_HOOKS_DIR does not exist (repo without git init?) — hook not installed"
  fi
fi

# ─── 5b. Install the DEVFLOW sub-skills ─────────────────────────────────────
# The 7 sub-skills are versioned INSIDE this repo, but skill discovery looks ONE level
# below ~/.claude/skills/ — nested sub-skills are not found. Without this step the
# operator gets 1 skill instead of 8, and discovers it by ABSENCE (silent failure).
echo "→ Installing DEVFLOW sub-skills..."
SKILL_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [ -x "$SKILL_ROOT/scripts/install-skills.sh" ]; then
  if bash "$SKILL_ROOT/scripts/install-skills.sh"; then
    echo "  ✓ sub-skills linked"
  else
    # Do NOT abort project setup because of this — but also do NOT report success.
    echo "  ⚠ sub-skill install FAILED (see above). Only /devflow is available; run scripts/install-skills.sh by hand." >&2
  fi
else
  echo "  ⚠ scripts/install-skills.sh not found (skip)"
fi

# ─── 6. Print summary ────────────────────────────────────────────────────────
echo ""
echo "✓ DEVFLOW v3.0 setup complete!"
echo ""
echo "⚠ The ledger clock only starts on the commit that adds each file to git"
echo "  (process-friction.jsonl / attempts.jsonl — git-derived milestone, spec 002 Q1)."
echo "  Until then, each ledger counts as inactive."
echo ""
echo "Next steps:"
echo "  1. Add rules: cp templates/examples/RULE_TEMPLATE.md .agent/memory/rules/react_and_ui/R-001.md"
echo "  2. Add decisions: cp templates/examples/ADR_TEMPLATE.md .agent/memory/decisions/data_and_schema/ADR-001.md"
echo "  3. Review RULES_INDEX.md and other indexes as you add items"
echo "  4. Invoke /devflow in Claude Code to start using the skill"
echo "     (modes: /devflow-spec · /devflow-plan · /devflow-ceremony · /devflow-code · /devflow-review · /devflow-ideation · /devflow-distill)"
echo ""
