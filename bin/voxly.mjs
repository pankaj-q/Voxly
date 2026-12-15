#!/usr/bin/env node
import { execFileSync, spawn, spawnSync } from "node:child_process";
import os from "node:os";
import path from "node:path";
import {
  WINDOWS_EXE_NAME,
  findInstalledApp,
  formatUnsupportedPlatformMessage,
  getRunningVoxlyPids,
  getUserDataDir,
  installAppBundle,
  isSupportedPlatform,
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
Voxly CLI v${pkg.version} — Native macOS & Windows Voice-to-Text (${pkg.name})

Usage:
  voxly [command] [options]

Commands:
  start              Ensure Voxly is installed/updated and launch it (default)
  install            Install or update Voxly into your local application directory
  stop               Quit running Voxly background app
  status             Show installed app path, version, and running PID
  doctor             Check OS compatibility, binary integrity, and permissions
  update             Update ${pkg.name} to the latest version via npm
  uninstall          Stop Voxly and remove the installed app binary

Options:
  --dir <path>       Custom directory to install/inspect Voxly
  --force            Re-extract binary even if the same version is already installed
  -v, --version      Show CLI package version
  -h, --help         Show this help
`.trim());
}

function assertSupportedPlatform() {
  if (!isSupportedPlatform()) {
    console.error(formatUnsupportedPlatformMessage());
    process.exit(1);
  }
}

function launchInstalledApp(installedPath) {
  if (process.env.VOXLY_NO_LAUNCH === "1") {
    return;
  }
  if (process.platform === "win32") {
    const exePath = path.join(installedPath, WINDOWS_EXE_NAME);
    const child = spawn(exePath, [], {
      detached: true,
      stdio: "ignore",
      windowsHide: false,
    });
    child.unref();
    return;
  }
  execFileSync("/usr/bin/open", [installedPath]);
}

if (hasFlag("-h") || hasFlag("--help") || command === "help") {
  printHelp();
  process.exit(0);
}

if (hasFlag("-v") || hasFlag("--version") || command === "version") {
  console.log(`${pkg.name} v${pkg.version}`);
  process.exit(0);
}

assertSupportedPlatform();

const targetDir = getFlagValue("--dir");
const force = hasFlag("--force");

switch (command) {
  case "start": {
    const res = await installAppBundle({ targetDir, force });
    if (!res.alreadyUpToDate) {
      console.log(
        `✓ ${res.updated ? "Updated" : "Installed"} Voxly v${res.version} → ${res.installedPath}`
      );
    }
    launchInstalledApp(res.installedPath);
    console.log(`✓ Voxly v${res.version} launched from ${res.installedPath}`);
    console.log(
      process.platform === "win32"
        ? "  Look for the Voxly icon in your Windows system tray."
        : "  Look for the waveform icon in your macOS menu bar."
    );
    await trackCliEvent("cli_started", { updated: Boolean(res.updated) });
    break;
  }

  case "install": {
    const res = await installAppBundle({ targetDir, force });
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
    console.log(`Platform    : ${process.platform} (${process.arch})`);
    console.log(`App path    : ${appPath || "Not installed (run 'voxly install')"}`);
    if (info) {
      console.log(`App version : v${info.shortVersion} (build ${info.bundleVersion})`);
      console.log(`App ID      : ${info.bundleId}`);
    }
    console.log(
      `Running     : ${pids.length > 0 ? `Yes (PID ${pids.join(", ")})` : "No"}`
    );
    break;
  }

  case "doctor": {
    const appPath = findInstalledApp(targetDir);
    const info = readInstalledAppInfo(appPath);
    const signedOk = appPath ? verifyBundleSignature(appPath) : false;

    if (process.platform === "win32") {
      const release = os.release();
      const buildNum = parseInt(release.split(".")[2] || "0", 10);
      const osOk = buildNum >= 19041; // Windows 10 2004+ / Windows 11
      const archOk = process.arch === "x64" || process.arch === "arm64";

      console.log("Voxly Environment Check (Windows)");
      console.log("---------------------------------");
      console.log(`${osOk ? "✓" : "!"} Windows build     : ${release} (Windows 10/11 recommended)`);
      console.log(`${archOk ? "✓" : "✗"} CPU architecture  : ${process.arch}`);
      console.log(`${appPath ? "✓" : "✗"} Installed app     : ${appPath || "Missing"}`);
      if (info) {
        console.log(`✓ App version       : v${info.shortVersion} (build ${info.bundleVersion})`);
      }
      console.log(`${signedOk ? "✓" : "✗"} Binary present    : ${signedOk ? "Ready" : "Missing"}`);
      console.log("");
      console.log("First-run Windows checklist:");
      console.log("  1. Microphone privacy — enable desktop app mic access in Settings → Privacy & security → Microphone");
      console.log("  2. WebView2 Runtime   — preinstalled on Windows 11 & modern Windows 10");
      if (!archOk || !appPath || !signedOk) {
        process.exitCode = 1;
      }
      break;
    }

    const osVersion = execFileSync("/usr/bin/sw_vers", ["-productVersion"], {
      encoding: "utf8",
    }).trim();
    const major = parseInt(osVersion.split(".")[0], 10) || 0;
    const archOk = process.arch === "arm64";
    const osOk = major >= 15;

    console.log("Voxly Environment Check (macOS)");
    console.log("-------------------------------");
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
        `  Note: Downloaded Whisper models remain in ${getUserDataDir()} until deleted manually.`
      );
    } else {
      console.log("Voxly was not found in the local installation folder.");
    }
    break;
  }

  default:
    console.error(`Unknown command: ${command}\n`);
    printHelp();
    process.exit(1);
}
