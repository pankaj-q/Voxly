#!/usr/bin/env node
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { KEY_ID, signManifest, verifySignedManifest } from "./manifest_crypto.mjs";

const ARTIFACT_TARGETS = [
  { target: "darwin-arm64", filename: "Voxly-macos-arm64.tar.gz" },
  { target: "win32-x64", filename: "Voxly-windows-x64.zip" },
  { target: "win32-arm64", filename: "Voxly-windows-arm64.zip" },
];

function getArg(flag) {
  const idx = process.argv.indexOf(flag);
  return idx !== -1 && idx + 1 < process.argv.length ? process.argv[idx + 1] : null;
}

function computeBuildNumber(version) {
  const parts = String(version || "0.0.0")
    .split("-")[0]
    .split(".")
    .map((n) => parseInt(n, 10) || 0);
  return String((parts[0] || 0) * 10000 + (parts[1] || 0) * 100 + (parts[2] || 0));
}

function main() {
  const rootDir = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
  const pkg = JSON.parse(fs.readFileSync(path.join(rootDir, "package.json"), "utf8"));
  const version = getArg("--version") || pkg.version;
  const packageName = pkg.name || "voxly";
  const assetsDir = path.resolve(getArg("--dir") || path.join(rootDir, "release-assets"));
  const outPath = path.resolve(getArg("--out") || path.join(rootDir, "prebuilt", "manifest.json"));
  const shouldSign = process.argv.includes("--sign");
  const allowPartial = process.argv.includes("--partial");

  const artifacts = {};
  for (const spec of ARTIFACT_TARGETS) {
    const filePath = path.join(assetsDir, spec.filename);
    if (!fs.existsSync(filePath)) {
      if (allowPartial) continue;
      throw new Error(`Missing release artifact: ${filePath}`);
    }
    const bytes = fs.readFileSync(filePath);
    const sha256 = crypto.createHash("sha256").update(bytes).digest("hex");
    artifacts[spec.target] = {
      filename: spec.filename,
      url: `https://github.com/pankaj-q/Voxly/releases/download/v${version}/${spec.filename}`,
      sha256,
      size: bytes.length,
    };
  }

  if (Object.keys(artifacts).length === 0) {
    throw new Error(`No matching release artifacts found in ${assetsDir}`);
  }

  let manifest = {
    schemaVersion: 2,
    packageName,
    version,
    buildNumber: computeBuildNumber(version),
    keyId: KEY_ID,
    artifacts,
  };

  if (shouldSign) {
    const key = process.env.VOXLY_MANIFEST_SIGNING_KEY;
    if (!key) {
      throw new Error("VOXLY_MANIFEST_SIGNING_KEY is required when --sign is set.");
    }
    manifest = signManifest(manifest, key);
    verifySignedManifest(manifest, {
      expectedVersion: version,
      expectedPackageName: packageName,
    });
  }

  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, JSON.stringify(manifest, null, 2) + "\n", "utf8");
  console.log(
    `✓ Wrote ${shouldSign ? "Ed25519-signed" : "unsigned"} manifest (${Object.keys(artifacts).join(", ")}) → ${outPath}`
  );
}

main();
