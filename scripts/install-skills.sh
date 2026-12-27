#!/usr/bin/env bash
# install-skills.sh — links the 7 DEVFLOW sub-skills into the directory discovered by the harness.
#
# Why it exists: skill discovery looks ONE level below ~/.claude/skills/, and the
# sub-skills are versioned INSIDE the repo (skills/devflow-*/). Nested sub-skills are not
# found. Without this step, a clean clone delivers 1 skill instead of 8 — silently,
# which is the AP-325 failure class. Symlinks are not versioned; that is why install is a step.
#
# Usage:  bash scripts/install-skills.sh [--dry-run] [--dest DIR]
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${DEST:-$HOME/.claude/skills}"
DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --dest) DEST="$2"; shift ;;
    *) echo "unknown flag: $1" >&2; exit 2 ;;
  esac
  shift
done

SKILLS_DIR="$REPO/skills"
[ -d "$SKILLS_DIR" ] || { echo "FAILED: $SKILLS_DIR does not exist — nothing to install (before splitting, THIS is the expected result)" >&2; exit 1; }

found=0
for src in "$SKILLS_DIR"/devflow-*; do
  [ -d "$src" ] || continue
  [ -f "$src/SKILL.md" ] || { echo "FAILED: $src is missing SKILL.md" >&2; exit 1; }
  found=$((found+1))
done
[ "$found" -gt 0 ] || { echo "FAILED: no sub-skills found in $SKILLS_DIR" >&2; exit 1; }

mkdir -p "$DEST"

# PRE-FLIGHT: check ALL destinations before writing ANY one. Without this, a bad
# destination mid-list leaves half installed and half not — partial state that the
# operator only discovers by the absence of a skill.
for src in "$SKILLS_DIR"/devflow-*; do
  [ -d "$src" ] || continue
  link="$DEST/$(basename "$src")"
  if [ -L "$link" ]; then
    current="$(readlink "$link")"
    [ "$current" = "$src" ] || {
      echo "FAILED (pre-flight): $link already points to '$current' (expected '$src')." >&2
      echo "        Remove or repoint it manually — this script does not overwrite links from another source." >&2
      echo "        NOTHING was installed." >&2; exit 1; }
  elif [ -e "$link" ]; then
    echo "FAILED (pre-flight): $link exists and is NOT a symlink. Will not touch it." >&2
    echo "        NOTHING was installed." >&2; exit 1
  fi
done

ok=0; skipped=0
for src in "$SKILLS_DIR"/devflow-*; do
  [ -d "$src" ] || continue
  name="$(basename "$src")"
  link="$DEST/$name"

  if [ -L "$link" ]; then
    current="$(readlink "$link")"
    if [ "$current" = "$src" ]; then
      echo "ok (already installed)  $name"; skipped=$((skipped+1)); continue
    fi
    # Symlink from another source: do NOT overwrite silently. Whoever installed it may have
    # had a reason, and deleting on our own is exactly the silence this script exists to avoid.
    echo "FAILED: $link already points to '$current' (expected '$src')." >&2
    echo "        Remove or repoint it manually — this script does not overwrite links from another source." >&2
    exit 1
  elif [ -e "$link" ]; then
    # REAL directory/file: deleting would be irreversible. Never.
    echo "FAILED: $link exists and is NOT a symlink. Will not touch it." >&2
    exit 1
  fi

  if [ "$DRY" = 1 ]; then
    echo "[dry-run] ln -s $src $link"
  else
    ln -s "$src" "$link"
    echo "installed         $name"
  fi
  ok=$((ok+1))
done

echo "---"
echo "dest: $DEST"
echo "new: $ok · existing: $skipped · total sub-skills in repo: $found"
[ "$DRY" = 1 ] && echo "(dry-run — nothing was written)"
exit 0
