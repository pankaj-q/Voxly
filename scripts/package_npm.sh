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

echo "▸ Running Swift self-tests before packaging ${PKG_NAME}@${VERSION}..."
swift run VoxlySelfTest

echo "▸ Building release Voxly.app (v${VERSION}, build ${BUILD_NUM})..."
"${ROOT_DIR}/scripts/build_app.sh" --version "$VERSION"

APP_BUNDLE="${ROOT_DIR}/dist/Voxly.app"
PREBUILT_DIR="${ROOT_DIR}/prebuilt"
TARBALL_PATH="${PREBUILT_DIR}/Voxly.app.tar.gz"
MANIFEST_PATH="${PREBUILT_DIR}/manifest.json"

rm -rf "$PREBUILT_DIR"
mkdir -p "$PREBUILT_DIR"

echo "▸ Compressing ${APP_BUNDLE} → ${TARBALL_PATH}..."
COPYFILE_DISABLE=1 /usr/bin/tar -czf "$TARBALL_PATH" -C "${ROOT_DIR}/dist" "Voxly.app"

SHA256="$(shasum -a 256 "$TARBALL_PATH" | awk '{print $1}')"
cat > "$MANIFEST_PATH" <<EOF
{
  "packageName": "${PKG_NAME}",
  "version": "${VERSION}",
  "buildNumber": "${BUILD_NUM}",
  "bundleId": "com.pankaj.Voxly",
  "arch": "arm64",
  "tarballSha256": "${SHA256}"
}
EOF

echo "▸ Running Node CLI tests..."
npm run test:cli

echo "▸ Auditing npm tarball contents (dry-run)..."
npm pack --dry-run

echo "✓ Packaged ${PKG_NAME}@${VERSION} cleanly (${TARBALL_PATH})"
