#!/usr/bin/env bash
# Sets the game version in apps/desktop/project.godot and in every export preset
# (macOS bundle version, Windows file/product version). Release builds name their
# files after it: Dictators-<version>.dmg and so on.
# Usage: tools/set_version.sh 0.2.0   (a leading "v", as in a git tag, is dropped)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:?version, e.g. 0.2.0}"
VERSION="${VERSION#v}"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?([-+][0-9A-Za-z.-]+)?$ ]]; then
  echo "Not a version: $VERSION (expected e.g. 0.2.0 or 0.2.0-beta1)" >&2
  exit 2
fi
# macOS and Windows only take numbers there: 0.2.0-beta1 becomes 0.2.0.
NUMERIC="${VERSION%%[-+]*}"
export VERSION NUMERIC
perl -pi -e 's/^config\/version=".*"/config\/version="$ENV{VERSION}"/' "$ROOT/apps/desktop/project.godot"
perl -pi -e 's/^(application\/(?:short_version|version|file_version|product_version))=".*"/$1="$ENV{NUMERIC}"/' \
  "$ROOT/apps/desktop/export_presets.cfg"
echo "Version set to $VERSION"
