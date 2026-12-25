#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${MUSICVIS_VERSION:-$(tr -d '[:space:]' < "$ROOT/VERSION")}"
RELEASE_DIR="$ROOT/release"
APP_BUNDLE="$RELEASE_DIR/musicvis.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
FRAMEWORKS_DIR="$CONTENTS/Frameworks"
RESOURCES_DIR="$CONTENTS/Resources"

cd "$ROOT"
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
EXECUTABLE="$BIN_DIR/musicvis"
DYLIB="$BIN_DIR/libMediaRemoteAdapter.dylib"
ADAPTER_BUNDLE="$BIN_DIR/MediaRemoteAdapter_MediaRemoteAdapter.bundle"

if [[ ! -x "$EXECUTABLE" ]]; then
  echo "Expected built binary at $EXECUTABLE" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"

cp "$EXECUTABLE" "$MACOS_DIR/musicvis"
chmod +x "$MACOS_DIR/musicvis"

if [[ -f "$ROOT/build/icon.icns" ]]; then
  cp "$ROOT/build/icon.icns" "$RESOURCES_DIR/icon.icns"
fi

if [[ -d "$ADAPTER_BUNDLE" ]]; then
  cp -R "$ADAPTER_BUNDLE" "$RESOURCES_DIR/MediaRemoteAdapter_MediaRemoteAdapter.bundle"
fi

# Package libMediaRemoteAdapter.dylib as a proper framework bundle so
# Bundle(for: MediaController.self).executablePath resolves to the dylib inside .app.
if [[ -f "$DYLIB" ]]; then
  FW="$FRAMEWORKS_DIR/MediaRemoteAdapter.framework"
  mkdir -p "$FW/Versions/A/Resources"
  cp "$DYLIB" "$FW/Versions/A/MediaRemoteAdapter"
  chmod +x "$FW/Versions/A/MediaRemoteAdapter"

  cat > "$FW/Versions/A/Resources/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>MediaRemoteAdapter</string>
  <key>CFBundleIdentifier</key>
  <string>com.fuccsoc.musicvis.MediaRemoteAdapter</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>MediaRemoteAdapter</string>
  <key>CFBundlePackageType</key>
  <string>FMWK</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
</dict>
</plist>
EOF

  ln -s A "$FW/Versions/Current"
  ln -s Versions/Current/MediaRemoteAdapter "$FW/MediaRemoteAdapter"
  ln -s Versions/Current/Resources "$FW/Resources"

  install_name_tool -id "@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter" \
    "$FW/Versions/A/MediaRemoteAdapter"
  install_name_tool -change "@rpath/libMediaRemoteAdapter.dylib" \
    "@rpath/MediaRemoteAdapter.framework/Versions/A/MediaRemoteAdapter" \
    "$MACOS_DIR/musicvis"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/musicvis" 2>/dev/null || true
fi

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>musicvis</string>
  <key>CFBundleExecutable</key>
  <string>musicvis</string>
  <key>CFBundleIconFile</key>
  <string>icon.icns</string>
  <key>CFBundleIdentifier</key>
  <string>com.fuccsoc.musicvis</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>musicvis</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.music</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.2</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>musicvis reads Spotify track information and playback state to keep the visualizer synchronized.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>musicvis captures system audio to render the live waveform visualizer.</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

xattr -dr com.apple.quarantine "$APP_BUNDLE" 2>/dev/null || true

if command -v codesign >/dev/null 2>&1; then
  if [[ -d "$FRAMEWORKS_DIR/MediaRemoteAdapter.framework" ]]; then
    codesign --force --sign - --timestamp=none "$FRAMEWORKS_DIR/MediaRemoteAdapter.framework" >/dev/null
  fi
  codesign --force --sign - --timestamp=none "$APP_BUNDLE" >/dev/null
fi

echo "Built app bundle: $APP_BUNDLE (v${VERSION})"
