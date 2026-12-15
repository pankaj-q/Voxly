import { execFileSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import zlib from "node:zlib";
import {
  formatUnsupportedPlatformMessage,
  isSupportedPlatform,
  verifyTarballSafetyAndDigest,
  verifyZipSafetyAndDigest,
} from "../scripts/install_lib.mjs";
import { KEY_ID, signManifest, verifySignedManifest } from "../scripts/manifest_crypto.mjs";
import { extractSafeZipBuffer } from "../scripts/zip_utils.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT_DIR = path.resolve(__dirname, "..");
const CLI_PATH = path.join(ROOT_DIR, "bin", "voxly.mjs");
const PKG = JSON.parse(fs.readFileSync(path.join(ROOT_DIR, "package.json"), "utf8"));
const TARBALL_PATH = path.join(ROOT_DIR, "prebuilt", "Voxly.app.tar.gz");

function buildTestZipBuffer(entries) {
  const localChunks = [];
  const centralChunks = [];
  let offset = 0;

  for (const { name, content } of entries) {
    const nameBuf = Buffer.from(name, "utf8");
    const rawBuf = Buffer.from(content, "utf8");
    const compressed = zlib.deflateRawSync(rawBuf);

    const localHeader = Buffer.alloc(30);
    localHeader.writeUInt32LE(0x04034b50, 0);
    localHeader.writeUInt16LE(20, 4);
    localHeader.writeUInt16LE(0, 6);
    localHeader.writeUInt16LE(8, 8);
    localHeader.writeUInt32LE(0, 14);
    localHeader.writeUInt32LE(compressed.length, 18);
    localHeader.writeUInt32LE(rawBuf.length, 22);
    localHeader.writeUInt16LE(nameBuf.length, 26);
    localHeader.writeUInt16LE(0, 28);

    localChunks.push(localHeader, nameBuf, compressed);

    const cd = Buffer.alloc(46);
    cd.writeUInt32LE(0x02014b50, 0);
    cd.writeUInt16LE(20, 4);
    cd.writeUInt16LE(20, 6);
    cd.writeUInt16LE(0, 8);
    cd.writeUInt16LE(8, 10);
    cd.writeUInt32LE(0, 16);
    cd.writeUInt32LE(compressed.length, 20);
    cd.writeUInt32LE(rawBuf.length, 24);
    cd.writeUInt16LE(nameBuf.length, 28);
    cd.writeUInt16LE(0, 30);
    cd.writeUInt16LE(0, 32);
    cd.writeUInt32LE(offset, 42);

    centralChunks.push(cd, nameBuf);
    offset += localHeader.length + nameBuf.length + compressed.length;
  }

  const cdBuf = Buffer.concat(centralChunks);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(entries.length, 8);
  eocd.writeUInt16LE(entries.length, 10);
  eocd.writeUInt32LE(cdBuf.length, 12);
  eocd.writeUInt32LE(offset, 16);

  return Buffer.concat([...localChunks, cdBuf, eocd]);
}

test("voxly --help and --version report cross-platform CLI metadata", () => {
  const helpOut = execFileSync(process.execPath, [CLI_PATH, "--help"], { encoding: "utf8" });
  assert.match(helpOut, /Usage:/);
  assert.match(helpOut, /uninstall/);

  const verOut = execFileSync(process.execPath, [CLI_PATH, "--version"], { encoding: "utf8" }).trim();
  assert.equal(verOut, `${PKG.name} v${PKG.version}`);
});

test("supported platforms cover darwin-arm64, win32-x64, win32-arm64 and reject unsupported gracefully", () => {
  assert.equal(isSupportedPlatform("darwin", "arm64"), true);
  assert.equal(isSupportedPlatform("win32", "x64"), true);
  assert.equal(isSupportedPlatform("win32", "arm64"), true);
  assert.equal(isSupportedPlatform("linux", "x64"), false);
  assert.equal(isSupportedPlatform("darwin", "x64"), false);
  assert.match(formatUnsupportedPlatformMessage("linux", "x64"), /Supported platforms:/);
});

test("Ed25519 signed manifest verification enforces signature, pinned version, and URL", () => {
  const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
  const publicKeyPem = publicKey.export({ type: "spki", format: "pem" });
  const privPem = privateKey.export({ type: "pkcs8", format: "pem" });

  const signed = signManifest(
    {
      packageName: "voxly",
      version: "1.0.5",
      buildNumber: "10005",
      keyId: KEY_ID,
      artifacts: {
        "win32-x64": {
          filename: "Voxly-windows-x64.zip",
          url: "https://github.com/pankaj-q/Voxly/releases/download/v1.0.5/Voxly-windows-x64.zip",
          sha256: "a".repeat(64),
          size: 4_500_000,
        },
      },
    },
    privPem
  );

  assert.equal(
    verifySignedManifest(signed, { expectedVersion: "1.0.5", expectedPackageName: "voxly", publicKeyPem }),
    true
  );

  // Tamper checksum
  const tampered = structuredClone(signed);
  tampered.artifacts["win32-x64"].sha256 = "b".repeat(64);
  assert.throws(
    () => verifySignedManifest(tampered, { expectedVersion: "1.0.5", publicKeyPem }),
    /signature verification failed/
  );

  // Reject unpinned URL even before signature check
  const unpinned = structuredClone(signed);
  unpinned.artifacts["win32-x64"].url = "https://github.com/pankaj-q/Voxly/releases/latest/download/Voxly-windows-x64.zip";
  assert.throws(
    () => verifySignedManifest(unpinned, { expectedVersion: "1.0.5", publicKeyPem }),
    /must be pinned/
  );
});

test("safe ZIP extractor unpacks clean entries and blocks zip-slip traversal", () => {
  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "voxly-zip-test-"));
  try {
    const cleanZip = buildTestZipBuffer([{ name: "Voxly/Voxly.exe", content: "MZ-dummy" }]);
    const zipPath = path.join(tmpDir, "clean.zip");
    fs.writeFileSync(zipPath, cleanZip);
    const sha = crypto.createHash("sha256").update(cleanZip).digest("hex");

    const verifiedBuf = verifyZipSafetyAndDigest(zipPath, sha, "Voxly");
    const unpackDir = path.join(tmpDir, "out");
    extractSafeZipBuffer(verifiedBuf, unpackDir, { allowedRootPrefix: "Voxly" });
    assert.equal(fs.readFileSync(path.join(unpackDir, "Voxly", "Voxly.exe"), "utf8"), "MZ-dummy");

    const evilZip = buildTestZipBuffer([{ name: "Voxly/../../evil.exe", content: "bad" }]);
    const evilPath = path.join(tmpDir, "evil.zip");
    fs.writeFileSync(evilPath, evilZip);
    assert.throws(() => verifyZipSafetyAndDigest(evilPath, null, "Voxly"), /Unsafe ZIP entry/);
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test("voxly install, status, start (dry launch), and uninstall work in sandbox dir", () => {
  if (!fs.existsSync(TARBALL_PATH)) {
    return;
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "voxly-cli-test-"));
  const env = {
    ...process.env,
    VOXLY_INSTALL_DIR: tmpDir,
    VOXLY_NO_LAUNCH: "1",
  };

  try {
    const manifestPath = path.join(ROOT_DIR, "prebuilt", "manifest.json");
    const prebuiltVersion = fs.existsSync(manifestPath)
      ? JSON.parse(fs.readFileSync(manifestPath, "utf8")).version || PKG.version
      : PKG.version;

    const installOut = execFileSync(process.execPath, [CLI_PATH, "install", "--dir", tmpDir, "--force"], {
      encoding: "utf8",
      env,
    });
    assert.match(installOut, new RegExp(`v${prebuiltVersion}`));

    const appPath = path.join(tmpDir, "Voxly.app");
    assert.ok(fs.existsSync(path.join(appPath, "Contents", "Info.plist")));

    const statusOut = execFileSync(process.execPath, [CLI_PATH, "status", "--dir", tmpDir], {
      encoding: "utf8",
      env,
    });
    assert.match(statusOut, new RegExp(`App version : v${prebuiltVersion}`));

    const startOut = execFileSync(process.execPath, [CLI_PATH, "start", "--dir", tmpDir], {
      encoding: "utf8",
      env,
    });
    assert.match(startOut, /launched from/);

    const uninstallOut = execFileSync(process.execPath, [CLI_PATH, "uninstall", "--dir", tmpDir], {
      encoding: "utf8",
      env,
    });
    assert.match(uninstallOut, /Removed/);
    assert.ok(!fs.existsSync(appPath));
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
});

test("verifyTarballSafetyAndDigest rejects tampered checksums", () => {
  if (!fs.existsSync(TARBALL_PATH)) {
    return;
  }
  assert.throws(() => verifyTarballSafetyAndDigest(TARBALL_PATH, "0".repeat(64)), /checksum mismatch/);
});
