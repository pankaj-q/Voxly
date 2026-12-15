#!/usr/bin/env node
import fs from "node:fs";
import {
  formatUnsupportedPlatformMessage,
  getPrebuiltPaths,
  installAppBundle,
  isSupportedPlatform,
  readPackageMetadata,
  trackCliEvent,
} from "./install_lib.mjs";

const pkg = readPackageMetadata();

if (!isSupportedPlatform()) {
  console.warn(formatUnsupportedPlatformMessage());
  console.warn("[voxly] Skipping native binary installation on unsupported platform.");
  process.exit(0);
}

const { tarballPath, winZipPath, manifestPath } = getPrebuiltPaths();
const hasLocalArchive =
  (process.platform === "darwin" && fs.existsSync(tarballPath)) ||
  (process.platform === "win32" && fs.existsSync(winZipPath));

if (!hasLocalArchive && !fs.existsSync(manifestPath)) {
  console.log(
    `[voxly] Source checkout detected (no prebuilt bundle/manifest). Run './scripts/package_npm.sh' to prepare release artifacts.`
  );
  process.exit(0);
}

try {
  const result = await installAppBundle();
  if (result.alreadyUpToDate) {
    console.log(
      `✓ Voxly v${result.version} is already installed at ${result.installedPath}`
    );
  } else {
    const verb = result.updated ? "Updated" : "Installed";
    console.log(`✓ ${verb} Voxly v${result.version} → ${result.installedPath}`);
    console.log(`  Run 'voxly' to launch the app.`);
  }
  await trackCliEvent("cli_installed", {
    updated: Boolean(result.updated),
    already_up_to_date: Boolean(result.alreadyUpToDate),
  });
} catch (error) {
  console.warn(
    `[voxly] Post-install warning (${pkg.name}@${pkg.version}): ${error.message}`
  );
  console.warn("  You can run 'voxly install' manually at any time.");
}
