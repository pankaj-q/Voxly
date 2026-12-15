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
const fs = require("fs");
const ver = process.argv[1];
const parts = ver.split(".").map(n => parseInt(n, 10) || 0);
const buildNum = (parts[0] || 0) * 10000 + (parts[1] || 0) * 100 + (parts[2] || 0);

const cargoToml = "windows/Cargo.toml";
if (fs.existsSync(cargoToml)) {
  const updated = fs.readFileSync(cargoToml, "utf8").replace(
    /^version\s*=\s*"[^"]+"/m,
    `version = "${ver}"`
  );
  fs.writeFileSync(cargoToml, updated);
}

const tauriConf = "windows/app/tauri.conf.json";
if (fs.existsSync(tauriConf)) {
  const conf = JSON.parse(fs.readFileSync(tauriConf, "utf8"));
  conf.version = ver;
  fs.writeFileSync(tauriConf, JSON.stringify(conf, null, 2) + "\n");
}

const siteJs = "website/app.js";
if (fs.existsSync(siteJs)) {
  const updated = fs.readFileSync(siteJs, "utf8").replace(
    /const FALLBACK_VERSION = "[^"]+";/,
    `const FALLBACK_VERSION = "${ver}";`
  );
  fs.writeFileSync(siteJs, updated);
}

console.log(buildNum);
' "$NEW_VERSION")"

echo "✓ Bumped Voxly version: v${OLD_VERSION} → v${NEW_VERSION} (CFBundleVersion ${BUILD_NUM}, synced macOS/Windows/website)"
