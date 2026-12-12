#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

BUMP_ARG="${1:-}"
if [[ -n "$BUMP_ARG" ]]; then
  "${ROOT_DIR}/scripts/bump_version.sh" "$BUMP_ARG"
fi

VERSION="$(node -e "console.log(JSON.parse(require('fs').readFileSync('package.json','utf8')).version)")"
PKG_NAME="$(node -e "console.log(JSON.parse(require('fs').readFileSync('package.json','utf8')).name)")"

echo "▸ Preparing ${PKG_NAME}@${VERSION} for npm deployment..."
"${ROOT_DIR}/scripts/package_npm.sh"

echo "▸ Checking npm authentication..."
if ! npm whoami >/dev/null 2>&1; then
  echo "✗ You are not logged in to npm."
  echo "  Run: npm login"
  echo "  Then re-run: ./scripts/deploy_npm.sh"
  exit 1
fi

echo "▸ Publishing ${PKG_NAME}@${VERSION} to npm..."
npm publish --access public

echo ""
echo "✓ Published ${PKG_NAME}@${VERSION} to npm!"
echo "  Users can install or update with:"
echo "    npm install -g ${PKG_NAME}@latest && voxly"
echo ""
echo "  Recommended git tag step:"
echo "    git add package.json && git commit -m \"Release v${VERSION}\" && git tag \"v${VERSION}\" && git push origin HEAD --tags"
