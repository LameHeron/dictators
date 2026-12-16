#!/usr/bin/env bash
# Downloads the WebRTC extension for Godot (godotengine/webrtc-native) into
# apps/desktop/addons/webrtc. Direct play over the Internet needs it on desktop;
# LAN play (ENet) and play by email work without it.
# Usage: tools/fetch_webrtc.sh [--force]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${WEBRTC_VERSION:-1.1.0-stable}"
DEST="$ROOT/apps/desktop/addons/webrtc"
# Release exports for Windows and Linux need their libraries too, so a copy
# that has only the macOS framework is downloaded again.
if [ -f "$DEST/webrtc.gdextension" ] \
   && [ -f "$DEST/lib/libwebrtc_native.windows.template_release.x86_64.dll" ] \
   && [ -f "$DEST/lib/libwebrtc_native.linux.template_release.x86_64.so" ] \
   && [ "${1:-}" != "--force" ]; then
  echo "WebRTC extension is already in $DEST"
  exit 0
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
curl -fsSL -o "$TMP/webrtc.zip" "https://github.com/godotengine/webrtc-native/releases/download/$VERSION/godot-extension-webrtc.zip"
unzip -q "$TMP/webrtc.zip" -d "$TMP"
mkdir -p "$DEST"
cp -R "$TMP/webrtc/." "$DEST/"
echo "WebRTC extension $VERSION installed in $DEST"
