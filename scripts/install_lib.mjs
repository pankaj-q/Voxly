import { execFileSync, spawnSync } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const POSTHOG_PROJECT_TOKEN =
  process.env.POSTHOG_PROJECT_TOKEN ||
  "phc_nvEgQztBJTKVXrpxqhTAYFHDvdmJgPSS3hHsoBP4PXBW";
const POSTHOG_HOST = process.env.POSTHOG_HOST || "https://us.i.posthog.com";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
export const PACKAGE_ROOT = path.resolve(__dirname, "..");

export function readPackageMetadata() {
  const pkgPath = path.join(PACKAGE_ROOT, "package.json");
  return JSON.parse(fs.readFileSync(pkgPath, "utf8"));
}

export function getPrebuiltPaths() {
  const prebuiltDir = path.join(PACKAGE_ROOT, "prebuilt");
  return {
    prebuiltDir,
    tarballPath: path.join(prebuiltDir, "Voxly.app.tar.gz"),
    manifestPath: path.join(prebuiltDir, "manifest.json"),
  };
}

export function isDirWritable(dirPath) {
  try {
    fs.accessSync(dirPath, fs.constants.W_OK);
    return true;
  } catch {
    return false;
  }
}

export function resolveInstallTarget(explicitDir) {
  const customDir = explicitDir || process.env.VOXLY_INSTALL_DIR;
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

export function findInstalledApp(explicitDir) {
  const customDir = explicitDir || process.env.VOXLY_INSTALL_DIR;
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

export function readInstalledAppInfo(appPath) {
  if (!appPath) return null;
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

export function verifyBundleSignature(appPath) {
  if (process.env.VOXLY_SKIP_CODESIGN_VERIFY === "1") {
    return true;
  }
  const res = spawnSync(
    "/usr/bin/codesign",
    ["--verify", "--deep", "--strict", appPath],
    { encoding: "utf8" }
  );
  return res.status === 0;
}

export function getRunningVoxlyPids() {
  if (process.platform !== "darwin") return [];
  const res = spawnSync("/usr/bin/pgrep", ["-x", "Voxly"], {
    encoding: "utf8",
  });
  if (res.status !== 0 || !res.stdout) return [];
  return res.stdout
    .trim()
    .split(/\s+/)
    .filter(Boolean);
}

export function stopRunningVoxly() {
  if (process.platform !== "darwin" || process.env.VOXLY_INSTALL_DIR) {
    return false;
  }
  const pids = getRunningVoxlyPids();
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
    if (
      entry.startsWith("/") ||
      entry.split("/").includes("..") ||
      !(entry === "Voxly.app" || entry === "Voxly.app/" || entry.startsWith("Voxly.app/"))
    ) {
      throw new Error(`Unsafe archive entry rejected: ${entry}`);
    }
  }
}

export function installAppBundle({ targetDir, force = false } = {}) {
  if (process.platform !== "darwin") {
    throw new Error(
      "Voxly is a native macOS app (Apple Silicon, macOS 15.0+) and cannot run on Windows or Linux."
    );
  }

  const pkg = readPackageMetadata();
  const { tarballPath, manifestPath } = getPrebuiltPaths();
  if (!fs.existsSync(tarballPath)) {
    throw new Error(
      `Prebuilt bundle not found at ${tarballPath}. Run './scripts/package_npm.sh' before installing from source.`
    );
  }

  let expectedVersion = pkg.version;
  let expectedSha256 = null;
  if (fs.existsSync(manifestPath)) {
    try {
      const manifest = JSON.parse(fs.readFileSync(manifestPath, "utf8"));
      if (manifest.version) expectedVersion = manifest.version;
      if (manifest.tarballSha256) expectedSha256 = manifest.tarballSha256;
    } catch {
      // Fallback to package.json version
    }
  }

  verifyTarballSafetyAndDigest(tarballPath, expectedSha256);

  const targetApp = resolveInstallTarget(targetDir);
  const existingInfo = readInstalledAppInfo(targetApp);
  if (
    !force &&
    existingInfo &&
    compareSemver(existingInfo.shortVersion, expectedVersion) >= 0 &&
    verifyBundleSignature(targetApp)
  ) {
    return {
      installedPath: targetApp,
      version: expectedVersion,
      updated: false,
      alreadyUpToDate: true,
    };
  }

  stopRunningVoxly();

  const parentDir = path.dirname(targetApp);
  const stageDir = fs.mkdtempSync(path.join(parentDir, ".voxly-stage-"));
  try {
    execFileSync("/usr/bin/tar", ["-xzf", tarballPath, "-C", stageDir]);
    const stagedApp = path.join(stageDir, "Voxly.app");
    if (!fs.existsSync(stagedApp)) {
      throw new Error("Archive did not contain Voxly.app at root.");
    }

    if (fs.existsSync(targetApp)) {
      fs.rmSync(targetApp, { recursive: true, force: true });
    }
    fs.renameSync(stagedApp, targetApp);

    if (!verifyBundleSignature(targetApp)) {
      throw new Error(
        `Installed bundle failed codesign verification at ${targetApp}`
      );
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

export function uninstallAppBundle(explicitDir) {
  const existing = findInstalledApp(explicitDir);
  if (!existing) {
    return null;
  }
  stopRunningVoxly();
  fs.rmSync(existing, { recursive: true, force: true });
  return existing;
}

function getAnonymousCliId() {
  const supportDir = path.join(os.homedir(), "Library", "Application Support", "Voxly");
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
