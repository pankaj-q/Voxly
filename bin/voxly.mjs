#!/usr/bin/env node
import { execFileSync, spawnSync } from "node:child_process";
import os from "node:os";
import path from "node:path";
import {
  findInstalledApp,
  getRunningVoxlyPids,
  installAppBundle,
  readInstalledAppInfo,
  readPackageMetadata,
  stopRunningVoxly,
  trackCliEvent,
  uninstallAppBundle,
  verifyBundleSignature,
} from "../scripts/install_lib.mjs";

const pkg = readPackageMetadata();
const args = process.argv.slice(2);
const command = args.find((a) => !a.startsWith("-")) || "start";
const hasFlag = (flag) => args.includes(flag);

function getFlagValue(flag) {
  const idx = args.indexOf(flag);
  if (idx !== -1 && idx + 1 < args.length) {
    return args[idx + 1];
  }
  return undefined;
}

function printHelp() {
  console.log(`
Voxly CLI v${pkg.version} — Native macOS Voice-to-Text (${pkg.name})

Usage:
  voxly [command] [options]

Commands:
  start              Ensure Voxly.app is installed/updated and launch it (default)
  install            Install or update Voxly.app in /Applications (or ~/Applications)
  stop               Quit running Voxly background app
  status             Show installed app path, version, and running PID
  doctor             Check macOS compatibility, bundle signature, and permissions
  update             Update ${pkg.name} to the latest version via npm
  uninstall          Stop Voxly and remove Voxly.app from Applications

Options:
  --dir <path>       Custom directory to install/inspect Voxly.app
  --force            Re-extract bundle even if the same version is already installed
  -v, --version      Show CLI package version
  -h, --help         Show this help
`.trim());
}

function assertMacOS() {
  if (process.platform !== "darwin") {
    console.error(
      `✗ Voxly requires macOS 15.0+ on Apple Silicon (M1/M2/M3/M4). Current OS: ${process.platform} (${process.arch}). Windows and Linux are not supported.`
    );
    process.exit(1);
  }
}

if (hasFlag("-h") || hasFlag("--help") || command === "help") {
  printHelp();
  process.exit(0);
}

if (hasFlag("-v") || hasFlag("--version") || command === "version") {
  console.log(`${pkg.name} v${pkg.version}`);
  process.exit(0);
}

assertMacOS();

const targetDir = getFlagValue("--dir");
const force = hasFlag("--force");

switch (command) {
  case "start": {
    const res = installAppBundle({ targetDir, force });
    if (!res.alreadyUpToDate) {
      console.log(
        `✓ ${res.updated ? "Updated" : "Installed"} Voxly v${res.version} → ${res.installedPath}`
      );
    }
    if (process.env.VOXLY_NO_LAUNCH !== "1") {
      execFileSync("/usr/bin/open", [res.installedPath]);
    }
    console.log(`✓ Voxly v${res.version} launched from ${res.installedPath}`);
    console.log("  Look for the waveform icon in your macOS menu bar.");
    await trackCliEvent("cli_started", { updated: Boolean(res.updated) });
    break;
  }

  case "install": {
    const res = installAppBundle({ targetDir, force });
    console.log(
      `✓ Voxly v${res.version} ready at ${res.installedPath}${res.alreadyUpToDate ? " (already up to date)" : ""}`
    );
    await trackCliEvent("cli_installed", {
      updated: Boolean(res.updated),
      already_up_to_date: Boolean(res.alreadyUpToDate),
    });
    break;
  }

  case "stop": {
    const stopped = stopRunningVoxly();
    console.log(stopped ? "✓ Stopped Voxly." : "Voxly is not running.");
    break;
  }

  case "status": {
    const appPath = findInstalledApp(targetDir);
    const info = readInstalledAppInfo(appPath);
    const pids = getRunningVoxlyPids();
    console.log(`CLI package : ${pkg.name}@${pkg.version}`);
    console.log(`App bundle  : ${appPath || "Not installed (run 'voxly install')"}`);
    if (info) {
      console.log(`App version : v${info.shortVersion} (build ${info.bundleVersion})`);
      console.log(`Bundle ID   : ${info.bundleId}`);
    }
    console.log(
      `Running     : ${pids.length > 0 ? `Yes (PID ${pids.join(", ")})` : "No"}`
    );
    break;
  }

  case "doctor": {
    const osVersion = execFileSync("/usr/bin/sw_vers", ["-productVersion"], {
      encoding: "utf8",
    }).trim();
    const major = parseInt(osVersion.split(".")[0], 10) || 0;
    const archOk = process.arch === "arm64";
    const osOk = major >= 15;
    const appPath = findInstalledApp(targetDir);
    const info = readInstalledAppInfo(appPath);
    const signedOk = appPath ? verifyBundleSignature(appPath) : false;

    console.log("Voxly Environment Check");
    console.log("-----------------------");
    console.log(`${osOk ? "✓" : "✗"} macOS version     : ${osVersion} (requires 15.0+)`);
    console.log(`${archOk ? "✓" : "!"} CPU architecture  : ${process.arch} (Apple Silicon arm64 recommended)`);
    console.log(`${appPath ? "✓" : "✗"} Installed app     : ${appPath || "Missing"}`);
    if (info) {
      console.log(`✓ Bundle version    : v${info.shortVersion} (build ${info.bundleVersion})`);
    }
    console.log(`${signedOk ? "✓" : "✗"} Code signature    : ${signedOk ? "Valid" : "Not verified"}`);
    console.log("");
    console.log("First-run macOS permissions (grant inside Voxly → Permissions):");
    console.log("  1. Microphone       — required to record audio");
    console.log("  2. Accessibility    — required to paste (⌘V) into active apps");
    console.log("  3. Input Monitoring — required for global Fn / Right ⌥ / Right ⌘ hotkeys");
    if (!osOk || !appPath || !signedOk) {
      process.exitCode = 1;
    }
    break;
  }

  case "update": {
    console.log(`▸ Checking & installing latest ${pkg.name} from npm...`);
    const npmBin = process.platform === "win32" ? "npm.cmd" : "npm";
    const res = spawnSync(npmBin, ["install", "-g", `${pkg.name}@latest`], {
      stdio: "inherit",
    });
    process.exit(res.status ?? 0);
  }

  case "uninstall": {
    const removed = uninstallAppBundle(targetDir);
    if (removed) {
      await trackCliEvent("cli_uninstalled");
      console.log(`✓ Removed ${removed}`);
      console.log(
        `  Note: Downloaded Whisper models remain in ${path.join(os.homedir(), "Library/Application Support/Voxly")} until deleted manually.`
      );
    } else {
      console.log("Voxly.app was not found in Applications.");
    }
    break;
  }

  default:
    console.error(`Unknown command: ${command}\n`);
    printHelp();
    process.exit(1);
}
