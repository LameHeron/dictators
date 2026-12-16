#!/usr/bin/env bash
# Runs the smoke tour at several window sizes and collects the screenshots, to
# check that the interface fits every resolution. 2880x1800 stands for a Retina
# MacBook (auto interface scale 2.25).
# Usage: tools/screenshots.sh [out-dir]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
OUT="${1:-$ROOT/build/screenshots}"
"$ROOT/tools/build_data" >/dev/null
rm -rf "$OUT"
for res in 1024x600 1280x720 1440x900 1920x1080 2560x1440 2880x1800; do
  mkdir -p "$OUT/editor"
  "$GODOT" --path "$ROOT/apps/desktop" -- --window="$res" --smoke="$OUT/game/$res" >/dev/null 2>&1
  "$GODOT" --path "$ROOT/apps/mapeditor" -- --window="$res" --smoke="$OUT/editor/$res.png" >/dev/null 2>&1
  echo "$res done"
done
echo "Screenshots in $OUT"
