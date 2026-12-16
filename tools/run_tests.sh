#!/usr/bin/env bash
# Builds the data and runs the gdcore tests headless.
# Fails when a test fails or Godot prints a SCRIPT ERROR (an error inside a test).
# Usage: tools/run_tests.sh [name-filter]
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
"$ROOT/tools/build_data" || exit 1
# Importing registers the class_name scripts of gdcore.
"$GODOT" --headless --path "$ROOT/apps/desktop" --import >/dev/null 2>&1
"$GODOT" --headless --path "$ROOT/apps/mapeditor" --import >/dev/null 2>&1
LOG="$(mktemp)"
"$GODOT" --headless --path "$ROOT/apps/desktop" -s res://addons/gdcore/tests/runner.gd -- "${1:-}" 2>&1 | tee "$LOG"
STATUS=${PIPESTATUS[0]}
if grep -q "SCRIPT ERROR" "$LOG"; then
  echo "Script errors (SCRIPT ERROR) were printed; treating the run as failed." >&2
  STATUS=1
fi
rm -f "$LOG"
exit "$STATUS"
