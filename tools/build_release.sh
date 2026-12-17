#!/usr/bin/env bash
# One-command release build: data -> tests -> export for one or more platforms.
#   macos   build/Dictators.app (universal, ad-hoc signed) + build/Dictators-<version>.dmg
#           + build/Dictators-<version>-macos-universal.zip (the .app zipped, for launchers)
#   windows build/windows/Dictators.exe (x86_64)  + build/Dictators-<version>-windows-x86_64.zip
#   linux   build/linux/Dictators.x86_64          + build/Dictators-<version>-linux-x86_64.tar.gz
# Needs Godot 4.7.x and its export templates (Editor > Manage Export Templates,
# or the .tpz from the Godot release page unpacked into
# ~/Library/Application Support/Godot/export_templates/<version>/).
# All platforms are exported from this Mac; no Windows or Linux machine is needed.
#
# Usage: tools/build_release.sh [--skip-tests] [macos|windows|linux|all ...]
# Without a platform it builds macos.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GODOT="${GODOT:-godot}"
OUT="$ROOT/build"
GAME="$ROOT/apps/desktop"
VERSION="$(sed -n 's/^config\/version="\(.*\)"/\1/p' "$GAME/project.godot")"

SKIP_TESTS=0
PLATFORMS=()
for arg in "$@"; do
  case "$arg" in
    --skip-tests) SKIP_TESTS=1 ;;
    all) PLATFORMS+=(macos windows linux) ;;
    macos|windows|linux) PLATFORMS+=("$arg") ;;
    *) echo "Unknown argument: $arg (use --skip-tests, macos, windows, linux or all)" >&2; exit 2 ;;
  esac
done
[ ${#PLATFORMS[@]} -gt 0 ] || PLATFORMS=(macos)

GODOT_VERSION="$("$GODOT" --version | sed -E 's/^([0-9]+\.[0-9]+(\.[0-9]+)?)\.([a-z]+).*/\1.\3/')"
TEMPLATES="$HOME/Library/Application Support/Godot/export_templates/$GODOT_VERSION"
case "$(uname -s)" in
  Linux) TEMPLATES="${XDG_DATA_HOME:-$HOME/.local/share}/godot/export_templates/$GODOT_VERSION" ;;
esac
need_template() {
  if [ ! -f "$TEMPLATES/$1" ]; then
    echo "Export templates for Godot $GODOT_VERSION are missing: $TEMPLATES/$1" >&2
    echo "Install them from the Godot editor (Editor > Manage Export Templates) and run again." >&2
    exit 1
  fi
}
for p in "${PLATFORMS[@]}"; do
  case "$p" in
    macos) need_template macos.zip ;;
    windows) need_template windows_release_x86_64.exe ;;
    linux) need_template linux_release.x86_64 ;;
  esac
done

"$ROOT/tools/build_data"
# Direct play over the Internet needs the WebRTC extension in the app.
"$ROOT/tools/fetch_webrtc.sh" || echo "WebRTC extension not downloaded: direct play over the Internet will be off" >&2
if [ "$SKIP_TESTS" -eq 0 ]; then
  "$ROOT/tools/run_tests.sh"
fi

mkdir -p "$OUT"
"$GODOT" --headless --path "$GAME" --import >/dev/null 2>&1 || true

build_macos() {
  local app="$OUT/Dictators.app" dmg="$OUT/Dictators-$VERSION.dmg"
  local zip="$OUT/Dictators-$VERSION-macos-universal.zip"
  rm -rf "$app" "$dmg" "$zip"
  "$GODOT" --headless --path "$GAME" --export-release "macOS" "$app"
  # The .app zipped with its executable bit and signature kept (LaunchPlay and other
  # launchers unpack it; they cannot mount a .dmg).
  if command -v ditto >/dev/null; then
    ditto -c -k --keepParent "$app" "$zip"
    echo "Built $zip"
  fi
  if command -v hdiutil >/dev/null; then
    local stage
    stage="$(mktemp -d)"
    cp -R "$app" "$stage/"
    ln -s /Applications "$stage/Applications"
    hdiutil create -volname "Dictators" -srcfolder "$stage" -ov -format UDZO "$dmg" >/dev/null
    rm -rf "$stage"
    echo "Built $dmg"
  fi
  echo "Built $app"
}

build_windows() {
  local dir="$OUT/windows" zip="$OUT/Dictators-$VERSION-windows-x86_64.zip"
  rm -rf "$dir" "$zip"
  mkdir -p "$dir"
  "$GODOT" --headless --path "$GAME" --export-release "Windows Desktop" "$dir/Dictators.exe"
  (cd "$dir" && zip -qr "$zip" .)
  echo "Built $dir/Dictators.exe (and Dictators.console.exe: stdio for the MCP seat, see docs/mcp.md)"
  echo "Built $zip"
}

build_linux() {
  local dir="$OUT/linux" tgz="$OUT/Dictators-$VERSION-linux-x86_64.tar.gz"
  rm -rf "$dir" "$tgz"
  mkdir -p "$dir"
  "$GODOT" --headless --path "$GAME" --export-release "Linux" "$dir/Dictators.x86_64"
  chmod +x "$dir/Dictators.x86_64"
  # Icon and desktop entry (from tools/gen_icon.py) for menus and launchers.
  cp "$GAME/icons/linux/256x256/dictators.png" "$dir/dictators.png"
  cp "$GAME/icons/dictators.desktop" "$dir/dictators.desktop"
  tar -czf "$tgz" -C "$OUT" linux
  echo "Built $dir/Dictators.x86_64"
  echo "Built $tgz"
}

for p in "${PLATFORMS[@]}"; do
  "build_$p"
done
