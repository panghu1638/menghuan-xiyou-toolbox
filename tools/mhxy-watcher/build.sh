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
