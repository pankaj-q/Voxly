import crypto from "node:crypto";

export const KEY_ID = "voxly-ed25519-v1";

export const TRUSTED_MANIFEST_PUBLIC_KEY_PEM = [
  "-----BEGIN PUBLIC KEY-----",
  "MCowBQYDK2VwAyEAEEPOHTjK9rjuNdNl9jo+Cu0O8I5ROEtYgK6ABEVGuWk=",
  "-----END PUBLIC KEY-----",
  "",
].join("\n");

export function buildCanonicalSigningMessage(manifest) {
  if (!manifest || typeof manifest !== "object") {
    throw new Error("Manifest must be an object.");
  }
  const lines = [
    "voxly-manifest-v2",
    `package=${String(manifest.packageName || "")}`,
    `version=${String(manifest.version || "")}`,
    `build=${String(manifest.buildNumber || "")}`,
    `keyId=${String(manifest.keyId || KEY_ID)}`,
  ];

  const artifacts = manifest.artifacts && typeof manifest.artifacts === "object" ? manifest.artifacts : {};
  const platforms = Object.keys(artifacts).sort();
  for (const plat of platforms) {
    const a = artifacts[plat];
    if (!a || typeof a !== "object") continue;
    lines.push(
      `artifact=${plat}|${String(a.filename || "")}|${String(a.url || "")}|${String(a.sha256 || "").toLowerCase()}|${String(a.size ?? 0)}`
    );
  }
  return Buffer.from(lines.join("\n") + "\n", "utf8");
}

function decodePrivateKey(rawInput) {
  const trimmed = String(rawInput || "").trim();
  if (!trimmed) {
    throw new Error("Missing VOXLY_MANIFEST_SIGNING_KEY.");
  }
  const pem = trimmed.includes("BEGIN PRIVATE KEY")
    ? trimmed
    : Buffer.from(trimmed, "base64").toString("utf8");
  return crypto.createPrivateKey({ key: pem, format: "pem", type: "pkcs8" });
}

export function signManifest(manifest, privateKeyInput = process.env.VOXLY_MANIFEST_SIGNING_KEY) {
  const privKey = decodePrivateKey(privateKeyInput);
  const signedObj = {
    schemaVersion: 2,
    packageName: String(manifest.packageName || "voxly"),
    version: String(manifest.version || ""),
    buildNumber: String(manifest.buildNumber || "0"),
    artifacts: manifest.artifacts || {},
    keyId: String(manifest.keyId || KEY_ID),
  };
  const message = buildCanonicalSigningMessage(signedObj);
  const sigBuf = crypto.sign(null, message, privKey);
  return {
    ...signedObj,
    signature: sigBuf.toString("base64"),
  };
}

export function verifySignedManifest(
  manifest,
  {
    expectedVersion = null,
    expectedPackageName = "voxly",
    publicKeyPem = TRUSTED_MANIFEST_PUBLIC_KEY_PEM,
  } = {}
) {
  if (!manifest || typeof manifest !== "object") {
    throw new Error("Invalid manifest object.");
  }
  if (manifest.schemaVersion !== 2) {
    throw new Error(`Unsupported manifest schemaVersion: ${manifest.schemaVersion}`);
  }
  if (manifest.packageName !== expectedPackageName) {
    throw new Error(`Manifest package mismatch: ${manifest.packageName}`);
  }
  if (expectedVersion && manifest.version !== expectedVersion) {
    throw new Error(
      `Manifest version mismatch (expected ${expectedVersion}, got ${manifest.version}).`
    );
  }
  if (!manifest.signature || typeof manifest.signature !== "string") {
    throw new Error("Manifest is missing cryptographic signature.");
  }
  if (manifest.keyId !== KEY_ID) {
    throw new Error(`Untrusted manifest keyId: ${manifest.keyId}`);
  }

  const artifacts = manifest.artifacts;
  if (!artifacts || typeof artifacts !== "object" || Object.keys(artifacts).length === 0) {
    throw new Error("Signed manifest contains no platform artifacts.");
  }

  const expectedTagPrefix = `https://github.com/pankaj-q/Voxly/releases/download/v${manifest.version}/`;
  for (const [plat, info] of Object.entries(artifacts)) {
    if (!info || typeof info !== "object") {
      throw new Error(`Malformed artifact entry for ${plat}`);
    }
    if (!/^[a-f0-9]{64}$/i.test(String(info.sha256 || ""))) {
      throw new Error(`Invalid SHA-256 digest in manifest for ${plat}`);
    }
    if (typeof info.url !== "string" || !info.url.startsWith(expectedTagPrefix)) {
      throw new Error(`Artifact URL for ${plat} must be pinned to ${expectedTagPrefix}`);
    }
    if (!Number.isInteger(info.size) || info.size <= 1024) {
      throw new Error(`Invalid artifact byte size in manifest for ${plat}`);
    }
  }

  const message = buildCanonicalSigningMessage(manifest);
  const pubKey = crypto.createPublicKey({ key: publicKeyPem, format: "pem", type: "spki" });
  const sigBuf = Buffer.from(manifest.signature, "base64");
  const ok = crypto.verify(null, message, pubKey, sigBuf);
  if (!ok) {
    throw new Error("Manifest Ed25519 signature verification failed! Rejecting binary.");
  }
  return true;
}
