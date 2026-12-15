import { execFileSync, spawnSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { verifySignedManifest } from "./manifest_crypto.mjs";
import { extractSafeZipBuffer, isSafeArchiveEntryPath, listZipEntries } from "./zip_utils.mjs";

const POSTHOG_PROJECT_TOKEN =
  process.env.POSTHOG_PROJECT_TOKEN ||
  "phc_nvEgQztBJTKVXrpxqhTAYFHDvdmJgPSS3hHsoBP4PXBW";
const POSTHOG_HOST = process.env.POSTHOG_HOST || "https://us.i.posthog.com";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
export const PACKAGE_ROOT = path.resolve(__dirname, "..");

export const SUPPORTED_TARGETS = new Set(["darwin-arm64", "win32-x64", "win32-arm64"]);
export const WINDOWS_EXE_NAME = "Voxly.exe";

export function getPlatformTarget(platform = process.platform, arch = process.arch) {
  return `${platform}-${arch}`;
}

export function isSupportedPlatform(platform = process.platform, arch = process.arch) {
  return SUPPORTED_TARGETS.has(getPlatformTarget(platform, arch));
}

export function formatUnsupportedPlatformMessage(platform = process.platform, arch = process.arch) {
  return [
    `✗ Voxly does not support ${platform} (${arch}).`,
    "  Supported platforms:",
    "    • macOS 15.0+ on Apple Silicon (darwin-arm64)",
    "    • Windows 10/11 64-bit (win32-x64 and win32-arm64)",
  ].join("\n");
}

export function readPackageMetadata() {
  const pkgPath = path.join(PACKAGE_ROOT, "package.json");
  return JSON.parse(fs.readFileSync(pkgPath, "utf8"));
}

export function getPrebuiltPaths() {
  const prebuiltDir = path.join(PACKAGE_ROOT, "prebuilt");
  return {
    prebuiltDir,
    tarballPath: path.join(prebuiltDir, "Voxly.app.tar.gz"),
    winZipPath: path.join(prebuiltDir, `Voxly-windows-${process.arch}.zip`),
    manifestPath: path.join(prebuiltDir, "manifest.json"),
  };
}

export function getCacheDir() {
  if (process.platform === "win32") {
    const localAppData = process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local");
    return path.join(localAppData, "Voxly", "cache");
  }
  return path.join(os.homedir(), "Library", "Caches", "Voxly");
}

export function getUserDataDir() {
  if (process.platform === "win32") {
    const appData = process.env.APPDATA || path.join(os.homedir(), "AppData", "Roaming");
    return path.join(appData, "Voxly");
  }
  return path.join(os.homedir(), "Library", "Application Support", "Voxly");
}

export function isDirWritable(dirPath) {
  try {
    fs.accessSync(dirPath, fs.constants.W_OK);
    return true;
  } catch {
    return false;
  }
}

export function resolveInstallTarget(explicitDir, platform = process.platform) {
  const customDir = explicitDir || process.env.VOXLY_INSTALL_DIR;
  if (platform === "win32") {
    if (customDir) {
      const resolved = path.resolve(customDir);
      fs.mkdirSync(resolved, { recursive: true });
      return path.join(resolved, "Voxly");
    }
    const localAppData = process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local");
    const targetDir = path.join(localAppData, "Voxly", "app");
    fs.mkdirSync(path.dirname(targetDir), { recursive: true });
    return targetDir;
  }

  if (customDir) {
    const resolved = path.resolve(customDir);
    fs.mkdirSync(resolved, { recursive: true });
    return path.join(resolved, "Voxly.app");
  }

  const systemApps = "/Applications";
  const systemTarget = path.join(systemApps, "Voxly.app");
  if (fs.existsSync(systemTarget)) {
    if (isDirWritable(systemApps) || isDirWritable(systemTarget)) {
      return systemTarget;
    }
  } else if (isDirWritable(systemApps)) {
    return systemTarget;
  }

  const userApps = path.join(os.homedir(), "Applications");
  fs.mkdirSync(userApps, { recursive: true });
  return path.join(userApps, "Voxly.app");
}

export function findInstalledApp(explicitDir, platform = process.platform) {
  const customDir = explicitDir || process.env.VOXLY_INSTALL_DIR;
  if (platform === "win32") {
    const localAppData = process.env.LOCALAPPDATA || path.join(os.homedir(), "AppData", "Local");
    const candidates = customDir
      ? [path.join(path.resolve(customDir), "Voxly")]
      : [path.join(localAppData, "Voxly", "app")];
    for (const candidate of candidates) {
      if (fs.existsSync(path.join(candidate, WINDOWS_EXE_NAME))) {
        return candidate;
      }
    }
    return null;
  }

  const candidates = customDir
    ? [path.join(path.resolve(customDir), "Voxly.app")]
    : [
        path.join("/Applications", "Voxly.app"),
        path.join(os.homedir(), "Applications", "Voxly.app"),
      ];

  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) {
      return candidate;
    }
  }
  return null;
}

