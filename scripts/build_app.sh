#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="Voxly"
BUNDLE_ID="com.pankaj.Voxly"
BUILD_CONFIG="release"
INSTALL_TO_APPS=false

for arg in "$@"; do
  case "$arg" in
    --debug)
      BUILD_CONFIG="debug"
      ;;
    --install)
      INSTALL_TO_APPS=true
      ;;
    *)
      echo "Unknown option: $arg"
      echo "Usage: $0 [--debug] [--install]"
      exit 1
      ;;
  esac
done

echo "▸ Building ${APP_NAME} (${BUILD_CONFIG})..."
cd "$ROOT_DIR"
swift build -c "$BUILD_CONFIG" --product "$APP_NAME"

BIN_DIR="$(swift build -c "$BUILD_CONFIG" --show-bin-path)"
BIN_PATH="${BIN_DIR}/${APP_NAME}"

if [[ ! -f "$BIN_PATH" ]]; then
  echo "✗ Binary not found at $BIN_PATH"
  exit 1
fi

DIST_DIR="${ROOT_DIR}/dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

# Copy bundled audio assets (Kenney Interface Sounds) into Contents/Resources/Sounds
if [[ -d "${ROOT_DIR}/Sources/Voxly/Resources/Sounds" ]]; then
  mkdir -p "${RESOURCES_DIR}/Sounds"
  cp -R "${ROOT_DIR}/Sources/Voxly/Resources/Sounds/"* "${RESOURCES_DIR}/Sounds/"
fi

# Generate app icon (.icns) if iconutil is available
ICON_SCRIPT="${ROOT_DIR}/scripts/generate_icon.swift"
if [[ -f "$ICON_SCRIPT" ]]; then
  ICONSET_DIR="${DIST_DIR}/AppIcon.iconset"
  rm -rf "$ICONSET_DIR"
  mkdir -p "$ICONSET_DIR"
  swift "$ICON_SCRIPT" "$ICONSET_DIR" || true
  if command -v iconutil >/dev/null 2>&1 && [[ -f "${ICONSET_DIR}/icon_512x512.png" ]]; then
    iconutil -c icns "$ICONSET_DIR" -o "${RESOURCES_DIR}/AppIcon.icns" || true
  fi
  rm -rf "$ICONSET_DIR"
fi

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Voxly needs microphone access to record your voice and transcribe it into text.</string>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Voxly can use Apple Speech Recognition as a fast on-device fallback engine.</string>
</dict>
</plist>
EOF

# Sign locally so macOS TCC permissions remain consistent for this bundle
codesign --force --deep --sign - "$APP_BUNDLE"

echo "✓ Built ${APP_BUNDLE}"

if [[ "$INSTALL_TO_APPS" == true ]]; then
  TARGET_APP="/Applications/${APP_NAME}.app"
  echo "▸ Installing to ${TARGET_APP}..."
  rm -rf "$TARGET_APP"
  cp -R "$APP_BUNDLE" "$TARGET_APP"
  codesign --force --deep --sign - "$TARGET_APP"
  # Remove dist copy when installing to /Applications so macOS TCC only tracks one canonical bundle
  rm -rf "$APP_BUNDLE"
  echo "✓ Installed ${TARGET_APP}"
fi
