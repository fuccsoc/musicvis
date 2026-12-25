#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${MUSICVIS_VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
ARCH="$(uname -m)"
RELEASE_DIR="$ROOT/release"
APP_BUNDLE="$RELEASE_DIR/musicvis.app"

bash "$ROOT/scripts/build-app.sh"

ZIP_PATH="$RELEASE_DIR/musicvis-${VERSION}-${ARCH}.zip"
DMG_PATH="$RELEASE_DIR/musicvis-${VERSION}-${ARCH}.dmg"
STAGING_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGING_DIR"' EXIT

rm -f "$ZIP_PATH" "$DMG_PATH"

ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
echo "Created zip: $ZIP_PATH"

cp -R "$APP_BUNDLE" "$STAGING_DIR/musicvis.app"
ln -s /Applications "$STAGING_DIR/Applications"
hdiutil create -volname "musicvis" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH" >/dev/null
echo "Created dmg: $DMG_PATH"