export function readInstalledAppInfo(appPath, platform = process.platform) {
  if (!appPath) return null;

  if (platform === "win32") {
    const metaPath = path.join(appPath, "voxly-version.json");
    if (!fs.existsSync(metaPath)) {
      return fs.existsSync(path.join(appPath, WINDOWS_EXE_NAME))
        ? { shortVersion: "unknown", bundleVersion: "0", bundleId: "com.pankaj.Voxly" }
        : null;
    }
    try {
      const parsed = JSON.parse(fs.readFileSync(metaPath, "utf8"));
      return {
        shortVersion: parsed.version || "unknown",
        bundleVersion: String(parsed.buildNumber || "0"),
        bundleId: parsed.appId || "com.pankaj.Voxly",
      };
    } catch {
      return null;
    }
  }

  const plistPath = path.join(appPath, "Contents", "Info.plist");
  if (!fs.existsSync(plistPath)) return null;

  try {
    const raw = execFileSync(
      "/usr/bin/plutil",
      ["-convert", "json", "-o", "-", plistPath],
      { encoding: "utf8" }
    );
    const parsed = JSON.parse(raw);
    return {
      shortVersion: parsed.CFBundleShortVersionString || "unknown",
      bundleVersion: parsed.CFBundleVersion || "0",
      bundleId: parsed.CFBundleIdentifier || "com.pankaj.Voxly",
    };
  } catch {
    return null;
  }
}

export function verifyBundleSignature(appPath, platform = process.platform) {
  if (process.env.VOXLY_SKIP_CODESIGN_VERIFY === "1") {
    return true;
  }
  if (platform === "win32") {
    return Boolean(appPath && fs.existsSync(path.join(appPath, WINDOWS_EXE_NAME)));
  }
  const res = spawnSync(
    "/usr/bin/codesign",
    ["--verify", "--deep", "--strict", appPath],
    { encoding: "utf8" }
  );
  return res.status === 0;
}

export function getRunningVoxlyPids(platform = process.platform) {
  if (platform === "win32") {
    const res = spawnSync("tasklist", ["/FI", `IMAGENAME eq ${WINDOWS_EXE_NAME}`, "/FO", "CSV", "/NH"], {
      encoding: "utf8",
    });
    if (res.status !== 0 || !res.stdout) return [];
    const pids = [];
    for (const line of res.stdout.trim().split(/\r?\n/)) {
      const match = line.match(/"Voxly\.exe","(\d+)"/i);
      if (match) pids.push(match[1]);
    }
    return pids;
  }

  if (platform !== "darwin") return [];
  const res = spawnSync("/usr/bin/pgrep", ["-x", "Voxly"], {
    encoding: "utf8",
  });
  if (res.status !== 0 || !res.stdout) return [];
  return res.stdout
    .trim()
    .split(/\s+/)
    .filter(Boolean);
}

export function stopRunningVoxly(platform = process.platform) {
  if (process.env.VOXLY_INSTALL_DIR) {
    return false;
  }
  if (platform === "win32") {
    const pids = getRunningVoxlyPids("win32");
    if (pids.length === 0) return false;
    spawnSync("taskkill", ["/IM", WINDOWS_EXE_NAME, "/F"], { stdio: "ignore" });
    return true;
  }
  if (platform !== "darwin") return false;
  const pids = getRunningVoxlyPids("darwin");
  if (pids.length === 0) return false;
  spawnSync("/usr/bin/pkill", ["-x", "Voxly"], { stdio: "ignore" });
  return true;
}

