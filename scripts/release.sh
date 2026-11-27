#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "▸ Stopping any running Voxly / WhisperFlow instances..."
pkill -x Voxly >/dev/null 2>&1 || true
pkill -x WhisperFlow >/dev/null 2>&1 || true

echo "▸ Building and installing Voxly.app to /Applications..."
"${ROOT_DIR}/scripts/build_app.sh" --install

if [[ -d "/Applications/WhisperFlow.app" ]]; then
  echo "▸ Removing legacy /Applications/WhisperFlow.app..."
  rm -rf "/Applications/WhisperFlow.app"
fi

echo "▸ Launching Voxly..."
sleep 0.4
open /Applications/Voxly.app

echo "✓ Voxly is released and running from /Applications/Voxly.app"
