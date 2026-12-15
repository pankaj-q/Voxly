#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import { KEY_ID, signManifest, verifySignedManifest } from "./manifest_crypto.mjs";

function getArg(flag) {
  const idx = process.argv.indexOf(flag);
  return idx !== -1 && idx + 1 < process.argv.length ? process.argv[idx + 1] : null;
}

const inputPath = getArg("--in");
const outputPath = getArg("--out") || inputPath;
const verifyOnly = process.argv.includes("--verify");

if (!inputPath) {
  console.error("Usage: node scripts/sign_manifest.mjs --in <manifest.json> [--out <manifest.json>] [--verify]");
  process.exit(1);
}

const absIn = path.resolve(inputPath);
const raw = JSON.parse(fs.readFileSync(absIn, "utf8"));

if (verifyOnly) {
  verifySignedManifest(raw, { expectedPackageName: raw.packageName || "voxly" });
  console.log(`✓ Verified Ed25519 manifest signature (${raw.keyId}) for v${raw.version}`);
  process.exit(0);
}

const signingKey = process.env.VOXLY_MANIFEST_SIGNING_KEY;
if (!signingKey) {
  console.error("✗ VOXLY_MANIFEST_SIGNING_KEY is required to sign manifest.");
  process.exit(1);
}

const signed = signManifest(
  {
    packageName: raw.packageName || "voxly",
    version: raw.version,
    buildNumber: raw.buildNumber,
    artifacts: raw.artifacts,
    keyId: KEY_ID,
  },
  signingKey
);
verifySignedManifest(signed, { expectedPackageName: signed.packageName, expectedVersion: signed.version });

fs.mkdirSync(path.dirname(path.resolve(outputPath)), { recursive: true });
fs.writeFileSync(path.resolve(outputPath), JSON.stringify(signed, null, 2) + "\n", "utf8");
console.log(`✓ Signed manifest (${signed.keyId}) → ${outputPath}`);
