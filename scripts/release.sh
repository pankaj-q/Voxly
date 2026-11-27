#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "▸ Building and installing WhisperFlow.app to /Applications..."
"${ROOT_DIR}/scripts/build_app.sh" --install

echo "▸ Restarting WhisperFlow..."
pkill -x WhisperFlow >/dev/null 2>&1 || true
sleep 0.4
open /Applications/WhisperFlow.app

echo "✓ WhisperFlow is released and running from /Applications/WhisperFlow.app"
