#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
OUT="$DIR/mhxy-watcher"

echo "[build] Compiling $DIR/main.swift -> $OUT"
swiftc -O "$DIR/main.swift" -o "$OUT"
chmod +x "$OUT"

mkdir -p "$HOME/.local/bin"
ln -sf "$OUT" "$HOME/.local/bin/mhxy-watcher"
echo "[build] Linked $HOME/.local/bin/mhxy-watcher -> $OUT"

SKILL_SRC="$DIR/skill/SKILL.md"
SKILL_DST="$HOME/.agents/skills/mhxy-shenshouxian"
if [[ -f "$SKILL_SRC" ]]; then
  mkdir -p "$SKILL_DST"
  cp "$SKILL_SRC" "$SKILL_DST/SKILL.md"
  mkdir -p "$HOME/.gemini/config/skills" "$HOME/.codex/skills"
  ln -sfn "$SKILL_DST" "$HOME/.gemini/config/skills/mhxy-shenshouxian"
  ln -sfn "$SKILL_DST" "$HOME/.codex/skills/mhxy-shenshouxian"
  echo "[build] Synced Skill -> $SKILL_DST (linked to Gemini & Codex)"
fi