export function compareSemver(a, b) {
  const parse = (v) =>
    String(v || "0.0.0")
      .replace(/^v/, "")
      .split("-")[0]
      .split(".")
      .map((n) => parseInt(n, 10) || 0);
  const pa = parse(a);
  const pb = parse(b);
  for (let i = 0; i < 3; i += 1) {
    const da = pa[i] || 0;
    const db = pb[i] || 0;
    if (da > db) return 1;
    if (da < db) return -1;
  }
  return 0;
}

export function verifyTarballSafetyAndDigest(tarballPath, expectedSha256) {
  if (expectedSha256) {
    const fileBuf = fs.readFileSync(tarballPath);
    const actualSha256 = crypto
      .createHash("sha256")
      .update(fileBuf)
      .digest("hex");
    if (actualSha256.toLowerCase() !== expectedSha256.toLowerCase()) {
      throw new Error(
        `Archive SHA-256 checksum mismatch (expected ${expectedSha256}, got ${actualSha256}).`
      );
    }
  }

  const listing = execFileSync("/usr/bin/tar", ["-tzf", tarballPath], {
    encoding: "utf8",
  });
  const entries = listing
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter(Boolean);
  if (entries.length === 0) {
    throw new Error("Archive is empty.");
  }
  for (const entry of entries) {
    if (!isSafeArchiveEntryPath(entry, "Voxly.app")) {
      throw new Error(`Unsafe archive entry rejected: ${entry}`);
    }
  }
}

export function verifyZipSafetyAndDigest(zipPath, expectedSha256, allowedRootPrefix = "Voxly") {
  const buf = fs.readFileSync(zipPath);
  if (expectedSha256) {
    const actualSha256 = crypto.createHash("sha256").update(buf).digest("hex");
    if (actualSha256.toLowerCase() !== expectedSha256.toLowerCase()) {
      throw new Error(
        `ZIP SHA-256 checksum mismatch (expected ${expectedSha256}, got ${actualSha256}).`
      );
    }
  }

  const entries = listZipEntries(buf);
  if (entries.length === 0) {
    throw new Error("ZIP archive is empty.");
  }
  for (const entry of entries) {
    if (entry.isSymlink || !isSafeArchiveEntryPath(entry.name, allowedRootPrefix)) {
      throw new Error(`Unsafe ZIP entry rejected: ${entry.name}`);
    }
  }
  return buf;
}

async function downloadVerifiedArtifact(artifact, expectedVersion) {
  const pinnedPrefix = `https://github.com/pankaj-q/Voxly/releases/download/v${expectedVersion}/`;
  if (!artifact?.url || !artifact.url.startsWith(pinnedPrefix)) {
    throw new Error(`Refusing unpinned or non-HTTPS download URL: ${artifact?.url}`);
  }

  const cacheDir = getCacheDir();
  fs.mkdirSync(cacheDir, { recursive: true });
  const destPath = path.join(cacheDir, path.basename(artifact.filename));

  if (fs.existsSync(destPath)) {
    const existingBuf = fs.readFileSync(destPath);
    const existingHash = crypto.createHash("sha256").update(existingBuf).digest("hex");
    if (existingHash.toLowerCase() === artifact.sha256.toLowerCase()) {
      return destPath;
    }
  }

  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), 90_000);
  try {
    const res = await fetch(artifact.url, { signal: controller.signal, redirect: "follow" });
    if (!res.ok) {
      throw new Error(`Download failed with HTTP ${res.status} (${artifact.url})`);
    }
    const buf = Buffer.from(await res.arrayBuffer());
    if (buf.length <= 1024 || buf.length > 60_000_000) {
      throw new Error(`Downloaded binary failed size check (${buf.length} bytes).`);
    }
    const actualSha256 = crypto.createHash("sha256").update(buf).digest("hex");
    if (actualSha256.toLowerCase() !== artifact.sha256.toLowerCase()) {
      throw new Error(
        `Downloaded binary SHA-256 mismatch (expected ${artifact.sha256}, got ${actualSha256}).`
      );
    }
    fs.writeFileSync(destPath, buf);
    return destPath;
  } finally {
    clearTimeout(timeout);
  }
}

