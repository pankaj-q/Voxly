#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

BUMP_TARGET="${1:-}"
if [[ -z "$BUMP_TARGET" ]]; then
  echo "Usage: $0 <patch|minor|major|X.Y.Z>"
  exit 1
fi

OLD_VERSION="$(node -e "console.log(JSON.parse(require('fs').readFileSync('package.json','utf8')).version)")"
npm version "$BUMP_TARGET" --no-git-tag-version >/dev/null
NEW_VERSION="$(node -e "console.log(JSON.parse(require('fs').readFileSync('package.json','utf8')).version)")"
BUILD_NUM="$(node -e '
const parts = process.argv[1].split(".").map(n => parseInt(n, 10) || 0);
console.log((parts[0] || 0) * 10000 + (parts[1] || 0) * 100 + (parts[2] || 0));
' "$NEW_VERSION")"

echo "✓ Bumped Voxly version: v${OLD_VERSION} → v${NEW_VERSION} (CFBundleVersion ${BUILD_NUM})"
