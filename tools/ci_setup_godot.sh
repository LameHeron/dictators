#!/usr/bin/env bash
# CI helper: installs the Godot editor and the export templates one platform needs.
# Downloads go to $GODOT_CI_DIR (default ~/.godot-ci) so CI can cache them.
# Prints nothing but progress; on GitHub Actions it also sets GODOT in $GITHUB_ENV.
#
# Usage: tools/ci_setup_godot.sh <version> [macos|windows|linux|none ...]
#   tools/ci_setup_godot.sh 4.7.2 linux windows
set -euo pipefail
VERSION="${1:?Godot version, e.g. 4.7.2}"
shift
CACHE="${GODOT_CI_DIR:-$HOME/.godot-ci}/$VERSION"
BASE="https://github.com/godotengine/godot/releases/download/$VERSION-stable"
mkdir -p "$CACHE"

case "$(uname -s)" in
  Darwin)
    EDITOR_ZIP="Godot_v$VERSION-stable_macos.universal.zip"
    GODOT_BIN="$CACHE/Godot.app/Contents/MacOS/Godot"
    TEMPLATES="$HOME/Library/Application Support/Godot/export_templates/$VERSION.stable"
    ;;
  Linux)
    EDITOR_ZIP="Godot_v$VERSION-stable_linux.x86_64.zip"
    GODOT_BIN="$CACHE/Godot_v$VERSION-stable_linux.x86_64"
    TEMPLATES="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/$VERSION.stable"
    ;;
  *) echo "Unsupported OS: $(uname -s)" >&2; exit 1 ;;
esac

if [ ! -x "$GODOT_BIN" ]; then
  echo "Downloading $EDITOR_ZIP"
  curl -fsSL -o "$CACHE/editor.zip" "$BASE/$EDITOR_ZIP"
  unzip -q -o "$CACHE/editor.zip" -d "$CACHE"
  rm -f "$CACHE/editor.zip"
  chmod +x "$GODOT_BIN"
fi
"$GODOT_BIN" --version

# Only the templates the requested platforms need are kept (the full .tpz is ~1.3 GB).
PATTERNS=()
for p in "$@"; do
  case "$p" in
    macos) PATTERNS+=("templates/macos.zip") ;;
    windows) PATTERNS+=("templates/windows_*_x86_64*.exe") ;;
    linux) PATTERNS+=("templates/linux_*.x86_64") ;;
    none) ;;
    *) echo "Unknown platform: $p" >&2; exit 2 ;;
  esac
done

if [ ${#PATTERNS[@]} -gt 0 ]; then
  missing=0
  for p in "$@"; do
    case "$p" in
      macos) [ -f "$CACHE/templates/macos.zip" ] || missing=1 ;;
      windows) [ -f "$CACHE/templates/windows_release_x86_64.exe" ] || missing=1 ;;
      linux) [ -f "$CACHE/templates/linux_release.x86_64" ] || missing=1 ;;
    esac
  done
  if [ "$missing" -eq 1 ]; then
    echo "Downloading export templates $VERSION"
    curl -fsSL -o "$CACHE/templates.tpz" "$BASE/Godot_v$VERSION-stable_export_templates.tpz"
    mkdir -p "$CACHE/templates"
    unzip -q -o -j "$CACHE/templates.tpz" templates/version.txt "${PATTERNS[@]}" -d "$CACHE/templates"
    rm -f "$CACHE/templates.tpz"
  fi
  mkdir -p "$TEMPLATES"
  cp "$CACHE/templates/"* "$TEMPLATES/"
  ls -la "$TEMPLATES"
fi

if [ -n "${GITHUB_ENV:-}" ]; then
  echo "GODOT=$GODOT_BIN" >> "$GITHUB_ENV"
fi
echo "GODOT=$GODOT_BIN"