export async function installAppBundle({ targetDir, force = false } = {}) {
  if (!isSupportedPlatform()) {
    throw new Error(formatUnsupportedPlatformMessage());
  }

  const pkg = readPackageMetadata();
  const targetKey = getPlatformTarget();
  const { tarballPath, winZipPath, manifestPath } = getPrebuiltPaths();

  let manifest = null;
  if (fs.existsSync(manifestPath)) {
    manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
  }

  const expectedVersion = manifest?.version || pkg.version;
  const targetApp = resolveInstallTarget(targetDir, process.platform);
  const existingInfo = readInstalledAppInfo(targetApp, process.platform);

  if (
    !force &&
    existingInfo &&
    compareSemver(existingInfo.shortVersion, expectedVersion) >= 0 &&
    verifyBundleSignature(targetApp, process.platform)
  ) {
    return {
      installedPath: targetApp,
      version: expectedVersion,
      updated: false,
      alreadyUpToDate: true,
    };
  }

  // Resolve archive cleanly:
  // 1) Local bundled tarball/zip if present (verified against manifest digest)
  // 2) Otherwise MUST pass Ed25519 signature verification of manifest.json before remote fetch!
  let archivePath = null;
  let expectedSha256 = null;

  if (process.platform === "darwin" && fs.existsSync(tarballPath)) {
    if (manifest?.schemaVersion === 2 && manifest?.signature) {
      verifySignedManifest(manifest, {
        expectedVersion: pkg.version,
        expectedPackageName: pkg.name,
      });
    }
    archivePath = tarballPath;
    expectedSha256 =
      manifest?.tarballSha256 || manifest?.artifacts?.[targetKey]?.sha256 || null;
  } else if (process.platform === "win32" && fs.existsSync(winZipPath)) {
    if (manifest?.schemaVersion === 2 && manifest?.signature) {
      verifySignedManifest(manifest, {
        expectedVersion: pkg.version,
        expectedPackageName: pkg.name,
      });
    }
    archivePath = winZipPath;
    expectedSha256 = manifest?.artifacts?.[targetKey]?.sha256 || null;
  } else {
    if (!manifest) {
      throw new Error(
        `Missing signed manifest at ${manifestPath}. Run './scripts/package_npm.sh' for local builds.`
      );
    }
    verifySignedManifest(manifest, {
      expectedVersion: pkg.version,
      expectedPackageName: pkg.name,
    });
    const artifact = manifest.artifacts?.[targetKey];
    if (!artifact) {
      throw new Error(
        `No prebuilt binary entry found in signed manifest for ${targetKey}.`
      );
    }
    expectedSha256 = artifact.sha256;
    archivePath = await downloadVerifiedArtifact(artifact, pkg.version);
  }

  if (process.platform === "win32") {
    const zipBuf = verifyZipSafetyAndDigest(archivePath, expectedSha256, "Voxly");
    stopRunningVoxly("win32");

    const parentDir = path.dirname(targetApp);
    const stageDir = fs.mkdtempSync(path.join(parentDir, ".voxly-stage-"));
    try {
      extractSafeZipBuffer(zipBuf, stageDir, { allowedRootPrefix: "Voxly" });
      const stagedRoot = path.join(stageDir, "Voxly");
      if (!fs.existsSync(path.join(stagedRoot, WINDOWS_EXE_NAME))) {
        throw new Error(`Windows archive did not contain Voxly/${WINDOWS_EXE_NAME}.`);
      }
      fs.writeFileSync(
        path.join(stagedRoot, "voxly-version.json"),
        JSON.stringify(
          {
            version: expectedVersion,
            buildNumber: manifest?.buildNumber || "0",
            appId: "com.pankaj.Voxly",
            target: targetKey,
          },
          null,
          2
        )
      );
      if (fs.existsSync(targetApp)) {
        fs.rmSync(targetApp, { recursive: true, force: true });
      }
      fs.renameSync(stagedRoot, targetApp);
      return {
        installedPath: targetApp,
        version: expectedVersion,
        updated: Boolean(existingInfo),
        alreadyUpToDate: false,
      };
    } finally {
      fs.rmSync(stageDir, { recursive: true, force: true });
    }
  }

  // macOS extraction & codesign check
  verifyTarballSafetyAndDigest(archivePath, expectedSha256);
  stopRunningVoxly("darwin");

  const parentDir = path.dirname(targetApp);
  const stageDir = fs.mkdtempSync(path.join(parentDir, ".voxly-stage-"));
  try {
    execFileSync("/usr/bin/tar", ["-xzf", archivePath, "-C", stageDir]);
    const stagedApp = path.join(stageDir, "Voxly.app");
    if (!fs.existsSync(stagedApp)) {
      throw new Error("Archive did not contain Voxly.app at root.");
    }
    if (fs.existsSync(targetApp)) {
      fs.rmSync(targetApp, { recursive: true, force: true });
    }
    fs.renameSync(stagedApp, targetApp);
    if (!verifyBundleSignature(targetApp, "darwin")) {
      throw new Error(`Installed bundle failed codesign verification at ${targetApp}`);
    }
    return {
      installedPath: targetApp,
      version: expectedVersion,
      updated: Boolean(existingInfo),
      alreadyUpToDate: false,
    };
  } finally {
    fs.rmSync(stageDir, { recursive: true, force: true });
  }
}

