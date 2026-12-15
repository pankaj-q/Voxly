#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="$(node -e "console.log(JSON.parse(require('fs').readFileSync('package.json','utf8')).version)")"
PKG_NAME="$(node -e "console.log(JSON.parse(require('fs').readFileSync('package.json','utf8')).name)")"
BUILD_NUM="$(node -e '
const parts = process.argv[1].split(".").map(n => parseInt(n, 10) || 0);
console.log((parts[0] || 0) * 10000 + (parts[1] || 0) * 100 + (parts[2] || 0));
' "$VERSION")"

MANIFEST_ONLY=0
if [[ "${1:-}" == "--manifest-only" ]]; then
  MANIFEST_ONLY=1
fi

echo "▸ Running Swift self-tests before packaging ${PKG_NAME}@${VERSION}..."
swift run VoxlySelfTest

echo "▸ Building release Voxly.app (v${VERSION}, build ${BUILD_NUM})..."
"${ROOT_DIR}/scripts/build_app.sh" --version "$VERSION"

APP_BUNDLE="${ROOT_DIR}/dist/Voxly.app"
PREBUILT_DIR="${ROOT_DIR}/prebuilt"
RELEASE_TARBALL_PATH="${ROOT_DIR}/dist/Voxly-macos-arm64.tar.gz"
LEGACY_TARBALL_PATH="${PREBUILT_DIR}/Voxly.app.tar.gz"
MANIFEST_PATH="${PREBUILT_DIR}/manifest.json"

rm -rf "$PREBUILT_DIR"
mkdir -p "$PREBUILT_DIR"

echo "▸ Compressing ${APP_BUNDLE} → ${RELEASE_TARBALL_PATH}..."
COPYFILE_DISABLE=1 /usr/bin/tar -czf "$RELEASE_TARBALL_PATH" -C "${ROOT_DIR}/dist" "Voxly.app"

if [[ -n "${VOXLY_MANIFEST_SIGNING_KEY:-}" ]]; then
  node "${ROOT_DIR}/scripts/assemble_manifest.mjs" --dir "${ROOT_DIR}/dist" --out "$MANIFEST_PATH" --partial --sign
else
  node "${ROOT_DIR}/scripts/assemble_manifest.mjs" --dir "${ROOT_DIR}/dist" --out "$MANIFEST_PATH" --partial
fi

if [[ "$MANIFEST_ONLY" -eq 0 ]]; then
  cp "$RELEASE_TARBALL_PATH" "$LEGACY_TARBALL_PATH"
fi

echo "▸ Running Node CLI & cross-OS spec tests..."
npm run test:cli
npm run test:spec

echo "▸ Auditing npm tarball contents (dry-run)..."
npm pack --dry-run

echo "✓ Packaged ${PKG_NAME}@${VERSION} cleanly (${MANIFEST_PATH})"
