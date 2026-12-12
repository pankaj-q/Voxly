import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import test from "node:test";
import assert from "node:assert/strict";
import { fileURLToPath } from "node:url";
import { verifyTarballSafetyAndDigest } from "../scripts/install_lib.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT_DIR = path.resolve(__dirname, "..");
const CLI_PATH = path.join(ROOT_DIR, "bin", "voxly.mjs");
const PKG = JSON.parse(
  fs.readFileSync(path.join(ROOT_DIR, "package.json"), "utf8")
);
const TARBALL_PATH = path.join(ROOT_DIR, "prebuilt", "Voxly.app.tar.gz");

test("voxly --help and --version report CLI metadata", () => {
  const helpOut = execFileSync(process.execPath, [CLI_PATH, "--help"], {
    encoding: "utf8",
  });
  assert.match(helpOut, /Usage:/);
  assert.match(helpOut, /uninstall/);

  const verOut = execFileSync(process.execPath, [CLI_PATH, "--version"], {
    encoding: "utf8",
  }).trim();
  assert.equal(verOut, `${PKG.name} v${PKG.version}`);
});

test("voxly install, status, start (dry launch), and uninstall work in sandbox dir", () => {
  if (!fs.existsSync(TARBALL_PATH)) {
    // Source-only test run prior to ./scripts/package_npm.sh
    assert.throws(
      () =>
        execFileSync(process.execPath, [CLI_PATH, "install", "--dir", os.tmpdir()], {
          encoding: "utf8",
          stdio: "pipe",
        }),
      /Prebuilt bundle not found/
    );
    return;
  }

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "voxly-cli-test-"));
  const env = {
    ...process.env,
    VOXLY_INSTALL_DIR: tmpDir,
    VOXLY_NO_LAUNCH: "1",
  };

  try {
    const installOut = execFileSync(
      process.execPath,
      [CLI_PATH, "install", "--dir", tmpDir, "--force"],
      { encoding: "utf8", env }
    );
    assert.match(installOut, new RegExp(`v${PKG.version}`));

    const appPath = path.join(tmpDir, "Voxly.app");
    assert.ok(fs.existsSync(path.join(appPath, "Contents", "Info.plist")));

    const statusOut = execFileSync(
      process.execPath,
      [CLI_PATH, "status", "--dir", tmpDir],
      { encoding: "utf8", env }
    );
    assert.match(statusOut, new RegExp(`App version : v${PKG.version}`));

    const startOut = execFileSync(
      process.execPath,
      [CLI_PATH, "start", "--dir", tmpDir],
      { encoding: "utf8", env }
    );
    assert.match(startOut, /launched from/);

    const uninstallOut = execFileSync(
      process.execPath,
      [CLI_PATH, "uninstall", "--dir", tmpDir],
      { encoding: "utf8", env }
    );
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
  assert.throws(
    () => verifyTarballSafetyAndDigest(TARBALL_PATH, "0".repeat(64)),
    /checksum mismatch/
  );
});