export function uninstallAppBundle(explicitDir, platform = process.platform) {
  const existing = findInstalledApp(explicitDir, platform);
  if (!existing) {
    return null;
  }
  stopRunningVoxly(platform);
  fs.rmSync(existing, { recursive: true, force: true });
  return existing;
}

function getAnonymousCliId() {
  const supportDir = getUserDataDir();
  const idFile = path.join(supportDir, "cli-install-id");
  try {
    if (fs.existsSync(idFile)) {
      const existing = fs.readFileSync(idFile, "utf8").trim();
      if (existing) return existing;
    }
    fs.mkdirSync(supportDir, { recursive: true });
    const created = crypto.randomUUID();
    fs.writeFileSync(idFile, created + "\n", { mode: 0o600 });
    return created;
  } catch {
    return crypto.randomUUID();
  }
}

function isAppTelemetryOptedOut() {
  if (process.platform === "win32") {
    try {
      const cfgPath = path.join(getUserDataDir(), "config.json");
      if (!fs.existsSync(cfgPath)) return false;
      const cfg = JSON.parse(fs.readFileSync(cfgPath, "utf8"));
      return cfg.telemetryEnabled === false;
    } catch {
      return false;
    }
  }
  if (process.platform !== "darwin") return false;
  const res = spawnSync(
    "/usr/bin/defaults",
    ["read", "com.pankaj.Voxly", "wf.telemetryEnabled"],
    { encoding: "utf8" }
  );
  return res.status === 0 && res.stdout.trim() === "0";
}

export async function trackCliEvent(eventName, properties = {}) {
  if (
    process.env.VOXLY_NO_TELEMETRY === "1" ||
    process.env.VOXLY_INSTALL_DIR ||
    process.env.CI === "true" ||
    !POSTHOG_PROJECT_TOKEN ||
    isAppTelemetryOptedOut()
  ) {
    return;
  }

  let captureUrl;
  try {
    const parsedHost = new URL(POSTHOG_HOST);
    if (parsedHost.protocol !== "https:") return;
    captureUrl = `${parsedHost.origin}/capture/`;
  } catch {
    return;
  }

  const pkg = readPackageMetadata();
  const distinctId = getAnonymousCliId();
  const payload = {
    api_key: POSTHOG_PROJECT_TOKEN,
    event: eventName,
    distinct_id: distinctId,
    properties: {
      package_name: pkg.name,
      package_version: pkg.version,
      platform: process.platform,
      arch: process.arch,
      node_version: process.version,
      ...properties,
    },
  };

  try {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 1500);
    await fetch(captureUrl, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });
    clearTimeout(timer);
  } catch {
    // Telemetry is best-effort and must never fail or delay CLI commands
  }
}
